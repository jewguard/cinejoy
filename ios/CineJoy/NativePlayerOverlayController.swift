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
    private var controlsHideTimer: Timer?
    private var retryWorkItem: DispatchWorkItem?
    private var retryAttempt = 0
    private let maxRetries = 3
    private var activeURLString: String?
    private var activeHeaders: [String: String] = [:]
    private var savedPositionSeconds: Double = 0
    private var shouldRestoreOnForeground = false
    private var currentFitMode: String = "contain"
    private let onVisibilityChanged: (Bool) -> Void

    init(hostViewController: UIViewController, onVisibilityChanged: @escaping (Bool) -> Void) {
        self.hostViewController = hostViewController
        self.onVisibilityChanged = onVisibilityChanged
        super.init()
    }

    deinit {
        retryWorkItem?.cancel()
        controlsHideTimer?.invalidate()
        statusObserver?.invalidate()
        if let obs = failObserver {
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
        close()
        try? AVAudioSession.sharedInstance().setActive(true)
        activeURLString = urlString
        activeHeaders = headers
        savedPositionSeconds = max(0, startPositionSeconds)
        retryAttempt = 0
        shouldRestoreOnForeground = true
        buildAndPresentPlayer(originalURL: originalURL, headers: headers, seekSeconds: savedPositionSeconds)
        onVisibilityChanged(true)
    }

    func close() {
        retryWorkItem?.cancel()
        retryWorkItem = nil
        cancelControlsHideTimer()
        activeURLString = nil
        activeHeaders = [:]
        savedPositionSeconds = 0
        retryAttempt = 0
        shouldRestoreOnForeground = false
        isPictureInPictureActive = false
        tearDownPlayerResources()
        if let container = overlayContainerView {
            container.removeFromSuperview()
            overlayContainerView = nil
        }
        topChromeBar = nil
        fitToggleButton = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        onVisibilityChanged(false)
    }

    func releaseForBackground() {
        if isPictureInPictureActive || player?.isExternalPlaybackActive == true {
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
        playerItem.preferredForwardBufferDuration = 8.0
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
                    self.retryAttempt = 0
                    if seekSeconds > 1.0 {
                        let targetTime = CMTime(seconds: seekSeconds, preferredTimescale: 600)
                        avPlayer.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero)
                    }
                    avPlayer.play()
                case .failed:
                    if let nsErr = item.error as NSError?,
                       (nsErr.code == NSURLErrorFileDoesNotExist || nsErr.code == NSURLErrorNoPermissionsToReadFile || nsErr.code == NSURLErrorBadServerResponse) {
                        self.close()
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
            bar.leadingAnchor.constraint(equalTo: container.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            bar.trailingAnchor.constraint(equalTo: container.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            bar.heightAnchor.constraint(equalToConstant: 40),

            closeBtn.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            closeBtn.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            closeBtn.widthAnchor.constraint(equalToConstant: 36),
            closeBtn.heightAnchor.constraint(equalToConstant: 36),

            routePicker.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            routePicker.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            routePicker.widthAnchor.constraint(equalToConstant: 36),
            routePicker.heightAnchor.constraint(equalToConstant: 36),

            fitBtn.trailingAnchor.constraint(equalTo: routePicker.leadingAnchor, constant: -10),
            fitBtn.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            fitBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
            fitBtn.heightAnchor.constraint(equalToConstant: 32)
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
        wakeTopChromeBar()
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        return true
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
        guard retryAttempt < maxRetries,
              let urlString = activeURLString,
              let originalURL = URL(string: urlString) else {
            close()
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
        retryWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.activeURLString == urlString else { return }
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
    }

    func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        isPictureInPictureActive = false
        if UIApplication.shared.applicationState == .background {
            releaseForBackground()
        }
    }

    func playerViewController(
        _ playerViewController: AVPlayerViewController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        isPictureInPictureActive = false
        completionHandler(true)
    }
}
