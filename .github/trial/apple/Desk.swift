import XCTest
import AppKit

final class Desk: XCTestCase {
    let app = XCUIApplication()

    func say(_ text: String) { print("RESULT " + text) }

    func pause(_ seconds: TimeInterval) { _ = XCTWaiter.wait(for: [XCTestExpectation(description: "pause")], timeout: seconds) }

    func shot(_ name: String) {
        let image = XCUIScreen.main.screenshot().image
        let small = NSImage(size: NSSize(width: 1100, height: 1100 * image.size.height / image.size.width))
        small.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: small.size))
        small.unlockFocus()
        guard let tiff = small.tiffRepresentation, let map = NSBitmapImageRep(data: tiff) else { return }
        let data = map.representation(using: .jpeg, properties: [.compressionFactor: 0.45])
        for folder in ["/tmp/cjshots", NSTemporaryDirectory()] {
            if (try? data?.write(to: URL(fileURLWithPath: folder + "/mac_" + name + ".jpg"))) != nil { return }
        }
    }

    func open(_ path: String, wait: TimeInterval = 11) {
        app.terminate()
        app.launchArguments = ["-cinejoy_mac_last_url", "https://cinejoy.pk" + path]
        app.launch()
        app.activate()
        _ = app.webViews.firstMatch.waitForExistence(timeout: 30)
        pause(wait)
    }

    func labels(_ query: XCUIElementQuery, _ limit: Int = 12) -> String {
        return query.allElementsBoundByIndex.prefix(limit).map { ($0.label.isEmpty ? ($0.value as? String ?? $0.title) : $0.label) }.filter { !$0.isEmpty }.joined(separator: " | ")
    }

    func press(_ label: String, exact: Bool = false) -> Bool {
        let rule = exact ? NSPredicate(format: "label ==[c] %@ OR title ==[c] %@", label, label) : NSPredicate(format: "label CONTAINS[c] %@ OR title CONTAINS[c] %@ OR value CONTAINS[c] %@", label, label, label)
        for query in [app.webViews.buttons, app.webViews.links, app.webViews.staticTexts, app.webViews.groups] {
            let all = query.matching(rule).allElementsBoundByIndex
            for turn in 0..<8 {
                if let hit = all.first(where: { $0.exists && $0.isHittable }) {
                    hit.click()
                    return true
                }
                if all.isEmpty { break }
                if turn < 7 { app.webViews.firstMatch.scroll(byDeltaX: 0, deltaY: -500); pause(0.6) }
            }
        }
        say("no button " + label)
        return false
    }

    func running(_ bundle: String) -> String {
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty ? "not running" : "running"
    }

    func where_() -> String { return labels(app.webViews.staticTexts, 6) + " title " + (app.windows.firstMatch.title) }

    func debug() -> String { return app.webViews.staticTexts.allElementsBoundByIndex.map { ($0.value as? String) ?? $0.label }.first { $0.contains("CJDBG") } ?? "nothing" }

    func testYouTube() {
        open("/series/259909-dexter-resurrection-2025")
        if app.webViews.buttons["Later"].exists { app.webViews.buttons["Later"].firstMatch.click(); pause(1) }
        say("Safari before: " + running("com.apple.Safari"))
        guard press("Season 1 Recap") else { shot("yt_none"); return }
        pause(8)
        shot("yt_recap")
        let link = app.webViews.links.matching(NSPredicate(format: "label ==[c] 'YouTube' OR title ==[c] 'YouTube' OR label ==[c] 'Watch on YouTube' OR title ==[c] 'Watch on YouTube'")).allElementsBoundByIndex.first { $0.isHittable }
        say("youtube link " + (link == nil ? "missing " + String(labels(app.webViews.links, 60).suffix(300)) : "there"))
        link?.click()
        pause(6)
        shot("yt_after")
        say("Safari after: " + running("com.apple.Safari") + " front \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")")
    }

    func testTyping() {
        open("/movies")
        app.typeKey("f", modifierFlags: .command)
        pause(4)
        app.typeText("batman")
        pause(5)
        shot("typed")
        say("typed: " + where_() + " url fields " + labels(app.webViews.textFields) + labels(app.webViews.searchFields))
        say("typed log: " + debug())
        app.typeKey(",", modifierFlags: .command)
        pause(4)
        app.typeKey("f", modifierFlags: .command)
        pause(4)
        app.typeText("joker")
        pause(4)
        shot("typed_again")
        say("second log: " + debug())
        open("/watch/tv/1396/1/1", wait: 14)
        app.typeKey(.space, modifierFlags: [])
        pause(5)
        shot("space")
        say("space log: " + debug())
    }

    func testAuto() {
        open("/watch/tv/1396/1/1", wait: 22)
        shot("auto_direct")
        say("opened directly: " + debug())
        open("/movie/155-the-dark-knight-2008", wait: 10)
        if press("Play", exact: true) { pause(20); shot("auto_click"); say("after a click on Play: " + debug()) }
    }

    func testLinks() {
        open("/settings")
        shot("settings")
        if press("Connect", exact: true) { pause(9); shot("trakt"); say("Trakt page: " + where_()) }
        app.typeKey("[", modifierFlags: .command)
        pause(5)
        say("Back: " + where_())
        shot("trakt_back")
        app.typeKey(.downArrow, modifierFlags: .command)
        app.webViews.firstMatch.scroll(byDeltaX: 0, deltaY: -9000)
        pause(1.5)
        let before = running("com.apple.mail")
        if press("contact@cinejoy.pk") { pause(6); shot("mail"); say("mail app before " + before + " after " + running("com.apple.mail")) }
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").first?.terminate()
    }

    func testTrailer() {
        open("/movie/155-the-dark-knight-2008")
        if press("Trailer") { pause(10); shot("trailer"); say("trailer: " + labels(app.webViews.buttons, 14)); app.typeKey(.escape, modifierFlags: []); pause(1.5); shot("trailer_esc") }
        open("/series/259909-dexter-resurrection-2025")
        if press("Recap") { pause(10); shot("recap"); app.typeKey(.escape, modifierFlags: []); pause(1.5); shot("recap_esc") }
    }

    func testMenus() {
        open("/series/259909-dexter-resurrection-2025")
        if press("Season 1") { pause(1); shot("season"); app.typeKey(.escape, modifierFlags: []); pause(1); shot("season_esc") }
        open("/lists")
        if press("Import a file") { pause(2.5); shot("import"); say("import: sheets \(app.sheets.count) dialogs \(app.dialogs.count) " + labels(app.dialogs.buttons)); app.typeKey(.escape, modifierFlags: []); pause(1); say("after Esc: sheets \(app.sheets.count) dialogs \(app.dialogs.count)") }
        open("/settings")
        if press("Turn on") { pause(2.5); shot("notify"); say("notify: " + where_()) }
    }

    func testKeys() {
        open("/movies")
        app.typeKey("f", modifierFlags: .command)
        pause(4)
        shot("cmd_f")
        say("Cmd F: " + where_())
        app.typeText("batman")
        pause(4)
        shot("cmd_f_typed")
        app.typeKey(",", modifierFlags: .command)
        pause(5)
        shot("cmd_comma")
        say("Cmd comma: " + where_())
        app.typeKey("[", modifierFlags: .command)
        pause(4)
        say("Cmd [: " + where_())
        app.typeKey("h", modifierFlags: [.command, .shift])
        pause(5)
        say("Cmd Shift H: " + where_())
        app.typeKey("r", modifierFlags: .command)
        pause(6)
        shot("reload")
        app.typeKey("f", modifierFlags: [.command, .control])
        pause(3)
        shot("fullscreen")
        app.typeKey("f", modifierFlags: [.command, .control])
        pause(3)
        shot("fullscreen_off")
        app.typeKey("m", modifierFlags: .command)
        pause(2)
        app.activate()
        pause(2)
        shot("after_minimize")
        app.typeKey("w", modifierFlags: .command)
        pause(2)
        say("after Cmd W state \(app.state.rawValue) windows \(app.windows.count)")
        app.activate()
        pause(3)
        say("after activate windows \(app.windows.count)")
        shot("after_close")
    }

    func times() -> String { return app.webViews.staticTexts.allElementsBoundByIndex.map { ($0.value as? String) ?? $0.label }.filter { $0.contains(":") }.prefix(4).joined(separator: " | ") + (app.webViews.buttons["Play"].exists ? " Play shown" : "") + (app.webViews.buttons["Pause"].exists ? " Pause shown" : "") }

    func testPlayer() {
        open("/watch/tv/1396/1/1", wait: 26)
        shot("play")
        app.webViews.firstMatch.hover()
        pause(0.6)
        say("player: " + labels(app.webViews.buttons, 24))
        shot("play_controls")
        if app.webViews.buttons["Play"].exists { say("paused at the start: " + times()); app.webViews.buttons["Play"].firstMatch.click(); pause(6); shot("play_clicked") }
        say("time " + times())
        app.typeKey("f", modifierFlags: [])
        pause(3)
        shot("play_full")
        app.typeKey(.escape, modifierFlags: [])
        pause(3)
        shot("play_window")
        app.webViews.firstMatch.hover()
        pause(0.4)
        if press("icture") { pause(4); shot("pip"); say("pip buttons " + labels(app.buttons, 20)) }
        app.typeKey(.escape, modifierFlags: [])
        pause(3)
        shot("pip_off")
        say("time later " + times())
        for name in ["Subtitles", "Settings", "Episodes", "Servers"] { app.webViews.firstMatch.hover(); if press(name, exact: true) { pause(1); shot("panel_" + name); app.typeKey(.escape, modifierFlags: []); pause(1); shot("panel_" + name + "_esc") } }
        app.typeKey("[", modifierFlags: .command)
        pause(4)
        say("Back from player: " + where_())
    }
}
