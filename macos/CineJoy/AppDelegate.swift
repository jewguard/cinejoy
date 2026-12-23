import AppKit
import Darwin

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {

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

    private func menuItem(_ title: String, _ action: Selector, _ key: String, _ mask: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = mask
        item.target = self
        return item
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()
        let appName = "CineJoy"

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About \(appName)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(menuItem("Settings...", #selector(handleOpenSettings), ","))
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Hide \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(
            withTitle: "Quit \(appName)",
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
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(menuItem("Search", #selector(handleOpenSearch), "f"))
        editMenuItem.submenu = editMenu

        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(menuItem("Back", #selector(handleBack), "["))
        viewMenu.addItem(menuItem("Forward", #selector(handleForward), "]"))
        viewMenu.addItem(menuItem("Home", #selector(handleHome), "h", [.command, .shift]))
        viewMenu.addItem(NSMenuItem.separator())
        viewMenu.addItem(menuItem("Reload", #selector(handleReload), "r"))
        viewMenu.addItem(menuItem("Toggle Full Screen", #selector(handleToggleFullScreen), "f", [.command, .control]))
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

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let main = mainWindowController
        switch menuItem.action {
        case #selector(handleOpenSettings), #selector(handleOpenSearch), #selector(handleHome), #selector(handleReload), #selector(handleToggleFullScreen):
            return main != nil
        case #selector(handleBack):
            return main?.canGoBack ?? false
        case #selector(handleForward):
            return main?.canGoForward ?? false
        default:
            return true
        }
    }

    @objc private func handleOpenSettings() {
        mainWindowController?.openSettings()
    }

    @objc private func handleOpenSearch() {
        mainWindowController?.openSearch()
    }

    @objc private func handleBack() {
        mainWindowController?.goBack()
    }

    @objc private func handleForward() {
        mainWindowController?.goForward()
    }

    @objc private func handleHome() {
        mainWindowController?.goHome()
    }

    @objc private func handleReload() {
        mainWindowController?.reloadWebView()
    }

    @objc private func handleToggleFullScreen() {
        mainWindowController?.toggleFullscreen()
    }
}
