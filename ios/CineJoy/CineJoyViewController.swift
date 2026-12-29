import AVFoundation
import Network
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

private final class UserInputObserverGestureRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private let onInput: () -> Void

    init(onInput: @escaping () -> Void) {
        self.onInput = onInput
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onInput()
        super.touchesBegan(touches, with: event)
        state = .failed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        onInput()
        super.touchesEnded(touches, with: event)
        state = .failed
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        return true
    }
}

private final class ScopedPopupViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    let popupWebView: WKWebView
    private let hostLabel = UILabel()

    init(configuration: WKWebViewConfiguration) {
        self.popupWebView = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func displayHost(for url: URL?) -> String {
        guard let host = url?.host, !host.isEmpty else {
            return "External page"
        }
        return host
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 5.0 / 255.0, green: 5.0 / 255.0, blue: 5.0 / 255.0, alpha: 1.0)

        let headerBar = UIView()
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        headerBar.backgroundColor = UIColor(red: 20.0 / 255.0, green: 20.0 / 255.0, blue: 26.0 / 255.0, alpha: 1.0)
        view.addSubview(headerBar)

        hostLabel.translatesAutoresizingMaskIntoConstraints = false
        hostLabel.text = "Loading..."
        hostLabel.textColor = UIColor(red: 228.0 / 255.0, green: 232.0 / 255.0, blue: 238.0 / 255.0, alpha: 1.0)
        hostLabel.font = .systemFont(ofSize: 13, weight: .medium)
        hostLabel.lineBreakMode = .byTruncatingTail
        headerBar.addSubview(hostLabel)

        let closeBtn = UIButton(type: .system)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        closeBtn.tintColor = .white
        closeBtn.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        headerBar.addSubview(closeBtn)

        popupWebView.translatesAutoresizingMaskIntoConstraints = false
        popupWebView.navigationDelegate = self
        popupWebView.uiDelegate = self
        popupWebView.allowsLinkPreview = false
        popupWebView.isInspectable = false
        view.addSubview(popupWebView)

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 44),

            hostLabel.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 16),
            hostLabel.trailingAnchor.constraint(equalTo: closeBtn.leadingAnchor, constant: -12),
            hostLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            closeBtn.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -12),
            closeBtn.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            closeBtn.widthAnchor.constraint(equalToConstant: 32),
            closeBtn.heightAnchor.constraint(equalToConstant: 32),

            popupWebView.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            popupWebView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            popupWebView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            popupWebView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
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

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        hostLabel.text = Self.displayHost(for: webView.url)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        hostLabel.text = Self.displayHost(for: webView.url)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        hostLabel.text = Self.displayHost(for: webView.url)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let isMain = navigationAction.targetFrame?.isMainFrame ?? true
        if AdBlockerRules.isAllowedNavigationURL(navigationAction.request.url, isMainFrame: isMain) {
            if isMain, let url = navigationAction.request.url, url.absoluteString != "about:blank" {
                hostLabel.text = Self.displayHost(for: url)
            }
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
    private static let blankWatchdogDelaySeconds: TimeInterval = 12.0
    private static let autoUpdateEnabledKey = "cinejoy_auto_update_enabled"
    private static let blankPageJS = "(function(){try{if(!document.body)return \"ready\";function isCj(el){return !!(el&&typeof el.id===\"string\"&&el.id.indexOf(\"cinejoy-\")===0);}function hasTxt(n){if(!n)return false;if(n.nodeType===3)return !!(n.nodeValue&&n.nodeValue.replace(/^\\s+|\\s+$/g,\"\"));if(n.nodeType!==1)return false;var tg=n.tagName?String(n.tagName).toUpperCase():\"\";if(tg===\"SCRIPT\"||tg===\"STYLE\"||tg===\"NOSCRIPT\"||tg===\"TEMPLATE\"||isCj(n))return false;var hc=false;try{hc=!!(n.querySelector&&n.querySelector('[id^=\"cinejoy-\"]'));}catch(e){hc=true;}if(!hc){var ot=typeof n.innerText===\"string\"?n.innerText.replace(/^\\s+|\\s+$/g,\"\"):\"\";return !!ot;}var ks=n.childNodes;for(var i=0;i<ks.length;i++){if(hasTxt(ks[i]))return true;}return false;}if(hasTxt(document.body))return \"ready\";var ms=document.querySelectorAll(\"video, iframe, canvas, img, svg\");for(var j=0;j<ms.length;j++){var c=ms[j],ic=false;while(c&&c!==document.documentElement){if(isCj(c)){ic=true;break;}c=c.parentElement;}if(!ic)return \"ready\";}return \"blank\";}catch(e){return \"ready\";}})()"

    private var webView: WKWebView!
    private var compiledContentRuleList: WKContentRuleList?
    private var hasStartedInitialLoad = false
    private var nativePlayerController: NativePlayerOverlayController!
    private let updateNotifier = GitHubUpdateNotifier()
    private var pendingUpdateBannerJSON: String?
    private var updateReachedPage = false
    private var splashOverlayView: UIView?
    private var splashTimeoutTimer: Timer?
    private var splashDismissed = false
    private var splashNoticeLabel: UILabel?
    private var splashTimedOut = false
    private var hasCommittedPage = false
    private var errorFromNetwork = false
    private var pathMonitor: NWPathMonitor?
    private var pathWasLost = false
    private var errorOverlayView: UIView?
    private var errorMessageLabel: UILabel?
    private var errorStatusLabel: UILabel?
    private var errorHomeButton: UIButton?
    private lazy var pageDownloads = PageDownloads { [weak self] file in
        self?.offerToSave(file)
    }
    private var errorRetryTimer: Timer?
    private var blankWatchdogTimer: Timer?
    private var blankWatchdogGeneration: Int = 0
    private var blankReloadAttemptedURL: URL?
    private var updateInitialTimer: Timer?
    private var updatePeriodicTimer: Timer?
    private var keyboardHideObserver: NSObjectProtocol?
    private var failedNavigationAttempt = 0
    private var crashRecoveryCount = 0
    private var crashWindowStart: TimeInterval = 0
    private var needsForegroundReload = false
    private var lastFailedURL: URL?
    private var isWatchRoute = false
    private var isWebExternalPlaybackActive = false
    private var currentBridgeToken: String?
    private var lastNativeUserInputTime: TimeInterval = 0
    private var isConfirmationPresented = false

    private let backgroundDark = UIColor(red: 5.0 / 255.0, green: 5.0 / 255.0, blue: 5.0 / 255.0, alpha: 1.0)
    private let accentGreen = UIColor(red: 149.0 / 255.0, green: 1.0, blue: 80.0 / 255.0, alpha: 1.0)

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }

    override var prefersStatusBarHidden: Bool {
        return isWatchRoute || (nativePlayerController?.isPresented == true)
    }

    override var prefersHomeIndicatorAutoHidden: Bool {
        return isWatchRoute || (nativePlayerController?.isPresented == true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = backgroundDark

        nativePlayerController = NativePlayerOverlayController(
            hostViewController: self,
            onVisibilityChanged: { [weak self] visible in
                guard let self = self else { return }
                self.webView?.setAllMediaPlaybackSuspended(visible, completionHandler: nil)
                self.setNeedsStatusBarAppearanceUpdate()
                self.setNeedsUpdateOfHomeIndicatorAutoHidden()
            },
            onPlaybackClosed: { [weak self] seconds in
                self?.reportNativePlayerPositionToWeb(seconds)
            }
        )

        configureWebView()
        attachBrandedSplashOverlay()
        observeKeyboardReset()
        scheduleUpdateChecks()

        let initialURL = CrashGuard.consumeRecoveryURL()
        startPathMonitor()
        lastFailedURL = initialURL
        AdBlockerRules.loadContentRuleList { [weak self] ruleList in
            guard let self = self else { return }
            if let list = ruleList {
                self.compiledContentRuleList = list
                self.webView.configuration.userContentController.add(list)
            }
            self.startInitialLoadIfNeeded(initialURL)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.startInitialLoadIfNeeded(initialURL)
        }
    }

    private func startInitialLoadIfNeeded(_ url: URL) {
        guard !hasStartedInitialLoad else { return }
        hasStartedInitialLoad = true
        webView.load(URLRequest(url: url))
    }

    private func reportNativePlayerPositionToWeb(_ seconds: Double) {
        guard seconds.isFinite && seconds > 1.0 else { return }
        let js = "(function(){try{var v=document.querySelector('video');if(v&&isFinite(\(seconds))&&\(seconds)>1){try{v.currentTime=\(seconds);}catch(e){}}var r=document.documentElement;if(r){r.setAttribute('data-cj-native-player-closed',JSON.stringify({positionSeconds:\(seconds)}));}try{document.dispatchEvent(new CustomEvent('__cj_native_player_closed'));}finally{if(r){r.removeAttribute('data-cj-native-player-closed');}}}catch(e){}})();"
        evaluateInBridgeWorld(js)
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

        let notice = UILabel()
        notice.translatesAutoresizingMaskIntoConstraints = false
        notice.text = StartupPolicy.slowMessage
        notice.textColor = UIColor(white: 0.72, alpha: 1.0)
        notice.font = .systemFont(ofSize: 15)
        notice.textAlignment = .center
        notice.numberOfLines = 2
        notice.isHidden = true
        overlay.addSubview(notice)
        splashNoticeLabel = notice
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
            stack.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
            notice.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: 22),
            notice.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: 28),
            notice.trailingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: -28)
        ])

        splashOverlayView = overlay
        splashTimeoutTimer?.invalidate()
        let timer = Timer(timeInterval: StartupPolicy.splashSeconds, repeats: false) { [weak self] _ in
            self?.handleSplashTimeout()
        }
        RunLoop.main.add(timer, forMode: .common)
        splashTimeoutTimer = timer
    }

    private func handleSplashTimeout() {
        splashTimedOut = true
        guard StartupPolicy.keepSplash(pageCommitted: hasCommittedPage, errorVisible: errorOverlayView != nil) else {
            dismissSplashOverlay()
            return
        }
        splashNoticeLabel?.isHidden = false
        splashTimeoutTimer?.invalidate()
        let timer = Timer(timeInterval: StartupPolicy.slowLoadSeconds - StartupPolicy.splashSeconds, repeats: false) { [weak self] _ in
            self?.handleSlowInitialLoad()
        }
        RunLoop.main.add(timer, forMode: .common)
        splashTimeoutTimer = timer
    }

    private func handleSlowInitialLoad() {
        guard !splashDismissed else { return }
        dismissSplashOverlay()
        guard StartupPolicy.keepSplash(pageCommitted: hasCommittedPage, errorVisible: errorOverlayView != nil) else { return }
        showErrorOverlay(
            message: StartupPolicy.slowMessage,
            retryURL: lastFailedURL ?? CrashGuard.homeURL,
            allowAutoRetry: false,
            fromNetwork: true
        )
    }

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            DispatchQueue.main.async { [weak self] in
                self?.handlePathChange(online: online)
            }
        }
        monitor.start(queue: DispatchQueue(label: "pk.cinejoy.path", qos: .utility))
        pathMonitor = monitor
    }

    private func handlePathChange(online: Bool) {
        guard online else {
            pathWasLost = true
            return
        }
        guard pathWasLost else { return }
        pathWasLost = false
        DispatchQueue.main.asyncAfter(deadline: .now() + StartupPolicy.networkReturnDelaySeconds) { [weak self] in
            self?.nativePlayerController?.networkReturned()
            guard let self = self,
                  StartupPolicy.retryOnNetworkReturn(
                      wasLost: true,
                      errorVisible: self.errorOverlayView != nil,
                      errorFromNetwork: self.errorFromNetwork
                  ) else { return }
            self.errorRetryTimer?.invalidate()
            self.errorRetryTimer = nil
            self.failedNavigationAttempt = 0
            self.errorStatusLabel?.text = "Back online. Reloading..."
            self.webView.load(URLRequest(url: self.lastFailedURL ?? CrashGuard.homeURL))
        }
    }

    private func dismissSplashOverlay() {
        splashTimeoutTimer?.invalidate()
        splashTimeoutTimer = nil
        guard !splashDismissed else { return }
        splashDismissed = true
        guard let overlay = splashOverlayView else { return }
        splashOverlayView = nil
        splashNoticeLabel = nil
        UIView.animate(withDuration: 0.10, animations: {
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

    private func rotateBridgeToken(for url: URL?) {
        if AdBlockerRules.isCineJoyHttpsURL(url) {
            currentBridgeToken = BridgeTokenValidator.generateTokenHex()
        } else {
            currentBridgeToken = nil
        }
    }

    private func evaluateInBridgeWorld(_ script: String) {
        guard AdBlockerRules.isCineJoyHttpsURL(webView?.url) else {
            return
        }
        webView.evaluateJavaScript(script, in: nil, in: .defaultClient, completionHandler: nil)
    }

    private func pushBridgeTokenToWeb() {
        guard AdBlockerRules.isCineJoyHttpsURL(webView?.url),
              let token = currentBridgeToken,
              let data = try? JSONSerialization.data(withJSONObject: [token], options: []),
              let arrStr = String(data: data, encoding: .utf8),
              arrStr.count >= 4 else {
            return
        }
        let tokenLiteral = String(arrStr.dropFirst().dropLast())
        evaluateInBridgeWorld("if (window.__cinejoySetBridgeToken) { window.__cinejoySetBridgeToken(\(tokenLiteral)); }")
    }

    private func resetWebApplyState() {
        evaluateInBridgeWorld("if (window.__cinejoyResetApplyState) { window.__cinejoyResetApplyState(); }")
    }

    private func presentBridgeConfirmation(
        title: String,
        message: String,
        confirmTitle: String,
        onConfirm: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        guard viewIfLoaded?.window != nil,
              presentedViewController == nil,
              !isConfirmationPresented else {
            onCancel()
            return
        }
        isConfirmationPresented = true
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in
            self?.isConfirmationPresented = false
            onCancel()
        })
        alert.addAction(UIAlertAction(title: confirmTitle, style: .default) { [weak self] _ in
            self?.isConfirmationPresented = false
            onConfirm()
        })
        present(alert, animated: true)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        lastNativeUserInputTime = ProcessInfo.processInfo.systemUptime
        super.pressesBegan(presses, with: event)
    }

    private func syncNativeAutoUpdateStateToWeb() {
        guard AdBlockerRules.isCineJoyHttpsURL(webView?.url) else {
            return
        }
        let autoEnabled = isAutoUpdateEnabled()
        let enabled = autoEnabled ? "true" : "false"
        evaluateInBridgeWorld(
            "if (window.__cinejoySyncNativeAutoUpdate) { window.__cinejoySyncNativeAutoUpdate(\(enabled)); }"
        )
        if let stateJson = updateNotifier.buildSyncStateJSON(autoUpdateEnabled: autoEnabled) {
            evaluateInBridgeWorld(
                "if (window.__cinejoySyncUpdateState) { window.__cinejoySyncUpdateState(\(stateJson)); }"
            )
        }
    }

    private func runUpdateCheck() {
        guard isAutoUpdateEnabled() else { return }
        updateNotifier.checkForUpdateDetailed(manual: false) { [weak self] result in
            guard let self = self else { return }
            self.syncNativeAutoUpdateStateToWeb()
            if result.status == .available, let json = result.notice?.toBannerJSON() {
                self.pendingUpdateBannerJSON = json
                self.pushUpdateBannerIfReady()
            } else if self.removeWithdrawnUpdateBanner(result) {
                self.deliverUpdateCheckResult(result)
            }
        }
    }

    private func removeWithdrawnUpdateBanner(_ result: IOSUpdateCheckResult) -> Bool {
        guard updateNotifier.nothingIsReady(result) else { return false }
        pendingUpdateBannerJSON = nil
        guard updateReachedPage else { return false }
        updateReachedPage = false
        evaluateInBridgeWorld(
            "if (window.__cinejoyShowUpdateBanner) { window.__cinejoyShowUpdateBanner(null); }"
        )
        return true
    }

    private func deliverUpdateCheckResult(_ result: IOSUpdateCheckResult) {
        guard AdBlockerRules.isCineJoyHttpsURL(webView?.url),
              let resultJSON = result.toResultJSON() else {
            return
        }
        evaluateInBridgeWorld(
            "if (window.__cinejoyUpdateCheckResult) { window.__cinejoyUpdateCheckResult(\(resultJSON)); }"
        )
    }

    deinit {
        pathMonitor?.cancel()
        splashTimeoutTimer?.invalidate()
        errorRetryTimer?.invalidate()
        blankWatchdogTimer?.invalidate()
        updateInitialTimer?.invalidate()
        updatePeriodicTimer?.invalidate()
        updateNotifier.cancel()
        if let obs = keyboardHideObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        webView?.scrollView.delegate = nil
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "cinejoyNative", contentWorld: .defaultClient)
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        if UIApplication.shared.applicationState == .background {
            let keepBackgroundPlayback = nativePlayerController.isPictureInPictureActive ||
                nativePlayerController.isExternalPlaybackActive ||
                isWebExternalPlaybackActive
            if !keepBackgroundPlayback {
                webView?.evaluateJavaScript(
                    "if (window.__cinejoyReleaseMedia) { window.__cinejoyReleaseMedia(true); }",
                    in: nil,
                    in: .defaultClient,
                    completionHandler: nil
                )
            }
        }
    }

    func releaseMediaResourcesForBackground() {
        nativePlayerController.releaseForBackground()
        let keepBackgroundPlayback = nativePlayerController.isPictureInPictureActive ||
            nativePlayerController.isExternalPlaybackActive ||
            isWebExternalPlaybackActive
        if !keepBackgroundPlayback {
            webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
            webView.evaluateJavaScript(
                "if (window.__cinejoyReleaseMedia) { window.__cinejoyReleaseMedia(false); }",
                in: nil,
                in: .defaultClient,
                completionHandler: nil
            )
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func restoreMediaResourcesForForeground() {
        if needsForegroundReload {
            needsForegroundReload = false
            nativePlayerController.restoreFromBackground()
            webView.setAllMediaPlaybackSuspended(nativePlayerController.isPresented, completionHandler: nil)
            let recoveryURL = CrashGuard.consumeRecoveryURL()
            webView.load(URLRequest(url: recoveryURL))
            return
        }
        nativePlayerController.restoreFromBackground()
        if isWatchRoute {
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        webView.setAllMediaPlaybackSuspended(nativePlayerController.isPresented, completionHandler: nil)
        webView.evaluateJavaScript(
            "if (window.__cinejoyResumeMedia) { window.__cinejoyResumeMedia(); }",
            in: nil,
            in: .defaultClient,
            completionHandler: nil
        )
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
        contentController.add(WeakScriptMessageHandler(delegate: self), contentWorld: .defaultClient, name: "cinejoyNative")
        contentController.addUserScript(
            WKUserScript(
                source: CineJoyWebScripts.documentStartSource,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true,
                in: .page
            )
        )
        contentController.addUserScript(
            WKUserScript(
                source: CineJoyWebScripts.documentEndSource,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: .defaultClient
            )
        )

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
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

        let inputObserver = UserInputObserverGestureRecognizer { [weak self] in
            self?.lastNativeUserInputTime = ProcessInfo.processInfo.systemUptime
        }
        wk.addGestureRecognizer(inputObserver)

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
        updateReachedPage = true
        evaluateInBridgeWorld(
            "if (window.__cinejoyShowUpdateBanner) { window.__cinejoyShowUpdateBanner(\(json)); }"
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
        let origin = message.frameInfo.securityOrigin
        let validOrigin = origin.protocol.lowercased() == "https" &&
            AdBlockerRules.isCineJoyHost(origin.host) &&
            (origin.port == 0 || origin.port == 443)
        guard message.name == "cinejoyNative",
              validOrigin,
              let dict = message.body as? [String: Any],
              BridgeTokenValidator.validateCall(
                  providedToken: dict["token"] as? String,
                  expectedToken: currentBridgeToken,
                  topFrameURL: message.frameInfo.request.url,
                  isMainFrame: message.frameInfo.isMainFrame
              ),
              let msgType = dict["type"] as? String else {
            return
        }
        switch msgType {
        case "contentReady":
            cancelBlankWatchdog()
            blankReloadAttemptedURL = nil
            dismissSplashOverlay()
            syncNativeAutoUpdateStateToWeb()
            pushUpdateBannerIfReady()
        case "routeChanged":
            cancelBlankWatchdog()
            let nextWatch = (dict["isWatch"] as? Bool) ?? false
            if isWatchRoute != nextWatch {
                isWatchRoute = nextWatch
                webView.scrollView.bounces = !nextWatch
                setNeedsStatusBarAppearanceUpdate()
                setNeedsUpdateOfHomeIndicatorAutoHidden()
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
            guard BridgeTokenValidator.isRecentUserGesture(lastInputTime: lastNativeUserInputTime),
                  let targetURL = updateNotifier.latestNotice?.releaseURL ?? updateNotifier.lastAvailableReleaseURL,
                  GitHubUpdateNotifier.isAllowedReleasePageURL(targetURL) else {
                resetWebApplyState()
                return
            }
            presentBridgeConfirmation(
                title: "Download Update",
                message: "Open the update release page in your browser?",
                confirmTitle: "Open Release",
                onConfirm: {
                    UIApplication.shared.open(targetURL, options: [:], completionHandler: nil)
                },
                onCancel: { [weak self] in
                    self?.resetWebApplyState()
                }
            )
        case "openBetaSite":
            guard BridgeTokenValidator.isRecentUserGesture(lastInputTime: lastNativeUserInputTime) else {
                return
            }
            UIApplication.shared.open(GitHubUpdateNotifier.betaSiteURL, options: [:], completionHandler: nil)
        case "dismissUpdateBanner":
            pendingUpdateBannerJSON = nil
            updateNotifier.dismissCurrentNotice()
        case "checkForUpdatesNow":
            updateNotifier.checkForUpdateDetailed(manual: true) { [weak self] result in
                guard let self = self else { return }
                self.syncNativeAutoUpdateStateToWeb()
                if result.status == .available, let json = result.notice?.toBannerJSON() {
                    self.pendingUpdateBannerJSON = json
                    self.pushUpdateBannerIfReady()
                } else {
                    _ = self.removeWithdrawnUpdateBanner(result)
                }
                self.deliverUpdateCheckResult(result)
            }
        case "setAutoUpdateEnabled":
            guard let enabled = dict["enabled"] as? Bool else {
                return
            }
            guard BridgeTokenValidator.isRecentUserGesture(lastInputTime: lastNativeUserInputTime) else {
                syncNativeAutoUpdateStateToWeb()
                return
            }
            let title = enabled ? "Enable Auto-Update?" : "Disable Auto-Update?"
            let msg = enabled
                ? "Allow CineJoy to check for available app updates automatically?"
                : "Turn off automatic app update checks?"
            presentBridgeConfirmation(
                title: title,
                message: msg,
                confirmTitle: enabled ? "Enable" : "Disable",
                onConfirm: { [weak self] in
                    guard let self = self else { return }
                    UserDefaults.standard.set(enabled, forKey: Self.autoUpdateEnabledKey)
                    if enabled {
                        if self.pendingUpdateBannerJSON != nil {
                            self.pushUpdateBannerIfReady()
                        } else {
                            self.runUpdateCheck()
                        }
                    }
                },
                onCancel: { [weak self] in
                    self?.syncNativeAutoUpdateStateToWeb()
                }
            )
        case "openNativePlayer":
            guard let streamUrl = dict["streamUrl"] as? String,
                  AdBlockerRules.isAllowedMediaURL(streamUrl),
                  BridgeTokenValidator.isRecentUserGesture(lastInputTime: lastNativeUserInputTime) else {
                return
            }
            let rawHeaders = (dict["headers"] as? [String: String]) ?? [:]
            let headers = AdBlockerRules.sanitizeMediaHeaders(rawHeaders)
            let rawStart = (dict["startPositionSeconds"] as? Double) ?? 0
            let startPos = (rawStart.isFinite && rawStart > 0) ? rawStart : 0
            let hostLabel = URL(string: streamUrl)?.host ?? "media stream"
            presentBridgeConfirmation(
                title: "Open Native Player?",
                message: "Switch to the native video player for \(hostLabel)?",
                confirmTitle: "Open Player",
                onConfirm: { [weak self] in
                    self?.nativePlayerController.open(urlString: streamUrl, headers: headers, startPositionSeconds: startPos)
                },
                onCancel: {}
            )
        default:
            break
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if PageDownloads.isFile(navigationAction.request.url, asksToDownload: navigationAction.shouldPerformDownload) {
            decisionHandler(.download)
            return
        }
        if navigationAction.navigationType == .linkActivated,
           let link = navigationAction.request.url,
           AdBlockerRules.isContactMail(link) {
            decisionHandler(.cancel)
            openContactMail(link)
            return
        }
        if navigationAction.navigationType == .linkActivated,
           navigationAction.targetFrame == nil,
           let page = AdBlockerRules.youTubeVideoPage(navigationAction.request.url) {
            decisionHandler(.cancel)
            UIApplication.shared.open(page)
            return
        }
        let isMain = navigationAction.targetFrame?.isMainFrame ?? true
        if AdBlockerRules.isAllowedNavigationURL(navigationAction.request.url, isMainFrame: isMain) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        pageDownloads.start(download)
    }

    private func openContactMail(_ link: URL) {
        UIApplication.shared.open(link, options: [:]) { [weak self] opened in
            guard let self = self, !opened, self.viewIfLoaded?.window != nil, self.presentedViewController == nil else {
                return
            }
            let alert = UIAlertController(title: "No mail app found", message: "You can write to contact@cinejoy.pk.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            self.present(alert, animated: true)
        }
    }

    private func offerToSave(_ file: URL) {
        guard viewIfLoaded?.window != nil, presentedViewController == nil else {
            PageDownloads.discard(file)
            return
        }
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        present(picker, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard navigationAction.sourceFrame.isMainFrame,
              let url = navigationAction.request.url,
              url.absoluteString != "about:blank",
              AdBlockerRules.isAllowedNavigationURL(url, isMainFrame: true) else {
            return nil
        }
        let popupConfig = configuration
        let popupController = WKUserContentController()
        if let ruleList = compiledContentRuleList {
            popupController.add(ruleList)
        }
        popupConfig.userContentController = popupController
        let popupVC = ScopedPopupViewController(configuration: popupConfig)
        if viewIfLoaded?.window != nil && presentedViewController == nil {
            present(popupVC, animated: true)
            return popupVC.popupWebView
        }
        return nil
    }

    private func dialogTitle(for frame: WKFrameInfo) -> String {
        let host = frame.securityOrigin.host
        if !host.isEmpty {
            return host
        }
        return webView.url?.host ?? "Page"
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
        let alert = UIAlertController(title: dialogTitle(for: frame), message: String(message.prefix(600)), preferredStyle: .alert)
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
        let alert = UIAlertController(title: dialogTitle(for: frame), message: String(message.prefix(600)), preferredStyle: .alert)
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
        let alert = UIAlertController(title: dialogTitle(for: frame), message: String(prompt.prefix(600)), preferredStyle: .alert)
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

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        cancelBlankWatchdog()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        cancelBlankWatchdog()
        hasCommittedPage = true
        hideErrorOverlay()
        if splashTimedOut {
            dismissSplashOverlay()
        }
        failedNavigationAttempt = 0
        rotateBridgeToken(for: webView.url)
        pushBridgeTokenToWeb()
        if let currentURL = webView.url?.absoluteString {
            CrashGuard.saveLastURL(currentURL)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if !AdBlockerRules.isCineJoyHttpsURL(webView.url) {
            dismissSplashOverlay()
        } else if currentBridgeToken == nil {
            rotateBridgeToken(for: webView.url)
        }
        hideErrorOverlay()
        failedNavigationAttempt = 0
        if let currentURL = webView.url?.absoluteString {
            CrashGuard.saveLastURL(currentURL)
        }
        pushBridgeTokenToWeb()
        syncNativeAutoUpdateStateToWeb()
        pushUpdateBannerIfReady()
        scheduleBlankWatchdog(for: webView.url)
    }

    private func cancelBlankWatchdog() {
        blankWatchdogTimer?.invalidate()
        blankWatchdogTimer = nil
        blankWatchdogGeneration += 1
    }

    private func scheduleBlankWatchdog(for url: URL?) {
        cancelBlankWatchdog()
        guard let url = url,
              AdBlockerRules.isCineJoyHttpsURL(url),
              !url.path.contains("/watch/"),
              !nativePlayerController.isPresented,
              errorOverlayView == nil else {
            return
        }
        let gen = blankWatchdogGeneration
        let timer = Timer(timeInterval: Self.blankWatchdogDelaySeconds, repeats: false) { [weak self] _ in
            self?.checkBlankPage(expectedURL: url, generation: gen)
        }
        RunLoop.main.add(timer, forMode: .common)
        blankWatchdogTimer = timer
    }

    private func checkBlankPage(expectedURL: URL, generation: Int) {
        guard generation == blankWatchdogGeneration,
              let currentURL = webView.url,
              currentURL == expectedURL,
              !currentURL.path.contains("/watch/"),
              !nativePlayerController.isPresented,
              errorOverlayView == nil else {
            return
        }
        webView.evaluateJavaScript(Self.blankPageJS) { [weak self] raw, _ in
            guard let self = self,
                  generation == self.blankWatchdogGeneration,
                  let status = raw as? String,
                  status == "blank",
                  let latestURL = self.webView.url,
                  latestURL == expectedURL,
                  !latestURL.path.contains("/watch/"),
                  !self.nativePlayerController.isPresented,
                  self.errorOverlayView == nil else {
                return
            }
            if self.blankReloadAttemptedURL == expectedURL {
                self.dismissSplashOverlay()
                self.lastFailedURL = expectedURL
                self.showErrorOverlay(
                    message: "This page did not finish loading.",
                    retryURL: expectedURL,
                    allowAutoRetry: false
                )
            } else {
                self.blankReloadAttemptedURL = expectedURL
                let dataTypes: Set<String> = [
                    WKWebsiteDataTypeDiskCache,
                    WKWebsiteDataTypeMemoryCache,
                    WKWebsiteDataTypeServiceWorkerRegistrations
                ]
                WKWebsiteDataStore.default().removeData(ofTypes: dataTypes, modifiedSince: .distantPast) { [weak self] in
                    DispatchQueue.main.async {
                        self?.webView?.reloadFromOrigin()
                    }
                }
            }
        }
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
        cancelBlankWatchdog()
        isWebExternalPlaybackActive = false
        if UIApplication.shared.applicationState == .background {
            needsForegroundReload = true
            return
        }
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
                message: "The page stopped several times.",
                retryURL: CrashGuard.homeURL,
                allowAutoRetry: false
            )
            return
        }
        let recoveryURL = CrashGuard.consumeRecoveryURL()
        webView.load(URLRequest(url: recoveryURL))
    }

    private func handleLoadFailure(_ error: Error) {
        cancelBlankWatchdog()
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
        showErrorOverlay(message: error.localizedDescription, retryURL: safeTarget, fromNetwork: true)
    }

    private func showErrorOverlay(message: String, retryURL: URL, allowAutoRetry: Bool = true, fromNetwork: Bool = false) {
        errorFromNetwork = fromNetwork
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

            var homeConfig = UIButton.Configuration.plain()
            homeConfig.title = "Go Home"
            homeConfig.baseForegroundColor = accentGreen
            homeConfig.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 28, bottom: 12, trailing: 28)
            let homeBtn = UIButton(configuration: homeConfig)
            homeBtn.addTarget(self, action: #selector(handleGoHome), for: .touchUpInside)
            stack.addArrangedSubview(homeBtn)
            errorHomeButton = homeBtn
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
        errorHomeButton?.isHidden = !StartupPolicy.offersHome(failedURL: retryURL)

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
        errorHomeButton = nil
    }

    @objc private func handleGoHome() {
        CrashGuard.clearRecoveryURL()
        lastFailedURL = CrashGuard.homeURL
        errorHomeButton?.isHidden = true
        handleManualRetry()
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
