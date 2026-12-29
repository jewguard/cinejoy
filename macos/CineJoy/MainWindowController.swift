import AppKit
import Darwin
import Network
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

private enum MacWebDialogHelper {
    static func displayHost(for frame: WKFrameInfo?, webView: WKWebView) -> String {
        if let frame = frame {
            let originHost = frame.securityOrigin.host
            if !originHost.isEmpty {
                return originHost
            }
        }
        return webView.url?.host ?? "Page"
    }

    static func runAlert(window: NSWindow?, title: String, message: String, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = String(message.prefix(600))
        alert.addButton(withTitle: "OK")
        if let win = window {
            alert.beginSheetModal(for: win) { _ in
                completionHandler()
            }
        } else {
            alert.runModal()
            completionHandler()
        }
    }

    static func runConfirm(window: NSWindow?, title: String, message: String, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = String(message.prefix(600))
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        if let win = window {
            alert.beginSheetModal(for: win) { response in
                completionHandler(response == .alertFirstButtonReturn)
            }
        } else {
            completionHandler(alert.runModal() == .alertFirstButtonReturn)
        }
    }

    static func runPrompt(
        window: NSWindow?,
        title: String,
        prompt: String,
        defaultText: String?,
        completionHandler: @escaping (String?) -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = String(prompt.prefix(600))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        if let win = window {
            alert.beginSheetModal(for: win) { response in
                completionHandler(response == .alertFirstButtonReturn ? field.stringValue : nil)
            }
        } else {
            completionHandler(alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil)
        }
    }

    static func runOpenPanel(
        window: NSWindow?,
        parameters: WKOpenPanelParameters,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        if let win = window {
            panel.beginSheetModal(for: win) { response in
                completionHandler(response == .OK ? panel.urls : nil)
            }
        } else {
            completionHandler(panel.runModal() == .OK ? panel.urls : nil)
        }
    }
}

private extension NSWindow {
    func endOpenSheets() {
        for sheet in sheets.reversed() {
            endSheet(sheet)
        }
    }
}

final class MacPopupWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    let popupWebView: WKWebView
    var onClose: (() -> Void)?

    init(configuration: WKWebViewConfiguration, initialHost: String) {
        let darkBg = NSColor(red: 5.0 / 255.0, green: 5.0 / 255.0, blue: 5.0 / 255.0, alpha: 1.0)
        let popup = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 640), configuration: configuration)
        popup.allowsLinkPreview = false
        popup.isInspectable = false
        popup.underPageBackgroundColor = darkBg
        self.popupWebView = popup
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.appearance = NSAppearance(named: .darkAqua)
        win.title = initialHost.isEmpty ? "CineJoy" : initialHost
        win.backgroundColor = darkBg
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

    private func updateHostTitle(_ url: URL?) {
        if let host = url?.host, !host.isEmpty {
            window?.title = host
        }
    }

    func windowWillClose(_ notification: Notification) {
        window?.endOpenSheets()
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
            if isMain {
                updateHostTitle(navigationAction.request.url)
            }
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        updateHostTitle(webView.url)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        updateHostTitle(webView.url)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        updateHostTitle(webView.url)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        MacWebDialogHelper.runAlert(
            window: window,
            title: MacWebDialogHelper.displayHost(for: frame, webView: webView),
            message: message,
            completionHandler: completionHandler
        )
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        MacWebDialogHelper.runConfirm(
            window: window,
            title: MacWebDialogHelper.displayHost(for: frame, webView: webView),
            message: message,
            completionHandler: completionHandler
        )
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        MacWebDialogHelper.runPrompt(
            window: window,
            title: MacWebDialogHelper.displayHost(for: frame, webView: webView),
            prompt: prompt,
            defaultText: defaultText,
            completionHandler: completionHandler
        )
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        MacWebDialogHelper.runOpenPanel(window: window, parameters: parameters, completionHandler: completionHandler)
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
    private static let blankWatchdogDelaySeconds: TimeInterval = 12.0
    private static let maxPopups = 3
    private static let blankPageJS = "(function(){try{if(!document.body)return \"ready\";function isCj(el){return !!(el&&typeof el.id===\"string\"&&el.id.indexOf(\"cinejoy-\")===0);}function hasTxt(n){if(!n)return false;if(n.nodeType===3)return !!(n.nodeValue&&n.nodeValue.replace(/^\\s+|\\s+$/g,\"\"));if(n.nodeType!==1)return false;var tg=n.tagName?String(n.tagName).toUpperCase():\"\";if(tg===\"SCRIPT\"||tg===\"STYLE\"||tg===\"NOSCRIPT\"||tg===\"TEMPLATE\"||isCj(n))return false;var hc=false;try{hc=!!(n.querySelector&&n.querySelector('[id^=\"cinejoy-\"]'));}catch(e){hc=true;}if(!hc){var ot=typeof n.innerText===\"string\"?n.innerText.replace(/^\\s+|\\s+$/g,\"\"):\"\";return !!ot;}var ks=n.childNodes;for(var i=0;i<ks.length;i++){if(hasTxt(ks[i]))return true;}return false;}if(hasTxt(document.body))return \"ready\";var ms=document.querySelectorAll(\"video, iframe, canvas, img, svg\");for(var j=0;j<ms.length;j++){var c=ms[j],ic=false;while(c&&c!==document.documentElement){if(isCj(c)){ic=true;break;}c=c.parentElement;}if(!ic)return \"ready\";}return \"blank\";}catch(e){return \"ready\";}})()"

    static let openSettingsJS = "(function(){try{if(location.pathname===\"/settings\"||location.pathname===\"/settings/\"){window.scrollTo(0,0);return \"here\";}var a=document.querySelector('a[href=\"/settings\"],a[href=\"/settings/\"]');if(a){a.click();return \"clicked\";}location.assign(\"/settings\");return \"assigned\";}catch(e){return \"error\";}})()"
    static let openSearchJS = "(function(){try{var sel='input[type=\"search\"],input[name=\"q\"],input[placeholder*=\"earch\"]';function grab(){var i=document.querySelector(sel);if(!i&&location.pathname.indexOf(\"/search\")===0){i=document.querySelector('input[type=\"text\"],input:not([type])');}if(i&&!i.disabled){i.focus();if(typeof i.select===\"function\"){i.select();}return true;}return false;}if(grab()){return \"focused\";}var a=document.querySelector('a[href=\"/search\"],a[href^=\"/search?\"],a[href^=\"/search/\"]')||document.querySelector('button[aria-label=\"Search\"]');if(!a){location.assign(\"/search\");return \"assigned\";}a.click();var n=0;var t=setInterval(function(){n++;if(grab()||n>=30){clearInterval(t);}},100);return \"clicked\";}catch(e){return \"error\";}})()"

    private let updater: GitHubUpdater
    private var webView: WKWebView!
    private var compiledContentRuleList: WKContentRuleList?
    private var splashOverlay: NSView?
    private var splashTimeoutTimer: Timer?
    private var splashDismissed = false
    private var splashNoticeLabel: NSTextField?
    private var splashTimedOut = false
    private var hasCommittedPage = false
    private var errorFromNetwork = false
    private var pathMonitor: NWPathMonitor?
    private var pathWasLost = false
    private var errorOverlay: NSView?
    private var errorMessageLabel: NSTextField?
    private var errorStatusLabel: NSTextField?
    private var errorHomeButton: NSButton?
    private lazy var pageDownloads = PageDownloads { [weak self] file in
        self?.offerToSave(file)
    }
    private var errorRetryTimer: Timer?
    private var blankWatchdogTimer: Timer?
    private var blankWatchdogGeneration = 0
    private var blankReloadAttemptedURL: URL?
    private var updateInitialTimer: Timer?
    private var updatePeriodicTimer: Timer?
    private var failedAttempts = 0
    private var crashRecoveryCount = 0
    private var crashWindowStart: TimeInterval = 0
    private var lastFailedURL: URL = MainWindowController.homeURL
    private var pendingUpdateBannerJSON: String?
    private var pendingUpdateBannerVersion: String?
    private var updateReachedPage = false
    private var pendingUpdateCanApplyInPlace = false
    private var hasStartedInitialLoad = false
    private var dismissedBannerVersion: String?
    private var activePopups: [MacPopupWindowController] = []
    private var isRestartingForUpdate = false
    private var currentBridgeToken: String?
    private var lastNativeUserInputTime: TimeInterval = 0
    private var inputEventMonitor: Any?
    private var isConfirmationSheetOpen = false
    private var isFullscreenTransitioning = false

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
        inputEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .keyDown]) { [weak self] event in
            if let self = self, event.window === self.window {
                self.lastNativeUserInputTime = ProcessInfo.processInfo.systemUptime
            }
            return event
        }
        scheduleUpdateChecks()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let monitor = inputEventMonitor {
            NSEvent.removeMonitor(monitor)
            inputEventMonitor = nil
        }
        pathMonitor?.cancel()
        splashTimeoutTimer?.invalidate()
        errorRetryTimer?.invalidate()
        blankWatchdogTimer?.invalidate()
        updateInitialTimer?.invalidate()
        updatePeriodicTimer?.invalidate()
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "cinejoyNative", contentWorld: .defaultClient)
    }

    func showWindow() {
        window?.makeKeyAndOrderFront(nil)
    }

    func reloadWebView() {
        hasStartedInitialLoad = true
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
        let script = "(function(){var el=document.fullscreenElement||document.webkitFullscreenElement;if(el){if(typeof document.exitFullscreen==='function'){document.exitFullscreen();}else if(typeof document.webkitExitFullscreen==='function'){document.webkitExitFullscreen();}return true;}var v=document.querySelector('video');if(v&&v.webkitDisplayingFullscreen&&typeof v.webkitExitFullscreen==='function'){v.webkitExitFullscreen();return true;}return false;})()"
        webView.evaluateJavaScript(script) { [weak self] raw, _ in
            if (raw as? Bool) == true {
                return
            }
            self?.toggleWindowFullscreen()
        }
    }

    private func toggleWindowFullscreen() {
        guard let win = window, !isFullscreenTransitioning else { return }
        win.toggleFullScreen(nil)
    }

    private func exitWindowFullscreenIfNeeded() {
        guard let win = window, win.styleMask.contains(.fullScreen), !isFullscreenTransitioning else { return }
        win.toggleFullScreen(nil)
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        isFullscreenTransitioning = true
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        isFullscreenTransitioning = false
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        isFullscreenTransitioning = false
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        isFullscreenTransitioning = true
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        isFullscreenTransitioning = false
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        isFullscreenTransitioning = false
    }

    override func cancelOperation(_ sender: Any?) {
        if errorOverlay != nil || !AdBlockerRules.isCineJoyHttpsURL(webView?.url) {
            exitWindowFullscreenIfNeeded()
        }
    }

    var canGoBack: Bool {
        return errorOverlay == nil && (webView?.canGoBack ?? false)
    }

    var canGoForward: Bool {
        return errorOverlay == nil && (webView?.canGoForward ?? false)
    }

    func goBack() {
        guard errorOverlay == nil, webView.canGoBack else { return }
        webView.goBack()
    }

    func goForward() {
        guard errorOverlay == nil, webView.canGoForward else { return }
        webView.goForward()
    }

    func goHome() {
        hasStartedInitialLoad = true
        if errorOverlay != nil {
            hideErrorOverlay()
        }
        webView.load(URLRequest(url: Self.homeURL))
    }

    func openSettings() {
        openAppRoute("/settings", script: Self.openSettingsJS)
    }

    func openSearch() {
        openAppRoute("/search", script: Self.openSearchJS)
    }

    private func openAppRoute(_ path: String, script: String) {
        guard errorOverlay == nil, AdBlockerRules.isCineJoyHttpsURL(webView?.url) else {
            if errorOverlay != nil {
                hideErrorOverlay()
            }
            hasStartedInitialLoad = true
            if let url = URL(string: path, relativeTo: Self.homeURL)?.absoluteURL {
                webView.load(URLRequest(url: url))
            }
            return
        }
        webView.evaluateJavaScript(script, in: nil, in: .defaultClient, completionHandler: nil)
    }

    func windowWillClose(_ notification: Notification) {
        window?.endOpenSheets()
        if let monitor = inputEventMonitor {
            NSEvent.removeMonitor(monitor)
            inputEventMonitor = nil
        }
        pathMonitor?.cancel()
        splashTimeoutTimer?.invalidate()
        splashTimeoutTimer = nil
        errorRetryTimer?.invalidate()
        errorRetryTimer = nil
        cancelBlankWatchdog()
        updateInitialTimer?.invalidate()
        updateInitialTimer = nil
        updatePeriodicTimer?.invalidate()
        updatePeriodicTimer = nil
        let popups = activePopups
        activePopups.removeAll()
        for p in popups {
            p.close()
        }
        if !isRestartingForUpdate {
            webView?.closeAllMediaPresentations(completionHandler: nil)
            webView?.stopLoading()
        }
    }

    private func suspendIdleMedia(while isHidden: @escaping (NSWindow) -> Bool) {
        webView.evaluateJavaScript(StartupPolicy.smallWindowOpenJS) { [weak self] raw, _ in
            self?.webView.requestMediaPlaybackState { [weak self] state in
                guard let self = self, let win = self.window, isHidden(win) else { return }
                let fullScreen = self.webView.fullscreenState != .notInFullscreen
                if StartupPolicy.maySuspendMedia(isIdle: state == .none || state == .paused, smallWindowOpen: raw as? Bool, fullScreen: fullScreen) {
                    self.webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
                }
            }
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        suspendIdleMedia { $0.isMiniaturized }
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        if window?.occlusionState.contains(.visible) == true {
            webView.setAllMediaPlaybackSuspended(false, completionHandler: nil)
        }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let win = window else { return }
        if !win.occlusionState.contains(.visible) {
            suspendIdleMedia { !$0.occlusionState.contains(.visible) }
        } else if !win.isMiniaturized {
            webView.setAllMediaPlaybackSuspended(false, completionHandler: nil)
        }
    }

    private func dynamicMacSafariApplicationName() -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let safariMajor = os.majorVersion >= 26 ? os.majorVersion : max(17, os.majorVersion + 3)
        return "Version/\(safariMajor).\(os.minorVersion) Safari/605.1.15"
    }

    private func setupWebView(in win: NSWindow) {
        let darkBg = NSColor(red: 5.0 / 255.0, green: 5.0 / 255.0, blue: 5.0 / 255.0, alpha: 1.0)
        let rootView = NSView(frame: win.contentLayoutRect)
        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = darkBg.cgColor
        win.contentView = rootView

        let contentController = WKUserContentController()
        contentController.add(WeakMacScriptHandler(delegate: self), contentWorld: .defaultClient, name: "cinejoyNative")
        contentController.addUserScript(
            WKUserScript(
                source: DesktopWebScripts.documentStartSource,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true,
                in: .page
            )
        )
        contentController.addUserScript(
            WKUserScript(
                source: DesktopWebScripts.documentEndSource,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: .defaultClient
            )
        )

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true
        StartupPolicy.allowSmallWindow(in: config.preferences)
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.applicationNameForUserAgent = dynamicMacSafariApplicationName()

        let wk = WKWebView(frame: rootView.bounds, configuration: config)
        wk.autoresizingMask = [.width, .height]
        wk.navigationDelegate = self
        wk.uiDelegate = self
        wk.allowsBackForwardNavigationGestures = true
        wk.allowsLinkPreview = false
        wk.allowsMagnification = false
        wk.isInspectable = false
        wk.underPageBackgroundColor = darkBg
        rootView.addSubview(wk)
        webView = wk

        attachBrandedSplashOverlay(in: rootView)

        let initialURL = loadSavedURL()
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

        let notice = NSTextField(labelWithString: StartupPolicy.slowMessage)
        notice.translatesAutoresizingMaskIntoConstraints = false
        notice.textColor = NSColor(white: 0.72, alpha: 1.0)
        notice.font = NSFont.systemFont(ofSize: 14)
        notice.alignment = .center
        notice.isHidden = true
        overlay.addSubview(notice)
        splashNoticeLabel = notice
        rootView.addSubview(overlay)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
            notice.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: 22),
            notice.centerXAnchor.constraint(equalTo: overlay.centerXAnchor)
        ])

        splashOverlay = overlay
        splashTimeoutTimer?.invalidate()
        let timer = Timer(timeInterval: StartupPolicy.splashSeconds, repeats: false) { [weak self] _ in
            self?.handleSplashTimeout()
        }
        RunLoop.main.add(timer, forMode: .common)
        splashTimeoutTimer = timer
    }

    private func handleSplashTimeout() {
        splashTimedOut = true
        guard StartupPolicy.keepSplash(pageCommitted: hasCommittedPage, errorVisible: errorOverlay != nil) else {
            dismissSplash()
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
        guard !splashDismissed, !isRestartingForUpdate else { return }
        dismissSplash()
        guard StartupPolicy.keepSplash(pageCommitted: hasCommittedPage, errorVisible: errorOverlay != nil) else { return }
        showErrorOverlay(message: StartupPolicy.slowMessage, allowAutoRetry: false, fromNetwork: true)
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
            guard let self = self,
                  StartupPolicy.retryOnNetworkReturn(
                      wasLost: true,
                      errorVisible: self.errorOverlay != nil,
                      errorFromNetwork: self.errorFromNetwork
                  ) else { return }
            self.errorRetryTimer?.invalidate()
            self.errorRetryTimer = nil
            self.failedAttempts = 0
            self.errorStatusLabel?.stringValue = "Back online. Reloading..."
            self.webView.load(URLRequest(url: self.lastFailedURL))
        }
    }

    private func dismissSplash() {
        splashTimeoutTimer?.invalidate()
        splashTimeoutTimer = nil
        guard !splashDismissed else { return }
        splashDismissed = true
        guard let overlay = splashOverlay else { return }
        splashOverlay = nil
        splashNoticeLabel = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.10
            overlay.animator().alphaValue = 0.0
        }, completionHandler: {
            overlay.removeFromSuperview()
        })
    }

    private func scheduleUpdateChecks() {
        updateInitialTimer?.invalidate()
        updatePeriodicTimer?.invalidate()

        let initial = Timer(
            timeInterval: GitHubUpdater.initialCheckDelaySeconds,
            repeats: false
        ) { [weak self] _ in
            self?.runUpdateCheck()
        }
        RunLoop.main.add(initial, forMode: .common)
        updateInitialTimer = initial

        let periodic = Timer(
            timeInterval: GitHubUpdater.periodicCheckIntervalSeconds,
            repeats: true
        ) { [weak self] _ in
            self?.runUpdateCheck()
        }
        periodic.tolerance = 60.0
        RunLoop.main.add(periodic, forMode: .common)
        updatePeriodicTimer = periodic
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

    private func presentBridgeSheetConfirmation(
        title: String,
        message: String,
        confirmTitle: String,
        onConfirm: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        guard let win = window,
              !isConfirmationSheetOpen,
              win.attachedSheet == nil else {
            onCancel()
            return
        }
        isConfirmationSheetOpen = true
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        let cancelBtn = alert.addButton(withTitle: "Cancel")
        let confirmBtn = alert.addButton(withTitle: confirmTitle)
        cancelBtn.keyEquivalent = "\u{1b}"
        confirmBtn.keyEquivalent = ""
        alert.beginSheetModal(for: win) { [weak self] response in
            self?.isConfirmationSheetOpen = false
            if response == .alertSecondButtonReturn {
                onConfirm()
            } else {
                onCancel()
            }
        }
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
        if let stateJson = updater.buildSyncStateJSON(autoUpdateEnabled: autoEnabled) {
            evaluateInBridgeWorld(
                "if (window.__cinejoySyncUpdateState) { window.__cinejoySyncUpdateState(\(stateJson)); }"
            )
        }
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
        updater.checkForUpdateDetailed(manual: false) { [weak self] result in
            guard let self = self, !self.isRestartingForUpdate else { return }
            self.syncNativeAutoUpdateStateToWeb()
            if result.status == .available,
               let staged = result.staged,
               let json = staged.toBannerJSON() {
                self.pendingUpdateBannerVersion = staged.version
                self.pendingUpdateCanApplyInPlace = staged.canApplyInPlace
                self.pendingUpdateBannerJSON = json
                self.pushUpdateBannerIfReady()
            } else if self.removeWithdrawnUpdateBanner(result) {
                self.deliverUpdateCheckResult(result)
            }
        }
    }

    private func removeWithdrawnUpdateBanner(_ result: MacUpdateCheckResult) -> Bool {
        guard updater.nothingIsReady(result) else { return false }
        pendingUpdateBannerJSON = nil
        pendingUpdateBannerVersion = nil
        pendingUpdateCanApplyInPlace = false
        updateWindowTitle()
        guard updateReachedPage else { return false }
        updateReachedPage = false
        evaluateInBridgeWorld(
            "if (window.__cinejoyShowUpdateBanner) { window.__cinejoyShowUpdateBanner(null); }"
        )
        return true
    }

    private func deliverUpdateCheckResult(_ result: MacUpdateCheckResult) {
        guard let resultJson = result.toResultJSON(),
              AdBlockerRules.isCineJoyHttpsURL(webView?.url) else {
            return
        }
        evaluateInBridgeWorld(
            "if (window.__cinejoyUpdateCheckResult) { window.__cinejoyUpdateCheckResult(\(resultJson)); }"
        )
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
        updateReachedPage = true
        evaluateInBridgeWorld(
            "if (window.__cinejoyShowUpdateBanner) { window.__cinejoyShowUpdateBanner(\(json)); }"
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
            dismissSplash()
            syncNativeAutoUpdateStateToWeb()
            pushUpdateBannerIfReady()
        case "routeChanged":
            cancelBlankWatchdog()
            if let urlStr = dict["url"] as? String, let url = URL(string: urlStr) {
                saveLastURL(url)
            }
            pushUpdateBannerIfReady()
        case "applyUpdateNow":
            guard !isRestartingForUpdate,
                  BridgeTokenValidator.isRecentUserGesture(lastInputTime: lastNativeUserInputTime) else {
                resetWebApplyState()
                return
            }
            if let staged = updater.stagedUpdate, GitHubUpdater.shouldOpenReleasePageInsteadOfRestart(staged) {
                resetWebApplyState()
                if GitHubUpdater.isAllowedReleasePageURL(staged.releaseURL) {
                    NSWorkspace.shared.open(staged.releaseURL)
                }
                return
            }
            let versionLabel = updater.stagedUpdate?.version
            let confirmMsg = versionLabel.map { "Restart CineJoy to install update v\($0)?" }
                ?? "Restart CineJoy to install the available update?"
            presentBridgeSheetConfirmation(
                title: "Install Update",
                message: confirmMsg,
                confirmTitle: "Restart & Install",
                onConfirm: { [weak self] in
                    guard let self = self, !self.isRestartingForUpdate else { return }
                    self.isRestartingForUpdate = true
                    self.updateWindowTitle()
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self else { return }
                        if self.updater.launchStagedUpdater(relaunch: true) {
                            self.updater.disarmDeferredApply()
                            self.splashTimeoutTimer?.invalidate()
                            self.splashTimeoutTimer = nil
                            self.errorRetryTimer?.invalidate()
                            self.errorRetryTimer = nil
                            self.cancelBlankWatchdog()
                            self.updateInitialTimer?.invalidate()
                            self.updateInitialTimer = nil
                            self.updatePeriodicTimer?.invalidate()
                            self.updatePeriodicTimer = nil
                            let popups = self.activePopups
                            self.activePopups.removeAll()
                            for p in popups {
                                p.close()
                            }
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
                },
                onCancel: { [weak self] in
                    self?.resetWebApplyState()
                }
            )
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
            guard let enabled = dict["enabled"] as? Bool else {
                return
            }
            guard BridgeTokenValidator.isRecentUserGesture(lastInputTime: lastNativeUserInputTime) else {
                syncNativeAutoUpdateStateToWeb()
                return
            }
            let title = enabled ? "Enable Auto-Update?" : "Disable Auto-Update?"
            let msg = enabled
                ? "Allow CineJoy to check for and download app updates automatically?"
                : "Turn off automatic app update checks and downloads?"
            presentBridgeSheetConfirmation(
                title: title,
                message: msg,
                confirmTitle: enabled ? "Enable" : "Disable",
                onConfirm: { [weak self] in
                    guard let self = self else { return }
                    UserDefaults.standard.set(enabled, forKey: Self.autoUpdateEnabledKey)
                    if !enabled {
                        self.updater.disarmDeferredApply()
                        self.updateWindowTitle()
                    } else {
                        if self.updater.stagedUpdate?.canApplyInPlace == true && self.dismissedBannerVersion != nil {
                            self.updater.armDeferredApply()
                        }
                        if self.pendingUpdateBannerJSON != nil {
                            self.pushUpdateBannerIfReady()
                        } else {
                            self.updateWindowTitle()
                            self.runUpdateCheck()
                        }
                    }
                },
                onCancel: { [weak self] in
                    self?.syncNativeAutoUpdateStateToWeb()
                }
            )
        case "checkForUpdatesNow":
            UserDefaults.standard.removeObject(forKey: Self.dismissedDownloadVersionKey)
            dismissedBannerVersion = nil
            updater.checkForUpdateDetailed(manual: true) { [weak self] result in
                guard let self = self else { return }
                self.syncNativeAutoUpdateStateToWeb()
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
                } else {
                    _ = self.removeWithdrawnUpdateBanner(result)
                }
                self.deliverUpdateCheckResult(result)
            }
        case "openBetaSite":
            guard BridgeTokenValidator.isRecentUserGesture(lastInputTime: lastNativeUserInputTime) else {
                return
            }
            NSWorkspace.shared.open(GitHubUpdater.betaSiteURL)
        case "toggleFullscreen":
            toggleFullscreen()
        case "exitNativeFullscreen":
            exitWindowFullscreenIfNeeded()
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
            NSWorkspace.shared.open(link)
            return
        }
        if navigationAction.navigationType == .linkActivated,
           navigationAction.targetFrame == nil,
           let page = AdBlockerRules.youTubeVideoPage(navigationAction.request.url) {
            decisionHandler(.cancel)
            NSWorkspace.shared.open(page)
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

    private func offerToSave(_ file: URL) {
        guard let window = window, !isRestartingForUpdate else {
            PageDownloads.discard(file)
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.lastPathComponent
        panel.beginSheetModal(for: window) { answer in
            defer { PageDownloads.discard(file) }
            guard answer == .OK, let target = panel.url else { return }
            do {
                try Data(contentsOf: file).write(to: target, options: .atomic)
            } catch {
                NSAlert(error: error).beginSheetModal(for: window)
            }
        }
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
        guard activePopups.count < Self.maxPopups else {
            return nil
        }
        let popupConfig = configuration
        let popupController = WKUserContentController()
        if let ruleList = compiledContentRuleList {
            popupController.add(ruleList)
        }
        popupConfig.userContentController = popupController
        let popup = MacPopupWindowController(configuration: popupConfig, initialHost: url.host ?? "CineJoy")
        popup.onClose = { [weak self, weak popup] in
            if let self = self, let target = popup {
                self.activePopups.removeAll { $0 === target }
            }
        }
        activePopups.append(popup)
        popup.showWindow(nil)
        return popup.popupWebView
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        MacWebDialogHelper.runAlert(
            window: window,
            title: MacWebDialogHelper.displayHost(for: frame, webView: webView),
            message: message,
            completionHandler: completionHandler
        )
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        MacWebDialogHelper.runConfirm(
            window: window,
            title: MacWebDialogHelper.displayHost(for: frame, webView: webView),
            message: message,
            completionHandler: completionHandler
        )
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        MacWebDialogHelper.runPrompt(
            window: window,
            title: MacWebDialogHelper.displayHost(for: frame, webView: webView),
            prompt: prompt,
            defaultText: defaultText,
            completionHandler: completionHandler
        )
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        MacWebDialogHelper.runOpenPanel(window: window, parameters: parameters, completionHandler: completionHandler)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        cancelBlankWatchdog()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        cancelBlankWatchdog()
        hasCommittedPage = true
        hideErrorOverlay()
        if splashTimedOut {
            dismissSplash()
        }
        failedAttempts = 0
        rotateBridgeToken(for: webView.url)
        pushBridgeTokenToWeb()
        saveLastURL(webView.url)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if !AdBlockerRules.isCineJoyHttpsURL(webView.url) {
            dismissSplash()
        } else if currentBridgeToken == nil {
            rotateBridgeToken(for: webView.url)
        }
        hideErrorOverlay()
        failedAttempts = 0
        saveLastURL(webView.url)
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
              !isRestartingForUpdate,
              AdBlockerRules.isCineJoyHttpsURL(url),
              !url.path.contains("/watch/"),
              errorOverlay == nil else {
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
              !isRestartingForUpdate,
              let currentURL = webView.url,
              currentURL == expectedURL,
              !currentURL.path.contains("/watch/"),
              errorOverlay == nil else {
            return
        }
        webView.evaluateJavaScript(Self.blankPageJS) { [weak self] raw, _ in
            guard let self = self,
                  generation == self.blankWatchdogGeneration,
                  !self.isRestartingForUpdate,
                  let status = raw as? String,
                  status == "blank",
                  let latestURL = self.webView.url,
                  latestURL == expectedURL,
                  !latestURL.path.contains("/watch/"),
                  self.errorOverlay == nil else {
                return
            }
            if self.blankReloadAttemptedURL == expectedURL {
                self.dismissSplash()
                self.lastFailedURL = expectedURL
                self.showErrorOverlay(
                    message: "This page did not finish loading.",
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

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        cancelBlankWatchdog()
        if isRestartingForUpdate {
            return
        }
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
                message: "The page stopped several times.",
                allowAutoRetry: false
            )
            return
        }
        webView.load(URLRequest(url: loadSavedURL()))
    }

    private func handleLoadFailure(_ error: Error) {
        cancelBlankWatchdog()
        if isRestartingForUpdate {
            return
        }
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
        showErrorOverlay(message: error.localizedDescription, fromNetwork: true)
    }

    private func showErrorOverlay(message: String, allowAutoRetry: Bool = true, fromNetwork: Bool = false) {
        errorFromNetwork = fromNetwork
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

            let homeBtn = NSButton(title: "Go Home", target: self, action: #selector(handleGoHome))
            homeBtn.bezelStyle = .rounded
            stack.addArrangedSubview(homeBtn)
            errorHomeButton = homeBtn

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
        errorHomeButton?.isHidden = !StartupPolicy.offersHome(failedURL: lastFailedURL)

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
        errorHomeButton = nil
    }

    @objc private func handleGoHome() {
        UserDefaults.standard.removeObject(forKey: Self.lastUrlKey)
        lastFailedURL = Self.homeURL
        errorHomeButton?.isHidden = true
        handleManualRetry()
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
