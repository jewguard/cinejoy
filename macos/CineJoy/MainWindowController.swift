import AppKit
import Darwin
import WebKit

private final class WeakMacScriptHandler: NSObject, WKScriptMessageHandler {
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

private final class MacPopupWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    let popupWebView: WKWebView
    var onClose: (() -> Void)?

    init(configuration: WKWebViewConfiguration) {
        let popup = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 640), configuration: configuration)
        popup.allowsLinkPreview = false
        self.popupWebView = popup
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.appearance = NSAppearance(named: .darkAqua)
        win.title = "CineJoy"
        win.backgroundColor = NSColor(red: 5.0 / 255.0, green: 5.0 / 255.0, blue: 5.0 / 255.0, alpha: 1.0)
        win.isReleasedWhenClosed = false
        win.contentView = popup
        win.center()
        super.init(window: win)
        win.delegate = self
        popup.navigationDelegate = self
        popup.uiDelegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func windowWillClose(_ notification: Notification) {
        popupWebView.stopLoading()
        popupWebView.navigationDelegate = nil
        popupWebView.uiDelegate = nil
        onClose?()
        onClose = nil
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

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        close()
    }

    func webViewDidClose(_ webView: WKWebView) {
        close()
    }
}

final class MainWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {

    private static let homeURL = URL(string: "https://cinejoy.pk")!
    private static let lastUrlKey = "cinejoy_mac_last_url"
    private static let dismissedDownloadVersionKey = "cinejoy_mac_dismissed_download_version"
    private static let autoUpdateEnabledKey = "cinejoy_mac_auto_update_enabled"
    private static let maxCrashRecoveries = 3
    private static let crashWindowSeconds: TimeInterval = 30.0
    private static let splashTimeoutSeconds: TimeInterval = 3.5

    private let updater: GitHubUpdater
    private var webView: WKWebView!
    private var splashOverlay: NSView?
    private var splashTimeoutTimer: Timer?
    private var splashDismissed = false
    private var errorOverlay: NSView?
    private var errorMessageLabel: NSTextField?
    private var errorStatusLabel: NSTextField?
    private var errorRetryTimer: Timer?
    private var updateInitialTimer: Timer?
    private var updatePeriodicTimer: Timer?
    private var failedAttempts = 0
    private var crashRecoveryCount = 0
    private var crashWindowStart: TimeInterval = 0
    private var lastFailedURL: URL = MainWindowController.homeURL
    private var pendingUpdateBannerJSON: String?
    private var pendingUpdateBannerVersion: String?
    private var pendingUpdateCanApplyInPlace = false
    private var dismissedBannerVersion: String?
    private var activePopup: MacPopupWindowController?
    private var isRestartingForUpdate = false

    init(updater: GitHubUpdater) {
        self.updater = updater
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let winWidth = min(1280.0, max(800.0, visible.width - 40.0))
        let winHeight = min(800.0, max(500.0, visible.height - 40.0))
        let originX = visible.origin.x + floor((visible.width - winWidth) / 2.0)
        let originY = visible.origin.y + floor((visible.height - winHeight) / 2.0)
        let contentRect = NSRect(x: originX, y: originY, width: winWidth, height: winHeight)
        let win = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.appearance = NSAppearance(named: .darkAqua)
        win.title = "CineJoy"
        win.titlebarAppearsTransparent = false
        win.backgroundColor = NSColor(red: 5.0 / 255.0, green: 5.0 / 255.0, blue: 5.0 / 255.0, alpha: 1.0)
        win.minSize = NSSize(width: 800, height: 500)
        win.isMovable = true
        win.collectionBehavior = [.fullScreenPrimary, .managed]
        win.isReleasedWhenClosed = false
        super.init(window: win)
        win.delegate = self
        setupWebView(in: win)
        scheduleUpdateChecks()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        splashTimeoutTimer?.invalidate()
        errorRetryTimer?.invalidate()
        updateInitialTimer?.invalidate()
        updatePeriodicTimer?.invalidate()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "cinejoyNative")
    }

    func showWindow() {
        window?.makeKeyAndOrderFront(nil)
    }

    func reloadWebView() {
        if errorOverlay != nil {
            handleManualRetry()
            return
        }
        if let url = webView.url, AdBlockerRules.isCineJoyHttpsURL(url) {
            webView.reload()
        } else {
            webView.load(URLRequest(url: Self.homeURL))
        }
    }

    func toggleFullscreen() {
        window?.toggleFullScreen(nil)
    }

    func windowWillClose(_ notification: Notification) {
        splashTimeoutTimer?.invalidate()
        splashTimeoutTimer = nil
        errorRetryTimer?.invalidate()
        errorRetryTimer = nil
        updateInitialTimer?.invalidate()
        updateInitialTimer = nil
        updatePeriodicTimer?.invalidate()
        updatePeriodicTimer = nil
        activePopup?.close()
        activePopup = nil
        if !isRestartingForUpdate {
            webView?.closeAllMediaPresentations(completionHandler: nil)
            webView?.stopLoading()
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        webView.requestMediaPlaybackState { [weak self] state in
            guard let self = self, self.window?.isMiniaturized == true else { return }
            if state == .none || state == .paused {
                self.webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
            }
        }
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        webView.setAllMediaPlaybackSuspended(false, completionHandler: nil)
    }

    private func dynamicMacSafariApplicationName() -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let safariMajor = max(17, os.majorVersion + 3)
        return "Version/\(safariMajor).\(os.minorVersion) Safari/605.1.15"
    }

    private func setupWebView(in win: NSWindow) {
        let rootView = NSView(frame: win.contentLayoutRect)
        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = NSColor(red: 5.0 / 255.0, green: 5.0 / 255.0, blue: 5.0 / 255.0, alpha: 1.0).cgColor
        win.contentView = rootView

        let contentController = WKUserContentController()
        contentController.add(WeakMacScriptHandler(delegate: self), name: "cinejoyNative")
        contentController.addUserScript(
            WKUserScript(
                source: DesktopWebScripts.documentStartSource,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
        )
        contentController.addUserScript(
            WKUserScript(
                source: DesktopWebScripts.documentEndSource,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
        )

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true
        config.applicationNameForUserAgent = dynamicMacSafariApplicationName()

        let wk = WKWebView(frame: rootView.bounds, configuration: config)
        wk.autoresizingMask = [.width, .height]
        wk.navigationDelegate = self
        wk.uiDelegate = self
        wk.allowsBackForwardNavigationGestures = true
        wk.allowsLinkPreview = false
        wk.allowsMagnification = false
        wk.setValue(false, forKey: "drawsBackground")
        rootView.addSubview(wk)
        webView = wk

        attachBrandedSplashOverlay(in: rootView)

        AdBlockerRules.compileContentRuleList { [weak self] ruleList in
            guard let self = self, let list = ruleList else { return }
            self.webView.configuration.userContentController.add(list)
        }

        let initialURL = loadSavedURL()
        webView.load(URLRequest(url: initialURL))
    }

    private func attachBrandedSplashOverlay(in rootView: NSView) {
        let overlay = NSView(frame: rootView.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.wantsLayer = true
        overlay.layer?.backgroundColor = NSColor(red: 5.0 / 255.0, green: 5.0 / 255.0, blue: 5.0 / 255.0, alpha: 1.0).cgColor

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false

        let logoView = NSImageView()
        logoView.translatesAutoresizingMaskIntoConstraints = false
        logoView.imageScaling = .scaleProportionallyUpOrDown
        logoView.image = NSImage(named: NSImage.Name("SplashLogo")) ?? NSApp.applicationIconImage
        NSLayoutConstraint.activate([
            logoView.widthAnchor.constraint(equalToConstant: 136),
            logoView.heightAnchor.constraint(equalToConstant: 144)
        ])

        let accentBar = NSView()
        accentBar.translatesAutoresizingMaskIntoConstraints = false
        accentBar.wantsLayer = true
        accentBar.layer?.backgroundColor = NSColor(red: 149.0 / 255.0, green: 1.0, blue: 80.0 / 255.0, alpha: 1.0).cgColor
        accentBar.layer?.cornerRadius = 1.5
        NSLayoutConstraint.activate([
            accentBar.widthAnchor.constraint(equalToConstant: 96),
            accentBar.heightAnchor.constraint(equalToConstant: 3)
        ])

        stack.addArrangedSubview(logoView)
        stack.addArrangedSubview(accentBar)
        overlay.addSubview(stack)
        rootView.addSubview(overlay)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: overlay.centerYAnchor)
        ])

        splashOverlay = overlay
        splashTimeoutTimer?.invalidate()
        let timer = Timer(timeInterval: Self.splashTimeoutSeconds, repeats: false) { [weak self] _ in
            self?.dismissSplash()
        }
        RunLoop.main.add(timer, forMode: .common)
        splashTimeoutTimer = timer
    }

    private func dismissSplash() {
        splashTimeoutTimer?.invalidate()
        splashTimeoutTimer = nil
        guard !splashDismissed else { return }
        splashDismissed = true
        guard let overlay = splashOverlay else { return }
        splashOverlay = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.20
            overlay.animator().alphaValue = 0.0
        }, completionHandler: {
            overlay.removeFromSuperview()
        })
    }

    private func scheduleUpdateChecks() {
        updateInitialTimer?.invalidate()
        updatePeriodicTimer?.invalidate()

        updateInitialTimer = Timer.scheduledTimer(
            withTimeInterval: GitHubUpdater.initialCheckDelaySeconds,
            repeats: false
        ) { [weak self] _ in
            self?.runUpdateCheck()
        }
        if let timer = updateInitialTimer {
            RunLoop.main.add(timer, forMode: .common)
        }

        updatePeriodicTimer = Timer.scheduledTimer(
            withTimeInterval: GitHubUpdater.periodicCheckIntervalSeconds,
            repeats: true
        ) { [weak self] _ in
            self?.runUpdateCheck()
        }
        if let timer = updatePeriodicTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    static func isAutoUpdatePreferenceEnabled() -> Bool {
        if UserDefaults.standard.object(forKey: autoUpdateEnabledKey) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: autoUpdateEnabledKey)
    }

    private func isAutoUpdateEnabled() -> Bool {
        return Self.isAutoUpdatePreferenceEnabled()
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

    private func updateWindowTitle() {
        guard let win = window else { return }
        if isRestartingForUpdate {
            win.title = "CineJoy - Updating..."
            return
        }
        guard isAutoUpdateEnabled(),
              let version = pendingUpdateBannerVersion ?? updater.stagedUpdate?.version else {
            win.title = "CineJoy"
            return
        }
        let persistedDismissed = !pendingUpdateCanApplyInPlace
            ? UserDefaults.standard.string(forKey: Self.dismissedDownloadVersionKey)
            : nil
        if GitHubUpdater.shouldShowBanner(stagedVersion: version, dismissedVersion: dismissedBannerVersion),
           GitHubUpdater.shouldShowBanner(stagedVersion: version, dismissedVersion: persistedDismissed) {
            win.title = "CineJoy - Update v\(version) Ready"
        } else {
            win.title = "CineJoy"
        }
    }

    private func runUpdateCheck() {
        guard isAutoUpdateEnabled(), !isRestartingForUpdate else { return }
        updater.checkForUpdate { [weak self] staged in
            guard let self = self,
                  !self.isRestartingForUpdate,
                  let staged = staged,
                  let json = staged.toBannerJSON() else { return }
            self.pendingUpdateBannerVersion = staged.version
            self.pendingUpdateCanApplyInPlace = staged.canApplyInPlace
            self.pendingUpdateBannerJSON = json
            self.pushUpdateBannerIfReady()
        }
    }

    private func pushUpdateBannerIfReady() {
        updateWindowTitle()
        guard isAutoUpdateEnabled(), !isRestartingForUpdate else { return }
        let persistedDismissed = !pendingUpdateCanApplyInPlace
            ? UserDefaults.standard.string(forKey: Self.dismissedDownloadVersionKey)
            : nil
        guard let json = pendingUpdateBannerJSON,
              let version = pendingUpdateBannerVersion,
              GitHubUpdater.shouldShowBanner(stagedVersion: version, dismissedVersion: dismissedBannerVersion),
              GitHubUpdater.shouldShowBanner(stagedVersion: version, dismissedVersion: persistedDismissed),
              AdBlockerRules.isCineJoyHttpsURL(webView?.url) else {
            return
        }
        webView.evaluateJavaScript(
            "if (window.__cinejoyShowUpdateBanner) { window.__cinejoyShowUpdateBanner(\(json)); }",
            completionHandler: nil
        )
    }

    private func saveLastURL(_ url: URL?) {
        guard let url = url, AdBlockerRules.isCineJoyHttpsURL(url) else { return }
        UserDefaults.standard.set(url.absoluteString, forKey: Self.lastUrlKey)
    }

    private func loadSavedURL() -> URL {
        if let saved = UserDefaults.standard.string(forKey: Self.lastUrlKey),
           let url = URL(string: saved),
           AdBlockerRules.isCineJoyHttpsURL(url) {
            return url
        }
        return Self.homeURL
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
            dismissSplash()
            syncNativeAutoUpdateStateToWeb()
            pushUpdateBannerIfReady()
        case "routeChanged":
            if let urlStr = dict["url"] as? String, let url = URL(string: urlStr) {
                saveLastURL(url)
            }
            pushUpdateBannerIfReady()
        case "applyUpdateNow":
            guard !isRestartingForUpdate else { return }
            isRestartingForUpdate = true
            updateWindowTitle()
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if self.updater.launchStagedUpdater(relaunch: true) {
                    self.updater.disarmDeferredApply()
                    self.splashTimeoutTimer?.invalidate()
                    self.splashTimeoutTimer = nil
                    self.errorRetryTimer?.invalidate()
                    self.errorRetryTimer = nil
                    self.updateInitialTimer?.invalidate()
                    self.updateInitialTimer = nil
                    self.updatePeriodicTimer?.invalidate()
                    self.updatePeriodicTimer = nil
                    self.activePopup?.close()
                    self.activePopup = nil
                    self.webView?.closeAllMediaPresentations(completionHandler: nil)
                    self.webView?.stopLoading()
                    self.window?.orderOut(nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                        _exit(0)
                    }
                    NSApp.terminate(nil)
                } else {
                    self.isRestartingForUpdate = false
                    self.updateWindowTitle()
                    if let releaseURL = self.updater.stagedUpdate?.releaseURL,
                       GitHubUpdater.isAllowedReleasePageURL(releaseURL) {
                        NSWorkspace.shared.open(releaseURL)
                    }
                }
            }
        case "dismissUpdateBanner":
            let canApply = pendingUpdateCanApplyInPlace || (updater.stagedUpdate?.canApplyInPlace ?? false)
            if let version = pendingUpdateBannerVersion ?? updater.stagedUpdate?.version {
                dismissedBannerVersion = version
                if !canApply {
                    UserDefaults.standard.set(version, forKey: Self.dismissedDownloadVersionKey)
                }
            }
            pendingUpdateBannerJSON = nil
            pendingUpdateBannerVersion = nil
            pendingUpdateCanApplyInPlace = false
            if isAutoUpdateEnabled() && canApply {
                updater.armDeferredApply()
            } else {
                updater.disarmDeferredApply()
            }
            updateWindowTitle()
        case "setAutoUpdateEnabled":
            if let enabled = dict["enabled"] as? Bool {
                UserDefaults.standard.set(enabled, forKey: Self.autoUpdateEnabledKey)
                if !enabled {
                    updater.disarmDeferredApply()
                    updateWindowTitle()
                } else if pendingUpdateBannerJSON != nil {
                    pushUpdateBannerIfReady()
                } else {
                    updateWindowTitle()
                    runUpdateCheck()
                }
            }
        case "checkForUpdatesNow":
            UserDefaults.standard.removeObject(forKey: Self.dismissedDownloadVersionKey)
            dismissedBannerVersion = nil
            updater.checkForUpdateDetailed(manual: true) { [weak self] result in
                guard let self = self else { return }
                if result.status == .available,
                   let staged = result.staged,
                   let bannerJson = staged.toBannerJSON() {
                    self.pendingUpdateBannerVersion = staged.version
                    self.pendingUpdateCanApplyInPlace = staged.canApplyInPlace
                    self.pendingUpdateBannerJSON = bannerJson
                    self.dismissedBannerVersion = nil
                    if !self.isAutoUpdateEnabled() {
                        self.updater.disarmDeferredApply()
                    }
                    self.updateWindowTitle()
                    self.pushUpdateBannerIfReady()
                }
                guard let resultJson = result.toResultJSON(),
                      AdBlockerRules.isCineJoyHttpsURL(self.webView?.url) else {
                    return
                }
                self.webView.evaluateJavaScript(
                    "if (window.__cinejoyUpdateCheckResult) { window.__cinejoyUpdateCheckResult(\(resultJson)); }",
                    completionHandler: nil
                )
            }
        case "toggleFullscreen":
            toggleFullscreen()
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
        activePopup?.close()
        activePopup = nil
        let popupConfig = configuration
        popupConfig.userContentController = WKUserContentController()
        let popup = MacPopupWindowController(configuration: popupConfig)
        popup.onClose = { [weak self, weak popup] in
            if let self = self, self.activePopup === popup {
                self.activePopup = nil
            }
        }
        activePopup = popup
        popup.showWindow(nil)
        return popup.popupWebView
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        hideErrorOverlay()
        failedAttempts = 0
        saveLastURL(webView.url)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        dismissSplash()
        hideErrorOverlay()
        failedAttempts = 0
        crashRecoveryCount = 0
        saveLastURL(webView.url)
        syncNativeAutoUpdateStateToWeb()
        pushUpdateBannerIfReady()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let now = Date().timeIntervalSinceReferenceDate
        if now - crashWindowStart > Self.crashWindowSeconds {
            crashWindowStart = now
            crashRecoveryCount = 0
        }
        crashRecoveryCount += 1
        if crashRecoveryCount > Self.maxCrashRecoveries {
            UserDefaults.standard.removeObject(forKey: Self.lastUrlKey)
            lastFailedURL = Self.homeURL
            dismissSplash()
            showErrorOverlay(
                message: "The page renderer stopped repeatedly. Press Retry Now to reload.",
                allowAutoRetry: false
            )
            return
        }
        webView.load(URLRequest(url: loadSavedURL()))
    }

    private func handleLoadFailure(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        if nsError.domain == "WebKitErrorDomain" && (nsError.code == 101 || nsError.code == 102 || nsError.code == 104) {
            return
        }
        dismissSplash()
        let target = (nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView.url ?? Self.homeURL
        lastFailedURL = AdBlockerRules.isCineJoyHttpsURL(target) ? target : Self.homeURL
        showErrorOverlay(message: error.localizedDescription)
    }

    private func showErrorOverlay(message: String, allowAutoRetry: Bool = true) {
        guard let rootView = window?.contentView else { return }
        if errorOverlay == nil {
            let overlay = NSView(frame: rootView.bounds)
            overlay.autoresizingMask = [.width, .height]
            overlay.wantsLayer = true
            overlay.layer?.backgroundColor = NSColor(red: 5.0 / 255.0, green: 5.0 / 255.0, blue: 5.0 / 255.0, alpha: 1.0).cgColor

            let stack = NSStackView()
            stack.orientation = .vertical
            stack.alignment = .centerX
            stack.spacing = 12
            stack.translatesAutoresizingMaskIntoConstraints = false

            let title = NSTextField(labelWithString: "CineJoy Connection Issue")
            title.textColor = NSColor(red: 149.0 / 255.0, green: 1.0, blue: 80.0 / 255.0, alpha: 1.0)
            title.font = NSFont.boldSystemFont(ofSize: 22)

            let msg = NSTextField(labelWithString: message)
            msg.textColor = NSColor(white: 0.78, alpha: 1.0)
            msg.font = NSFont.systemFont(ofSize: 14)
            msg.alignment = .center
            errorMessageLabel = msg

            let status = NSTextField(labelWithString: "Retrying automatically...")
            status.textColor = NSColor(white: 0.56, alpha: 1.0)
            status.font = NSFont.systemFont(ofSize: 13)
            errorStatusLabel = status

            let retryBtn = NSButton(title: "Retry Now", target: self, action: #selector(handleManualRetry))
            retryBtn.bezelStyle = .rounded
            retryBtn.font = NSFont.boldSystemFont(ofSize: 14)

            stack.addArrangedSubview(title)
            stack.addArrangedSubview(msg)
            stack.addArrangedSubview(status)
            stack.addArrangedSubview(retryBtn)

            overlay.addSubview(stack)
            rootView.addSubview(overlay)
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: overlay.centerYAnchor)
            ])
            errorOverlay = overlay
        } else {
            errorMessageLabel?.stringValue = message
        }

        errorRetryTimer?.invalidate()
        errorRetryTimer = nil
        if allowAutoRetry {
            let delay = min(3.0 * pow(2.0, Double(min(failedAttempts, 2))), 12.0)
            failedAttempts += 1
            errorStatusLabel?.stringValue = "Retrying in \(Int(delay))s..."
            errorRetryTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                guard let self = self else { return }
                self.webView.load(URLRequest(url: self.lastFailedURL))
            }
        } else {
            errorStatusLabel?.stringValue = "Press Retry Now to reload"
        }
    }

    private func hideErrorOverlay() {
        errorRetryTimer?.invalidate()
        errorRetryTimer = nil
        errorOverlay?.removeFromSuperview()
        errorOverlay = nil
        errorMessageLabel = nil
        errorStatusLabel = nil
    }

    @objc private func handleManualRetry() {
        errorRetryTimer?.invalidate()
        errorRetryTimer = nil
        errorStatusLabel?.stringValue = "Retrying..."
        crashRecoveryCount = 0
        crashWindowStart = 0
        webView.load(URLRequest(url: lastFailedURL))
    }
}
