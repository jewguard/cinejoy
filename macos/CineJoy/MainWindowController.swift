import AppKit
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

private final class MacPopupWindowController: NSWindowController, WKNavigationDelegate, WKUIDelegate {
    let popupWebView: WKWebView

    init(configuration: WKWebViewConfiguration) {
        let popup = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 640), configuration: configuration)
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
        win.contentView = popup
        win.center()
        super.init(window: win)
        popup.navigationDelegate = self
        popup.uiDelegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if AdBlockerRules.isAllowedNavigationURL(navigationAction.request.url, isMainFrame: true) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webViewDidClose(_ webView: WKWebView) {
        close()
    }
}

final class MainWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {

    private static let homeURL = URL(string: "https://cinejoy.pk")!
    private static let lastUrlKey = "cinejoy_mac_last_url"

    private let updater: GitHubUpdater
    private var webView: WKWebView!
    private var errorOverlay: NSView?
    private var errorMessageLabel: NSTextField?
    private var errorStatusLabel: NSTextField?
    private var errorRetryTimer: Timer?
    private var updateInitialTimer: Timer?
    private var updatePeriodicTimer: Timer?
    private var failedAttempts = 0
    private var lastFailedURL: URL = MainWindowController.homeURL
    private var pendingUpdateBannerJSON: String?
    private var pendingUpdateBannerVersion: String?
    private var dismissedBannerVersion: String?
    private var activePopup: MacPopupWindowController?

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
        errorRetryTimer?.invalidate()
        updateInitialTimer?.invalidate()
        updatePeriodicTimer?.invalidate()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "cinejoyNative")
    }

    func showWindow() {
        window?.makeKeyAndOrderFront(nil)
    }

    func reloadWebView() {
        if let url = webView.url, AdBlockerRules.isCineJoyHttpsURL(url) {
            webView.reload()
        } else {
            webView.load(URLRequest(url: Self.homeURL))
        }
    }

    func toggleFullscreen() {
        window?.toggleFullScreen(nil)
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
        wk.setValue(false, forKey: "drawsBackground")
        rootView.addSubview(wk)
        webView = wk

        AdBlockerRules.compileContentRuleList { [weak self] ruleList in
            guard let self = self, let list = ruleList else { return }
            self.webView.configuration.userContentController.add(list)
        }

        let initialURL = loadSavedURL()
        webView.load(URLRequest(url: initialURL))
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

    private func runUpdateCheck() {
        updater.checkForUpdate { [weak self] staged in
            guard let self = self, let staged = staged, let json = staged.toBannerJSON() else { return }
            self.pendingUpdateBannerVersion = staged.version
            self.pendingUpdateBannerJSON = json
            self.pushUpdateBannerIfReady()
        }
    }

    private func pushUpdateBannerIfReady() {
        guard let json = pendingUpdateBannerJSON,
              let version = pendingUpdateBannerVersion,
              GitHubUpdater.shouldShowBanner(stagedVersion: version, dismissedVersion: dismissedBannerVersion),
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
            pushUpdateBannerIfReady()
        case "routeChanged":
            if let urlStr = dict["url"] as? String, let url = URL(string: urlStr) {
                saveLastURL(url)
            }
            pushUpdateBannerIfReady()
        case "applyUpdateNow":
            if updater.launchStagedUpdater(relaunch: true) {
                NSApp.terminate(nil)
            } else if let releaseURL = updater.stagedUpdate?.releaseURL {
                NSWorkspace.shared.open(releaseURL)
            }
        case "dismissUpdateBanner":
            if let version = pendingUpdateBannerVersion ?? updater.stagedUpdate?.version {
                dismissedBannerVersion = version
            }
            pendingUpdateBannerJSON = nil
            pendingUpdateBannerVersion = nil
            updater.armDeferredApply()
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
        let popupConfig = configuration
        popupConfig.userContentController = WKUserContentController()
        let popup = MacPopupWindowController(configuration: popupConfig)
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
        hideErrorOverlay()
        failedAttempts = 0
        saveLastURL(webView.url)
        pushUpdateBannerIfReady()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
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
        let target = (nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView.url ?? Self.homeURL
        lastFailedURL = AdBlockerRules.isCineJoyHttpsURL(target) ? target : Self.homeURL
        showErrorOverlay(message: error.localizedDescription)
    }

    private func showErrorOverlay(message: String) {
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
            title.textColor = NSColor(red: 1.0, green: 214.0 / 255.0, blue: 10.0 / 255.0, alpha: 1.0)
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

        let delay = min(3.0 * pow(2.0, Double(min(failedAttempts, 2))), 12.0)
        failedAttempts += 1
        errorStatusLabel?.stringValue = "Retrying in \(Int(delay))s..."
        errorRetryTimer?.invalidate()
        errorRetryTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.webView.load(URLRequest(url: self.lastFailedURL))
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
        webView.load(URLRequest(url: lastFailedURL))
    }
}
