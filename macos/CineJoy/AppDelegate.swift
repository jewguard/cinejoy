import AppKit
import Darwin

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var mainWindowController: MainWindowController?
    private let updater = GitHubUpdater()

    func applicationDidFinishLaunching(_ notification: Notification) {
        prewarmDNSAsync()
        buildMainMenu()
        let controller = MainWindowController(updater: updater)
        mainWindowController = controller
        controller.showWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func prewarmDNSAsync() {
        let hosts = [
            "cinejoy.pk",
            "api.themoviedb.org",
            "image.tmdb.org",
            "lists2.wing.st",
            "server2.wing.st",
            "fonts.gstatic.com",
            "api2.wing.st",
            "imdb2.wing.st",
            "subs2.wing.st",
            "recaps.wing.st",
            "trailers.wing.st",
            "api.introdb.app",
            "api.theintrodb.org",
            "erebus.cursed.st",
            "nebula.bright67.online"
        ]
        let queue = DispatchQueue(label: "pk.cinejoy.macos.dnswarm", qos: .utility, attributes: .concurrent)
        let limit = DispatchSemaphore(value: 4)
        for host in hosts {
            queue.async {
                limit.wait()
                defer { limit.signal() }
                var hints = addrinfo()
                hints.ai_family = AF_UNSPEC
                hints.ai_socktype = SOCK_STREAM
                var res: UnsafeMutablePointer<addrinfo>?
                if getaddrinfo(host, "443", &hints, &res) == 0, let info = res {
                    freeaddrinfo(info)
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if MainWindowController.isAutoUpdatePreferenceEnabled() && updater.isDeferredApplyArmed {
            _ = updater.launchStagedUpdater(relaunch: false)
        }
        updater.shutdown()
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Quit CineJoy",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        let reloadItem = NSMenuItem(
            title: "Reload",
            action: #selector(handleReload),
            keyEquivalent: "r"
        )
        reloadItem.target = self
        viewMenu.addItem(reloadItem)

        let fsItem = NSMenuItem(
            title: "Toggle Full Screen",
            action: #selector(handleToggleFullScreen),
            keyEquivalent: "f"
        )
        fsItem.keyEquivalentModifierMask = [.command, .control]
        fsItem.target = self
        viewMenu.addItem(fsItem)
        viewMenuItem.submenu = viewMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func handleReload() {
        mainWindowController?.reloadWebView()
    }

    @objc private func handleToggleFullScreen() {
        mainWindowController?.toggleFullscreen()
    }
}
