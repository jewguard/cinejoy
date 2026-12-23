import AVFoundation
import AVKit
import UIKit

final class NativePlayerOverlayController: NSObject, AVPlayerViewControllerDelegate, UIGestureRecognizerDelegate {

    var isPresented: Bool {
        return playerViewController != nil
    }

    var isPictureInPictureActive: Bool = false

    var isExternalPlaybackActive: Bool {
        return player?.isExternalPlaybackActive == true
    }

    private weak var hostViewController: UIViewController?
    private var player: AVPlayer?
    private var playerViewController: AVPlayerViewController?
    private var overlayContainerView: UIView?
    private var topChromeBar: UIView?
    private var fitToggleButton: UIButton?
    private var mediaLoader: ResilientMediaLoader?
    private var statusObserver: NSKeyValueObservation?
    private var failObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var isRestoringFromPictureInPicture = false
    private var controlsHideTimer: Timer?
    private var retryWorkItem: DispatchWorkItem?
    private var retryAttempt = 0
    private var retryBaseSeconds = 0.0
    private let maxRetries = 3
    private var activeURLString: String?
    private var activeHeaders: [String: String] = [:]
    private var savedPositionSeconds: Double = 0
    private var shouldRestoreOnForeground = false
    private var keepPausedAfterRestore = false
    private var currentFitMode: String = "contain"
    private let onVisibilityChanged: (Bool) -> Void
    private let onPlaybackClosed: (Double) -> Void

    init(
        hostViewController: UIViewController,
        onVisibilityChanged: @escaping (Bool) -> Void,
        onPlaybackClosed: @escaping (Double) -> Void = { _ in }
    ) {
        self.hostViewController = hostViewController
        self.onVisibilityChanged = onVisibilityChanged
        self.onPlaybackClosed = onPlaybackClosed
        super.init()
    }

    deinit {
        retryWorkItem?.cancel()
        controlsHideTimer?.invalidate()
        statusObserver?.invalidate()
        if let obs = failObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = interruptionObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = routeChangeObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        mediaLoader?.invalidate()
    }

    func applyFitMode(_ mode: String) {
        let normalized: String
        switch mode.lowercased() {
        case "cover":
            normalized = "cover"
        case "fill":
            normalized = "fill"
        default:
            normalized = "contain"
        }
        currentFitMode = normalized
        playerViewController?.videoGravity = gravityForMode(normalized)
        let title: String
        switch normalized {
        case "cover":
            title = "Fill"
        case "fill":
            title = "Stretch"
        default:
            title = "Fit"
        }
        fitToggleButton?.setTitle(title, for: .normal)
    }

    private func gravityForMode(_ mode: String) -> AVLayerVideoGravity {
        switch mode {
        case "cover":
            return .resizeAspectFill
        case "fill":
            return .resize
        default:
            return .resizeAspect
        }
    }

    func open(urlString: String, headers: [String: String] = [:], startPositionSeconds: Double = 0) {
        guard AdBlockerRules.isAllowedMediaURL(urlString),
              let originalURL = URL(string: urlString) else {
            return
        }
        resetPlayerState(notifyVisibility: false)
        try? AVAudioSession.sharedInstance().setActive(true)
        activeURLString = urlString
        activeHeaders = headers
        savedPositionSeconds = startPositionSeconds.isFinite ? max(0, startPositionSeconds) : 0
        retryAttempt = 0
        shouldRestoreOnForeground = true
        buildAndPresentPlayer(originalURL: originalURL, headers: headers, seekSeconds: savedPositionSeconds)
        onVisibilityChanged(true)
    }

    func close() {
        let wasActive = activeURLString != nil || isPresented
        let finalSeconds = currentPlaybackSeconds()
        resetPlayerState(notifyVisibility: true)
        if wasActive && finalSeconds > 0 {
            onPlaybackClosed(finalSeconds)
        }
    }

    private func currentPlaybackSeconds() -> Double {
        if let player = player {
            let secs = CMTimeGetSeconds(player.currentTime())
            if secs.isFinite && secs > 0 {
                return secs
            }
        }
        return savedPositionSeconds.isFinite ? max(0, savedPositionSeconds) : 0
    }

    private func presentPlaybackErrorAlert() {
        guard let host = hostViewController, host.presentedViewController == nil else {
            return
        }
        let alert = UIAlertController(
            title: "Playback Error",
            message: "Unable to play this stream in the native player. Returning to the web player.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        host.present(alert, animated: true)
    }

    private func resetPlayerState(notifyVisibility: Bool) {
        retryWorkItem?.cancel()
        retryWorkItem = nil
        cancelControlsHideTimer()
        activeURLString = nil
        activeHeaders = [:]
        savedPositionSeconds = 0
        retryAttempt = 0
        shouldRestoreOnForeground = false
        keepPausedAfterRestore = false
        isPictureInPictureActive = false
        isRestoringFromPictureInPicture = false
        tearDownPlayerResources()
        if let container = overlayContainerView {
            container.removeFromSuperview()
            overlayContainerView = nil
        }
        topChromeBar = nil
        fitToggleButton = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if notifyVisibility {
            onVisibilityChanged(false)
        }
    }

    func releaseForBackground(forceWhenPausedOnly: Bool = true) {
        if isPictureInPictureActive || player?.isExternalPlaybackActive == true {
            return
        }
        if forceWhenPausedOnly, let p = player,
           (p.timeControlStatus == .playing || p.timeControlStatus == .waitingToPlayAtSpecifiedRate) {
            return
        }
        guard activeURLString != nil else {
            return
        }
        retryWorkItem?.cancel()
        retryWorkItem = nil
        cancelControlsHideTimer()
        if let player = player {
            let secs = CMTimeGetSeconds(player.currentTime())
            if secs.isFinite && secs > 0 {
                savedPositionSeconds = secs
            }
        }
        shouldRestoreOnForeground = true
        keepPausedAfterRestore = true
        tearDownPlayerResources()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func restoreFromBackground() {
        guard shouldRestoreOnForeground,
              player == nil,
              let urlString = activeURLString,
              let url = URL(string: urlString) else {
            return
        }
        retryAttempt = 0
        try? AVAudioSession.sharedInstance().setActive(true)
        buildAndPresentPlayer(originalURL: url, headers: activeHeaders, seekSeconds: savedPositionSeconds)
    }

    private func buildAndPresentPlayer(originalURL: URL, headers: [String: String], seekSeconds: Double) {
        guard let hostVC = hostViewController else {
            return
        }
        tearDownPlayerResources()

        let loader = ResilientMediaLoader(customHeaders: headers)
        mediaLoader = loader

        let resilientAssetURL = ResilientMediaLoader.resilientURL(from: originalURL)
        let asset = AVURLAsset(url: resilientAssetURL)
        asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "pk.cinejoy.ios.avloader"))

        let playerItem = AVPlayerItem(asset: asset)
        playerItem.preferredForwardBufferDuration = 2.0
        playerItem.canUseNetworkResourcesForLiveStreamingWhilePaused = false

        let avPlayer = AVPlayer(playerItem: playerItem)
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        avPlayer.allowsExternalPlayback = true
        avPlayer.usesExternalPlaybackWhileExternalScreenIsActive = true
        player = avPlayer

        let container: UIView
        if let existing = overlayContainerView {
            container = existing
        } else {
            let root = UIView()
            root.translatesAutoresizingMaskIntoConstraints = false
            root.backgroundColor = UIColor(red: 5.0 / 255.0, green: 5.0 / 255.0, blue: 5.0 / 255.0, alpha: 1.0)
            hostVC.view.addSubview(root)
            NSLayoutConstraint.activate([
                root.topAnchor.constraint(equalTo: hostVC.view.topAnchor),
                root.bottomAnchor.constraint(equalTo: hostVC.view.bottomAnchor),
                root.leadingAnchor.constraint(equalTo: hostVC.view.leadingAnchor),
                root.trailingAnchor.constraint(equalTo: hostVC.view.trailingAnchor)
            ])
            let tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleOverlayTap))
            tapRecognizer.cancelsTouchesInView = false
            tapRecognizer.delegate = self
            root.addGestureRecognizer(tapRecognizer)
            overlayContainerView = root
            container = root
        }

        let pvc = AVPlayerViewController()
        pvc.player = avPlayer
        pvc.delegate = self
        pvc.allowsPictureInPicturePlayback = true
        pvc.canStartPictureInPictureAutomaticallyFromInline = true
        pvc.entersFullScreenWhenPlaybackBegins = false
        pvc.exitsFullScreenWhenPlaybackEnds = false
        pvc.videoGravity = gravityForMode(currentFitMode)
        pvc.view.backgroundColor = .clear
        pvc.view.translatesAutoresizingMaskIntoConstraints = false

        hostVC.addChild(pvc)
        container.addSubview(pvc.view)
        NSLayoutConstraint.activate([
            pvc.view.topAnchor.constraint(equalTo: container.topAnchor),
            pvc.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            pvc.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            pvc.view.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        ])
        pvc.didMove(toParent: hostVC)
        playerViewController = pvc

        installTopChromeOverlay(in: container)
        applyFitMode(currentFitMode)
        scheduleControlsAutoHide()

        statusObserver = playerItem.observe(\.status, options: [.new]) { [weak self, weak avPlayer] item, _ in
            DispatchQueue.main.async {
                guard let self = self,
                      let avPlayer = avPlayer,
                      self.player === avPlayer else {
                    return
                }
                switch item.status {
                case .readyToPlay:
                    self.retryBaseSeconds = seekSeconds.isFinite ? max(0, seekSeconds) : 0
                    item.preferredForwardBufferDuration = 10.0
                    let stayPaused = self.keepPausedAfterRestore
                    self.keepPausedAfterRestore = false
                    if seekSeconds.isFinite && seekSeconds > 1.0 {
                        let targetTime = CMTime(seconds: seekSeconds, preferredTimescale: 600)
                        avPlayer.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                            if self.player === avPlayer && !stayPaused {
                                avPlayer.play()
                            }
                        }
                    } else if !stayPaused {
                        avPlayer.play()
                    }
                case .failed:
                    if let nsErr = item.error as NSError?,
                       (nsErr.code == NSURLErrorFileDoesNotExist || nsErr.code == NSURLErrorNoPermissionsToReadFile || nsErr.code == NSURLErrorBadServerResponse) {
                        self.close()
                        self.presentPlaybackErrorAlert()
                    } else {
                        self.schedulePlaybackRetry()
                    }
                default:
                    break
                }
            }
        }

        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            self?.schedulePlaybackRetry()
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self = self,
                  let info = notification.userInfo,
                  let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
                return
            }
            if type == .began {
                self.player?.pause()
            } else if type == .ended {
                let rawOpts = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
                let opts = AVAudioSession.InterruptionOptions(rawValue: rawOpts)
                if opts.contains(.shouldResume) {
                    try? AVAudioSession.sharedInstance().setActive(true)
                    self.player?.play()
                }
            }
        }

        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self = self,
                  let info = notification.userInfo,
                  let rawReason = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else {
                return
            }
            if reason == .oldDeviceUnavailable {
                self.player?.pause()
            }
        }
    }

    private func installTopChromeOverlay(in container: UIView) {
        topChromeBar?.removeFromSuperview()

        let bar = UIView()
        bar.translatesAutoresizingMaskIntoConstraints = false

        let closeBtn = UIButton(type: .system)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        closeBtn.tintColor = .white
        closeBtn.backgroundColor = UIColor(white: 0.08, alpha: 0.72)
        closeBtn.layer.cornerRadius = 18
        closeBtn.addTarget(self, action: #selector(handleCloseTapped), for: .touchUpInside)

        let fitBtn = UIButton(type: .system)
        fitBtn.translatesAutoresizingMaskIntoConstraints = false
        fitBtn.setTitle("Fit", for: .normal)
        fitBtn.tintColor = .white
        fitBtn.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        fitBtn.backgroundColor = UIColor(white: 0.08, alpha: 0.72)
        fitBtn.layer.cornerRadius = 16
        fitBtn.addTarget(self, action: #selector(handleFitCycleTapped), for: .touchUpInside)
        fitToggleButton = fitBtn

        let routePicker = AVRoutePickerView()
        routePicker.translatesAutoresizingMaskIntoConstraints = false
        routePicker.tintColor = .white
        routePicker.activeTintColor = UIColor(red: 149.0 / 255.0, green: 1.0, blue: 80.0 / 255.0, alpha: 1.0)
        routePicker.backgroundColor = UIColor(white: 0.08, alpha: 0.72)
        routePicker.layer.cornerRadius = 18
        routePicker.prioritizesVideoDevices = true

        bar.addSubview(closeBtn)
        bar.addSubview(fitBtn)
        bar.addSubview(routePicker)
        container.addSubview(bar)

        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: 10),
            bar.leadingAnchor.constraint(greaterThanOrEqualTo: container.safeAreaLayoutGuide.leadingAnchor, constant: 88),
            bar.trailingAnchor.constraint(lessThanOrEqualTo: container.safeAreaLayoutGuide.trailingAnchor, constant: -88),
            bar.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            bar.heightAnchor.constraint(equalToConstant: 40),

            closeBtn.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            closeBtn.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            closeBtn.widthAnchor.constraint(equalToConstant: 36),
            closeBtn.heightAnchor.constraint(equalToConstant: 36),

            fitBtn.leadingAnchor.constraint(equalTo: closeBtn.trailingAnchor, constant: 10),
            fitBtn.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            fitBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
            fitBtn.heightAnchor.constraint(equalToConstant: 32),

            routePicker.leadingAnchor.constraint(equalTo: fitBtn.trailingAnchor, constant: 10),
            routePicker.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            routePicker.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            routePicker.widthAnchor.constraint(equalToConstant: 36),
            routePicker.heightAnchor.constraint(equalToConstant: 36)
        ])

        topChromeBar = bar
    }

    @objc private func handleCloseTapped() {
        close()
    }

    @objc private func handleFitCycleTapped() {
        let next: String
        switch currentFitMode {
        case "contain":
            next = "cover"
        case "cover":
            next = "fill"
        default:
            next = "contain"
        }
        applyFitMode(next)
        wakeTopChromeBar()
    }

    @objc private func handleOverlayTap() {
        if let bar = topChromeBar, !bar.isHidden && bar.alpha > 0.5 {
            hideTopChromeBar()
        } else {
            wakeTopChromeBar()
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if let bar = topChromeBar, let touchedView = touch.view, touchedView.isDescendant(of: bar) {
            return false
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        return true
    }

    private func hideTopChromeBar() {
        cancelControlsHideTimer()
        guard let bar = topChromeBar else { return }
        UIView.animate(withDuration: 0.18, animations: {
            bar.alpha = 0.0
        }, completion: { _ in
            if bar.alpha == 0.0 {
                bar.isHidden = true
            }
        })
    }

    private func wakeTopChromeBar() {
        if let bar = topChromeBar {
            bar.isHidden = false
            UIView.animate(withDuration: 0.18) {
                bar.alpha = 1.0
            }
        }
        scheduleControlsAutoHide()
    }

    private func scheduleControlsAutoHide() {
        cancelControlsHideTimer()
        controlsHideTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { [weak self] _ in
            guard let self = self, let bar = self.topChromeBar else { return }
            UIView.animate(withDuration: 0.18, animations: {
                bar.alpha = 0.0
            }, completion: { _ in
                if bar.alpha == 0.0 {
                    bar.isHidden = true
                }
            })
        }
    }

    private func cancelControlsHideTimer() {
        controlsHideTimer?.invalidate()
        controlsHideTimer = nil
    }

    private func schedulePlaybackRetry() {
        if retryWorkItem != nil {
            return
        }
        if let player = player, PlaybackRetryRule.madeProgress(position: CMTimeGetSeconds(player.currentTime()), from: retryBaseSeconds) {
            retryAttempt = 0
        }
        guard retryAttempt < maxRetries,
              let urlString = activeURLString,
              let originalURL = URL(string: urlString) else {
            close()
            presentPlaybackErrorAlert()
            return
        }
        if let player = player {
            let secs = CMTimeGetSeconds(player.currentTime())
            if secs.isFinite && secs > 0 {
                savedPositionSeconds = secs
            }
        }
        let delay = 0.5 * pow(2.0, Double(min(retryAttempt, 3)))
        retryAttempt += 1
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.retryWorkItem = nil
            guard self.activeURLString == urlString else { return }
            self.buildAndPresentPlayer(
                originalURL: originalURL,
                headers: self.activeHeaders,
                seekSeconds: self.savedPositionSeconds
            )
        }
        retryWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func tearDownPlayerResources() {
        statusObserver?.invalidate()
        statusObserver = nil
        if let obs = failObserver {
            NotificationCenter.default.removeObserver(obs)
            failObserver = nil
        }
        if let obs = interruptionObserver {
            NotificationCenter.default.removeObserver(obs)
            interruptionObserver = nil
        }
        if let obs = routeChangeObserver {
            NotificationCenter.default.removeObserver(obs)
            routeChangeObserver = nil
        }
        if let avPlayer = player {
            avPlayer.pause()
            avPlayer.replaceCurrentItem(with: nil)
            player = nil
        }
        if let pvc = playerViewController {
            if pvc.presentedViewController != nil {
                pvc.dismiss(animated: false, completion: nil)
            }
            pvc.player = nil
            pvc.willMove(toParent: nil)
            pvc.view.removeFromSuperview()
            pvc.removeFromParent()
            playerViewController = nil
        }
        mediaLoader?.invalidate()
        mediaLoader = nil
    }

    func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        isPictureInPictureActive = true
        isRestoringFromPictureInPicture = false
    }

    func playerViewController(
        _ playerViewController: AVPlayerViewController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        isPictureInPictureActive = false
        isRestoringFromPictureInPicture = false
        if UIApplication.shared.applicationState == .background {
            player?.pause()
            releaseForBackground(forceWhenPausedOnly: false)
        }
    }

    func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        let wasRestoring = isRestoringFromPictureInPicture
        isPictureInPictureActive = false
        isRestoringFromPictureInPicture = false
        if !wasRestoring && UIApplication.shared.applicationState == .background {
            player?.pause()
            releaseForBackground(forceWhenPausedOnly: false)
        }
    }

    func playerViewController(
        _ playerViewController: AVPlayerViewController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        isRestoringFromPictureInPicture = true
        completionHandler(true)
    }
}
