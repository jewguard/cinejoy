import AVFoundation
import UIKit
import WebKit

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var delegate: WKScriptMessageHandler?

    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
        super.init()
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

private final class ScopedPopupViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    let popupWebView: WKWebView

    init(configuration: WKWebViewConfiguration) {
        self.popupWebView = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 5.0 / 255.0, green: 5.0 / 255.0, blue: 5.0 / 255.0, alpha: 1.0)
        popupWebView.translatesAutoresizingMaskIntoConstraints = false
        popupWebView.navigationDelegate = self
        popupWebView.uiDelegate = self
        popupWebView.allowsLinkPreview = false
        view.addSubview(popupWebView)

        let closeBtn = UIButton(type: .system)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        closeBtn.tintColor = .white
        closeBtn.backgroundColor = UIColor(white: 0.08, alpha: 0.78)
        closeBtn.layer.cornerRadius = 18
        closeBtn.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeBtn)

        NSLayoutConstraint.activate([
            popupWebView.topAnchor.constraint(equalTo: view.topAnchor),
            popupWebView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            popupWebView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            popupWebView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            closeBtn.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            closeBtn.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            closeBtn.widthAnchor.constraint(equalToConstant: 36),
            closeBtn.heightAnchor.constraint(equalToConstant: 36)
        ])
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || isMovingFromParent {
            popupWebView.stopLoading()
            popupWebView.navigationDelegate = nil
            popupWebView.uiDelegate = nil
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        dismiss(animated: true)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let isMain = navigationAction.targetFrame?.isMainFrame ?? true
        if AdBlockerRules.isAllowedNavigationURL(navigationAction.request.url, isMainFrame: isMain) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webViewDidClose(_ webView: WKWebView) {
        dismiss(animated: true)
    }
}

final class CineJoyViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, UIScrollViewDelegate {

    private static let maxCrashRecoveries = 3
    private static let crashWindowSeconds: TimeInterval = 30.0
    private static let splashTimeoutSeconds: TimeInterval = 3.5
    private static let autoUpdateEnabledKey = "cinejoy_auto_update_enabled"

    private var webView: WKWebView!
    private var nativePlayerController: NativePlayerOverlayController!
    private let updateNotifier = GitHubUpdateNotifier()
    private var pendingUpdateBannerJSON: String?
    private var splashOverlayView: UIView?
    private var splashTimeoutTimer: Timer?
    private var splashDismissed = false
    private var errorOverlayView: UIView?
    private var errorMessageLabel: UILabel?
    private var errorStatusLabel: UILabel?
    private var errorRetryTimer: Timer?
    private var updateInitialTimer: Timer?
    private var updatePeriodicTimer: Timer?
    private var keyboardHideObserver: NSObjectProtocol?
    private var failedNavigationAttempt = 0
    private var crashRecoveryCount = 0
    private var crashWindowStart: TimeInterval = 0
    private var lastFailedURL: URL?
    private var isWatchRoute = false
    private var isWebExternalPlaybackActive = false

    private let backgroundDark = UIColor(red: 5.0 / 255.0, green: 5.0 / 255.0, blue: 5.0 / 255.0, alpha: 1.0)
    private let accentGreen = UIColor(red: 149.0 / 255.0, green: 1.0, blue: 80.0 / 255.0, alpha: 1.0)

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }

    override var prefersStatusBarHidden: Bool {
        return true
    }

    override var prefersHomeIndicatorAutoHidden: Bool {
        return true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = backgroundDark

        nativePlayerController = NativePlayerOverlayController(hostViewController: self) { _ in }

        configureWebView()
        attachBrandedSplashOverlay()
        observeKeyboardReset()
        AdBlockerRules.compileContentRuleList { [weak self] ruleList in
            guard let self = self, let list = ruleList else { return }
            self.webView.configuration.userContentController.add(list)
        }

        scheduleUpdateChecks()

        let initialURL = CrashGuard.consumeRecoveryURL()
        webView.load(URLRequest(url: initialURL))
    }

    private func attachBrandedSplashOverlay() {
        let overlay = UIView()
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.backgroundColor = backgroundDark

        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 18

        let logoView = UIImageView(image: UIImage(named: "SplashLogo"))
        logoView.translatesAutoresizingMaskIntoConstraints = false
        logoView.contentMode = .scaleAspectFit

        let accentBar = UIView()
        accentBar.translatesAutoresizingMaskIntoConstraints = false
        accentBar.backgroundColor = accentGreen
        accentBar.layer.cornerRadius = 1.5

        stack.addArrangedSubview(logoView)
        stack.addArrangedSubview(accentBar)
        overlay.addSubview(stack)
        view.addSubview(overlay)

        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: view.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            logoView.widthAnchor.constraint(equalToConstant: 136),
            logoView.heightAnchor.constraint(equalToConstant: 144),
            accentBar.widthAnchor.constraint(equalToConstant: 96),
            accentBar.heightAnchor.constraint(equalToConstant: 3),
            stack.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: overlay.centerYAnchor)
        ])

        splashOverlayView = overlay
        splashTimeoutTimer?.invalidate()
        let timer = Timer(timeInterval: Self.splashTimeoutSeconds, repeats: false) { [weak self] _ in
            self?.dismissSplashOverlay()
        }
        RunLoop.main.add(timer, forMode: .common)
        splashTimeoutTimer = timer
    }

    private func dismissSplashOverlay() {
        splashTimeoutTimer?.invalidate()
        splashTimeoutTimer = nil
        guard !splashDismissed else { return }
        splashDismissed = true
        guard let overlay = splashOverlayView else { return }
        splashOverlayView = nil
        UIView.animate(withDuration: 0.22, animations: {
            overlay.alpha = 0.0
        }, completion: { _ in
            overlay.removeFromSuperview()
        })
    }

    private func scheduleUpdateChecks() {
        updateInitialTimer?.invalidate()
        updatePeriodicTimer?.invalidate()

        let initial = Timer(timeInterval: GitHubUpdateNotifier.initialCheckDelaySeconds, repeats: false) { [weak self] _ in
            self?.runUpdateCheck()
        }
        RunLoop.main.add(initial, forMode: .common)
        updateInitialTimer = initial

        let periodic = Timer(timeInterval: GitHubUpdateNotifier.periodicCheckIntervalSeconds, repeats: true) { [weak self] _ in
            self?.runUpdateCheck()
        }
        RunLoop.main.add(periodic, forMode: .common)
        updatePeriodicTimer = periodic
    }

    private func isAutoUpdateEnabled() -> Bool {
        if UserDefaults.standard.object(forKey: Self.autoUpdateEnabledKey) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: Self.autoUpdateEnabledKey)
    }

    private func syncNativeAutoUpdateStateToWeb() {
        guard !isAutoUpdateEnabled(),
              AdBlockerRules.isCineJoyHttpsURL(webView?.url) else {
            return
        }
        webView.evaluateJavaScript(
            "if (window.__cinejoySyncNativeAutoUpdate) { window.__cinejoySyncNativeAutoUpdate(false); }",
            completionHandler: nil
        )
    }

    private func runUpdateCheck() {
        guard isAutoUpdateEnabled() else { return }
        updateNotifier.checkForUpdate { [weak self] notice in
            guard let self = self, let notice = notice, let json = notice.toBannerJSON() else { return }
            self.pendingUpdateBannerJSON = json
            self.pushUpdateBannerIfReady()
        }
    }

    deinit {
        splashTimeoutTimer?.invalidate()
        errorRetryTimer?.invalidate()
        updateInitialTimer?.invalidate()
        updatePeriodicTimer?.invalidate()
        updateNotifier.cancel()
        if let obs = keyboardHideObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "cinejoyNative")
    }

    func releaseMediaResourcesForBackground() {
        nativePlayerController.releaseForBackground()
        let keepBackgroundPlayback = nativePlayerController.isPictureInPictureActive ||
            nativePlayerController.isExternalPlaybackActive ||
            isWebExternalPlaybackActive
        if !keepBackgroundPlayback {
            webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
            webView.evaluateJavaScript("if (window.__cinejoyReleaseMedia) { window.__cinejoyReleaseMedia(true); }", completionHandler: nil)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func restoreMediaResourcesForForeground() {
        nativePlayerController.restoreFromBackground()
        if isWatchRoute {
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        webView.setAllMediaPlaybackSuspended(false, completionHandler: nil)
        webView.evaluateJavaScript("if (window.__cinejoyResumeMedia) { window.__cinejoyResumeMedia(); }", completionHandler: nil)
    }

    private func dynamicSafariApplicationName() -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let ver = "\(os.majorVersion).\(os.minorVersion)"
        if UIDevice.current.userInterfaceIdiom == .pad {
            return "Version/\(ver) Safari/604.1"
        }
        return "Version/\(ver) Mobile/15E148 Safari/604.1"
    }

    private func configureWebView() {
        let contentController = WKUserContentController()
        contentController.add(WeakScriptMessageHandler(delegate: self), name: "cinejoyNative")
        contentController.addUserScript(
            WKUserScript(
                source: CineJoyWebScripts.documentStartSource,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
        )
        contentController.addUserScript(
            WKUserScript(
                source: CineJoyWebScripts.documentEndSource,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
        )

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        if #available(iOS 15.4, *) {
            config.preferences.isElementFullscreenEnabled = true
        }
        config.websiteDataStore = .default()
        config.applicationNameForUserAgent = dynamicSafariApplicationName()

        let wk = WKWebView(frame: .zero, configuration: config)
        wk.translatesAutoresizingMaskIntoConstraints = false
        wk.navigationDelegate = self
        wk.uiDelegate = self
        wk.isOpaque = true
        wk.backgroundColor = backgroundDark
        wk.underPageBackgroundColor = backgroundDark
        wk.scrollView.delegate = self
        wk.scrollView.backgroundColor = backgroundDark
        wk.scrollView.contentInsetAdjustmentBehavior = .never
        wk.scrollView.bounces = true
        wk.scrollView.alwaysBounceHorizontal = false
        wk.scrollView.minimumZoomScale = 1.0
        wk.scrollView.maximumZoomScale = 1.0
        wk.scrollView.bouncesZoom = false
        wk.allowsBackForwardNavigationGestures = true
        wk.allowsLinkPreview = false
        wk.isInspectable = false

        view.addSubview(wk)
        NSLayoutConstraint.activate([
            wk.topAnchor.constraint(equalTo: view.topAnchor),
            wk.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            wk.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            wk.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        webView = wk
    }

    private func pushUpdateBannerIfReady() {
        guard isAutoUpdateEnabled(),
              let json = pendingUpdateBannerJSON,
              AdBlockerRules.isCineJoyHttpsURL(webView?.url) else {
            return
        }
        webView.evaluateJavaScript(
            "if (window.__cinejoyShowUpdateBanner) { window.__cinejoyShowUpdateBanner(\(json)); }",
            completionHandler: nil
        )
    }

    private func observeKeyboardReset() {
        keyboardHideObserver = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, let wk = self.webView else { return }
            DispatchQueue.main.async {
                let sv = wk.scrollView
                sv.setZoomScale(1.0, animated: false)
                let maxY = max(0.0, sv.contentSize.height - sv.bounds.height)
                let clampedY = min(max(0.0, sv.contentOffset.y), maxY)
                sv.setContentOffset(CGPoint(x: 0.0, y: clampedY), animated: false)
            }
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        return nil
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        scrollView.pinchGestureRecognizer?.isEnabled = false
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "cinejoyNative",
              message.frameInfo.isMainFrame,
              AdBlockerRules.isCineJoyHttpsURL(message.frameInfo.request.url),
              let dict = message.body as? [String: Any],
              let msgType = dict["type"] as? String else {
            return
        }
        switch msgType {
        case "contentReady":
            dismissSplashOverlay()
            syncNativeAutoUpdateStateToWeb()
            pushUpdateBannerIfReady()
        case "routeChanged":
            let nextWatch = (dict["isWatch"] as? Bool) ?? false
            if isWatchRoute != nextWatch {
                isWatchRoute = nextWatch
                webView.scrollView.bounces = !nextWatch
                if nextWatch {
                    try? AVAudioSession.sharedInstance().setActive(true)
                } else {
                    isWebExternalPlaybackActive = false
                    if !nativePlayerController.isPresented &&
                        !nativePlayerController.isPictureInPictureActive &&
                        !nativePlayerController.isExternalPlaybackActive {
                        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                    }
                }
            }
            if let urlStr = dict["url"] as? String {
                CrashGuard.saveLastURL(urlStr)
            }
            pushUpdateBannerIfReady()
        case "webExternalPlaybackChanged":
            isWebExternalPlaybackActive = (dict["active"] as? Bool) ?? false
        case "videoFitModeChanged":
            if let mode = dict["mode"] as? String {
                nativePlayerController.applyFitMode(mode)
            }
        case "openUpdateDownload":
            if let url = updateNotifier.latestNotice?.releaseURL,
               GitHubUpdateNotifier.isAllowedReleasePageURL(url) {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
        case "dismissUpdateBanner":
            pendingUpdateBannerJSON = nil
            updateNotifier.dismissCurrentNotice()
        case "checkForUpdatesNow":
            updateNotifier.checkForUpdateDetailed(manual: true) { [weak self] result in
                guard let self = self else { return }
                if result.status == .available, let json = result.notice?.toBannerJSON() {
                    self.pendingUpdateBannerJSON = json
                    self.pushUpdateBannerIfReady()
                }
                guard AdBlockerRules.isCineJoyHttpsURL(self.webView?.url),
                      let resultJSON = result.toResultJSON() else {
                    return
                }
                self.webView.evaluateJavaScript(
                    "if (window.__cinejoyUpdateCheckResult) { window.__cinejoyUpdateCheckResult(\(resultJSON)); }",
                    completionHandler: nil
                )
            }
        case "setAutoUpdateEnabled":
            if let enabled = dict["enabled"] as? Bool {
                UserDefaults.standard.set(enabled, forKey: Self.autoUpdateEnabledKey)
                if enabled {
                    if pendingUpdateBannerJSON != nil {
                        pushUpdateBannerIfReady()
                    } else {
                        runUpdateCheck()
                    }
                }
            }
        case "openNativePlayer":
            guard let streamUrl = dict["streamUrl"] as? String,
                  AdBlockerRules.isAllowedMediaURL(streamUrl) else {
                return
            }
            let rawHeaders = (dict["headers"] as? [String: String]) ?? [:]
            let headers = AdBlockerRules.sanitizeMediaHeaders(rawHeaders)
            let startPos = (dict["startPositionSeconds"] as? Double) ?? 0
            nativePlayerController.open(urlString: streamUrl, headers: headers, startPositionSeconds: startPos)
        default:
            break
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let isMain = navigationAction.targetFrame?.isMainFrame ?? true
        if AdBlockerRules.isAllowedNavigationURL(navigationAction.request.url, isMainFrame: isMain) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url,
           !AdBlockerRules.isAllowedNavigationURL(url, isMainFrame: true) {
            return nil
        }
        let popupConfig = configuration
        popupConfig.userContentController = WKUserContentController()
        let popupVC = ScopedPopupViewController(configuration: popupConfig)
        if viewIfLoaded?.window != nil && presentedViewController == nil {
            present(popupVC, animated: true)
            return popupVC.popupWebView
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        guard viewIfLoaded?.window != nil, presentedViewController == nil else {
            completionHandler()
            return
        }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            completionHandler()
        })
        present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        guard viewIfLoaded?.window != nil, presentedViewController == nil else {
            completionHandler(false)
            return
        }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in
            completionHandler(false)
        })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            completionHandler(true)
        })
        present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        guard viewIfLoaded?.window != nil, presentedViewController == nil else {
            completionHandler(nil)
            return
        }
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = defaultText
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in
            completionHandler(nil)
        })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            completionHandler(alert.textFields?.first?.text)
        })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        hideErrorOverlay()
        failedNavigationAttempt = 0
        if let currentURL = webView.url?.absoluteString {
            CrashGuard.saveLastURL(currentURL)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        dismissSplashOverlay()
        hideErrorOverlay()
        failedNavigationAttempt = 0
        crashRecoveryCount = 0
        if let currentURL = webView.url?.absoluteString {
            CrashGuard.saveLastURL(currentURL)
        }
        syncNativeAutoUpdateStateToWeb()
        pushUpdateBannerIfReady()
    }

    func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation!,
        withError error: Error
    ) {
        handleLoadFailure(error)
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        handleLoadFailure(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isWebExternalPlaybackActive = false
        let now = Date().timeIntervalSinceReferenceDate
        if now - crashWindowStart > Self.crashWindowSeconds {
            crashWindowStart = now
            crashRecoveryCount = 0
        }
        crashRecoveryCount += 1
        if crashRecoveryCount > Self.maxCrashRecoveries {
            CrashGuard.clearRecoveryURL()
            dismissSplashOverlay()
            lastFailedURL = CrashGuard.homeURL
            showErrorOverlay(
                message: "The page renderer stopped repeatedly. Tap Retry Now to reload.",
                retryURL: CrashGuard.homeURL,
                allowAutoRetry: false
            )
            return
        }
        let recoveryURL = CrashGuard.consumeRecoveryURL()
        webView.load(URLRequest(url: recoveryURL))
    }

    private func handleLoadFailure(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        if nsError.domain == "WebKitErrorDomain" && (nsError.code == 101 || nsError.code == 102 || nsError.code == 104) {
            return
        }
        dismissSplashOverlay()
        let rawTarget = nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? webView.url ?? CrashGuard.homeURL
        let safeTarget = AdBlockerRules.isCineJoyHttpsURL(rawTarget) ? rawTarget : CrashGuard.homeURL
        lastFailedURL = safeTarget
        showErrorOverlay(message: error.localizedDescription, retryURL: safeTarget)
    }

    private func showErrorOverlay(message: String, retryURL: URL, allowAutoRetry: Bool = true) {
        if errorOverlayView == nil {
            let container = UIView()
            container.translatesAutoresizingMaskIntoConstraints = false
            container.backgroundColor = backgroundDark

            let stack = UIStackView()
            stack.translatesAutoresizingMaskIntoConstraints = false
            stack.axis = .vertical
            stack.alignment = .center
            stack.spacing = 12

            let titleLbl = UILabel()
            titleLbl.text = "CineJoy Connection Issue"
            titleLbl.textColor = accentGreen
            titleLbl.font = .systemFont(ofSize: 22, weight: .bold)

            let msgLbl = UILabel()
            msgLbl.text = message
            msgLbl.textColor = UIColor(white: 0.78, alpha: 1.0)
            msgLbl.font = .systemFont(ofSize: 15)
            msgLbl.numberOfLines = 3
            msgLbl.textAlignment = .center
            errorMessageLabel = msgLbl

            let statusLbl = UILabel()
            statusLbl.textColor = UIColor(white: 0.58, alpha: 1.0)
            statusLbl.font = .systemFont(ofSize: 13)
            errorStatusLabel = statusLbl

            var retryConfig = UIButton.Configuration.filled()
            retryConfig.title = "Retry Now"
            retryConfig.baseBackgroundColor = accentGreen
            retryConfig.baseForegroundColor = backgroundDark
            retryConfig.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 28, bottom: 12, trailing: 28)
            retryConfig.cornerStyle = .medium
            let retryBtn = UIButton(configuration: retryConfig)
            retryBtn.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
            retryBtn.addTarget(self, action: #selector(handleManualRetry), for: .touchUpInside)

            stack.addArrangedSubview(titleLbl)
            stack.addArrangedSubview(msgLbl)
            stack.addArrangedSubview(statusLbl)
            stack.addArrangedSubview(retryBtn)
            container.addSubview(stack)
            view.addSubview(container)

            NSLayoutConstraint.activate([
                container.topAnchor.constraint(equalTo: view.topAnchor),
                container.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                container.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                container.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                stack.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 28),
                stack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -28)
            ])
            errorOverlayView = container
        } else {
            errorMessageLabel?.text = message
        }

        errorRetryTimer?.invalidate()
        errorRetryTimer = nil
        if allowAutoRetry {
            let delay = min(3.0 * pow(2.0, Double(min(failedNavigationAttempt, 2))), 12.0)
            failedNavigationAttempt += 1
            errorStatusLabel?.text = "Retrying in \(Int(delay))s..."
            errorRetryTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                self?.webView.load(URLRequest(url: retryURL))
            }
        } else {
            errorStatusLabel?.text = "Tap Retry Now to reload"
        }
    }

    private func hideErrorOverlay() {
        errorRetryTimer?.invalidate()
        errorRetryTimer = nil
        errorOverlayView?.removeFromSuperview()
        errorOverlayView = nil
        errorMessageLabel = nil
        errorStatusLabel = nil
    }

    @objc private func handleManualRetry() {
        let target = lastFailedURL ?? CrashGuard.homeURL
        errorRetryTimer?.invalidate()
        errorRetryTimer = nil
        errorStatusLabel?.text = "Retrying..."
        crashRecoveryCount = 0
        crashWindowStart = 0
        webView.load(URLRequest(url: target))
    }
}
