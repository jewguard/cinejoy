import AppKit
import WebKit

/// Native window that renders https://gurustreams.vercel.app/ full-bleed on black.
/// The site is not restyled; this class only adds ad blocking, popup blocking and navigation rules.
final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate {

    static let homeURL = URL(string: "https://gurustreams.vercel.app/")!

    private var window: NSWindow?
    private var webView: WKWebView?
    private var showingOffline = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()

        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsAirPlayForMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.websiteDataStore = .default()
        configuration.userContentController.addUserScript(
            WKUserScript(source: WebGuard.script, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.underPageBackgroundColor = .black
        webView.autoresizingMask = [.width, .height]
        self.webView = webView

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "GuruStream"
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        NSApp.activate(ignoringOtherApps: true)

        // Load the site only after the ad-block rules are compiled, so the first request is already filtered.
        AdBlocker.installContentRules(into: configuration.userContentController) { [weak self] in
            self?.webView?.load(URLRequest(url: AppDelegate.homeURL))
        }
        UpdateChecker.checkInBackground()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    // MARK: - Navigation policy

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        decisionHandler(AdBlocker.allowsNavigation(to: url, mainFrame: isMainFrame) ? .allow : .cancel)
    }

    // Popups are never opened. Returning nil cancels the request silently.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        showingOffline = false
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showOfflinePage(for: error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showOfflinePage(for: error)
    }

    private func showOfflinePage(for error: Error) {
        // Navigations cancelled by our own policy report NSURLErrorCancelled; they are not failures.
        if (error as NSError).code == NSURLErrorCancelled || showingOffline {
            return
        }
        showingOffline = true
        webView?.loadHTMLString(Self.offlineHTML, baseURL: nil)
    }

    private static let offlineHTML = """
    <!doctype html><html><head><meta charset="utf-8"><style>
    html,body{margin:0;height:100%;background:#000;color:#fff;font-family:-apple-system,sans-serif}
    body{display:flex;align-items:center;justify-content:center;text-align:center}
    p{margin:0 0 16px;font-size:16px}
    a{color:#95ff50;font-size:18px;text-decoration:none;border:1px solid #95ff50;border-radius:8px;padding:10px 18px}
    </style></head><body><div><p>Can't reach GuruStream right now.</p>
    <a href="https://gurustreams.vercel.app/">Try again</a></div></body></html>
    """

    // MARK: - Menu actions

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About GuruStream", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Hide GuruStream", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit GuruStream", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(menuItem("Back", #selector(goBack), "["))
        viewMenu.addItem(menuItem("Forward", #selector(goForward), "]"))
        viewMenu.addItem(menuItem("Home", #selector(goHome), "h", [.command, .shift]))
        viewMenu.addItem(NSMenuItem.separator())
        viewMenu.addItem(menuItem("Reload", #selector(reloadPage), "r"))
        viewMenu.addItem(menuItem("Toggle Full Screen", #selector(toggleFullScreen), "f", [.command, .control]))
        viewMenuItem.submenu = viewMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(NSMenuItem.separator())
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    private func menuItem(_ title: String, _ action: Selector, _ key: String, _ mask: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = mask
        item.target = self
        return item
    }

    @objc private func goBack() { webView?.goBack() }
    @objc private func goForward() { webView?.goForward() }
    @objc private func reloadPage() { webView?.reload() }
    @objc private func goHome() { webView?.load(URLRequest(url: AppDelegate.homeURL)) }
    @objc private func toggleFullScreen() { window?.toggleFullScreen(nil) }
}
