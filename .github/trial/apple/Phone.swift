import XCTest

final class Phone: XCTestCase {
    let app = XCUIApplication()

    func say(_ text: String) { print("RESULT " + text) }

    func pause(_ seconds: TimeInterval) { _ = XCTWaiter.wait(for: [XCTestExpectation(description: "pause")], timeout: seconds) }

    func shot(_ name: String) {
        let image = XCUIScreen.main.screenshot().image
        let size = CGSize(width: image.size.width * 0.9, height: image.size.height * 0.9)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        try? small.jpegData(compressionQuality: 0.45)?.write(to: URL(fileURLWithPath: "/tmp/cjshots/ios_" + name + ".jpg"))
    }

    func open(_ path: String, wait: TimeInterval = 12) {
        app.terminate()
        app.launchArguments = ["-cinejoy_last_valid_url", "https://cinejoy.pk" + path]
        app.launch()
        _ = app.webViews.firstMatch.waitForExistence(timeout: 30)
        pause(wait)
    }

    func labels(_ query: XCUIElementQuery, _ limit: Int = 14) -> String {
        return query.allElementsBoundByIndex.prefix(limit).map { $0.label }.filter { !$0.isEmpty }.joined(separator: " | ")
    }

    func press(_ label: String, exact: Bool = false) -> Bool {
        let rule = exact ? NSPredicate(format: "label ==[c] %@", label) : NSPredicate(format: "label CONTAINS[c] %@", label)
        for query in [app.webViews.buttons, app.webViews.links, app.webViews.otherElements, app.webViews.staticTexts] {
            let all = query.matching(rule).allElementsBoundByIndex
            for turn in 0..<8 {
                if let hit = all.first(where: { $0.exists && $0.isHittable }) {
                    hit.tap()
                    return true
                }
                if all.isEmpty { break }
                if turn < 7 { app.webViews.firstMatch.swipeUp(velocity: .fast); pause(0.6) }
            }
        }
        say("no button " + label)
        return false
    }

    func front() -> String {
        switch app.state {
        case .runningForeground: return "app open"
        case .runningBackground, .runningBackgroundSuspended: return "app behind"
        case .notRunning: return "APP CLOSED"
        default: return "unknown"
        }
    }

    func debug() -> String { return app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'CJDBG'")).firstMatch.exists ? app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'CJDBG'")).firstMatch.label : "nothing" }

    func testAuto() {
        open("/watch/tv/1396/1/1", wait: 22)
        shot("auto_direct")
        say("opened directly: " + debug())
        open("/movie/155-the-dark-knight-2008", wait: 10)
        if app.webViews.buttons["Later"].exists { app.webViews.buttons["Later"].firstMatch.tap(); pause(1) }
        if press("Play", exact: true) { pause(20); shot("auto_tap"); say("after a tap on Play: " + debug()) }
    }

    func testMail() {
        open("/lists", wait: 10)
        if app.webViews.buttons["Later"].exists { app.webViews.buttons["Later"].firstMatch.tap(); pause(1) }
        for _ in 0..<4 { app.webViews.firstMatch.swipeUp() }
        pause(1)
        shot("mail_before")
        let link = app.webViews.links["contact@cinejoy.pk"].firstMatch
        say("link " + (link.exists ? "hittable \(link.isHittable) \(link.frame)" : "missing"))
        if link.exists { link.tap(); pause(3); shot("mail_after"); say("alerts: " + labels(app.alerts.staticTexts) + " front " + front()) }
    }

    func testLinks() {
        open("/settings")
        shot("settings")
        if press("Connect", exact: true) { pause(9); shot("trakt"); say("Trakt page: " + labels(app.webViews.staticTexts, 8)) }
        app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.0, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        pause(5)
        shot("trakt_back")
        say("after swipe back: " + labels(app.webViews.staticTexts, 6))
        open("/settings")
        for _ in 0..<12 { app.webViews.firstMatch.swipeUp(velocity: .fast) }
        pause(1)
        if press("contact@cinejoy.pk") { pause(3); shot("mail"); say("mail: " + front() + " alerts: " + labels(app.alerts.staticTexts)) }
        if app.alerts.count > 0 { app.alerts.buttons.firstMatch.tap() }
        app.activate()
        pause(1)
    }

    func testTrailer() {
        open("/movie/155-the-dark-knight-2008")
        if press("Trailer") { pause(10); shot("trailer"); say("trailer: " + labels(app.webViews.staticTexts, 10) + " buttons " + labels(app.webViews.buttons, 10)) }
    }

    func testYouTube() {
        open("/series/259909-dexter-resurrection-2025")
        if app.webViews.buttons["Later"].exists { app.webViews.buttons["Later"].firstMatch.tap(); pause(1) }
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        guard press("Season 1 Recap") else { shot("yt_none"); return }
        pause(8)
        shot("yt_recap")
        say("recap buttons: " + labels(app.webViews.links, 30).suffix(300))
        let link = app.webViews.links.matching(NSPredicate(format: "label ==[c] 'YouTube' OR label ==[c] 'Watch on YouTube'")).allElementsBoundByIndex.first { $0.isHittable }
        say("youtube link " + (link == nil ? "missing" : "there"))
        link?.tap()
        pause(6)
        shot("yt_after")
        say("after YouTube: " + front() + ", Safari in front: \(safari.state == .runningForeground)")
        app.activate()
        pause(3)
        shot("yt_back")
        say("back: " + front() + " " + labels(app.webViews.links, 4))
    }

    func testRecap() {
        open("/series/259909-dexter-resurrection-2025")
        if press("Recap") { pause(10); shot("recap"); say("recap: " + front() + " " + labels(app.webViews.buttons, 10)) }
    }

    func testMenus() {
        open("/series/259909-dexter-resurrection-2025")
        if press("Season 1") { pause(1.5); shot("season"); app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap(); pause(1); shot("season_closed") }
        open("/lists")
        if press("Import a file") { pause(2.5); shot("import"); say("import: buttons " + labels(app.buttons, 12)) }
        open("/settings")
        if press("Turn on") { pause(2.5); shot("notify"); say("notify: " + front() + " " + labels(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons)) }
    }

    func testPlayer() {
        open("/watch/tv/1396/1/1", wait: 26)
        shot("play")
        app.webViews.firstMatch.tap()
        pause(0.8)
        shot("play_controls")
        say("player: " + labels(app.webViews.buttons, 20))
        XCUIDevice.shared.orientation = .landscapeLeft
        pause(3)
        app.webViews.firstMatch.tap()
        pause(0.8)
        shot("play_sideways")
        XCUIDevice.shared.press(.home)
        pause(4)
        shot("home")
        app.activate()
        pause(3)
        shot("play_again")
        say("back in app: " + front())
        XCUIDevice.shared.orientation = .portrait
        pause(2)
        shot("play_upright")
    }

    func testWalk() {
        open("/", wait: 14)
        shot("w_home")
        for name in ["Movies", "Shows", "My List", "Search", "Settings"] { if press(name) { pause(5); shot("w_" + name.replacingOccurrences(of: " ", with: "")); say(name + ": " + labels(app.webViews.staticTexts, 5)) } }
    }
}
