import AppKit
import CryptoKit
import Foundation
import WebKit

func assertTrue(_ cond: @autoclosure () -> Bool, _ msg: String) {
    if !cond() {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
}

func assertEqual<T: Equatable>(_ a: T, _ b: T, _ msg: String) {
    if a != b {
        fputs("FAIL: \(msg) (got \(a), expected \(b))\n", stderr)
        exit(1)
    }
}

func createMockAppBundle(at appURL: URL, bundleId: String, includeExecutable: Bool = false, version: String = "1.0.8") throws {
    let fm = FileManager.default
    let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
    try fm.createDirectory(at: contentsURL, withIntermediateDirectories: true)
    let plist: [String: Any] = ["CFBundleIdentifier": bundleId, "CFBundleShortVersionString": version]
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try data.write(to: contentsURL.appendingPathComponent("Info.plist"))
    if includeExecutable {
        let macOSDir = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
        try fm.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        let binURL = macOSDir.appendingPathComponent("CineJoy")
        try "#!/bin/sh\nexit 0\n".data(using: .utf8)!.write(to: binURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binURL.path)
    }
}

@MainActor
func waitUntil(_ seconds: TimeInterval, _ done: () -> Bool) -> Bool {
    let end = Date(timeIntervalSinceNow: seconds)
    while !done() {
        if Date() > end {
            return false
        }
        _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    }
    return true
}

@MainActor
func testClosingAWindowAnswersThePage() {
    NSApplication.shared.setActivationPolicy(.accessory)
    let popup = MacPopupWindowController(configuration: WKWebViewConfiguration(), initialHost: "cinejoy.pk")
    let page = popup.popupWebView
    popup.showWindow(nil)
    page.loadHTMLString("<title>asking</title><script>setTimeout(() => { document.title = confirm('Leave?') ? 'yes' : 'no' }, 0)</script>", baseURL: URL(string: "https://cinejoy.pk"))
    assertTrue(waitUntil(20) { popup.window?.attachedSheet != nil }, "a question from the page opens on its window")
    popup.close()
    assertTrue(waitUntil(5) { page.title == "no" }, "a window that closes answers the question of its page")
    assertTrue(popup.window?.sheets.isEmpty == true, "no question is left behind")
    page.setAllMediaPlaybackSuspended(true, completionHandler: nil)
    page.setAllMediaPlaybackSuspended(false, completionHandler: nil)
    page.closeAllMediaPresentations(completionHandler: nil)
    var answered = false
    page.evaluateJavaScript("1") { _, _ in answered = true }
    assertTrue(waitUntil(5) { answered }, "the page still answers after its window closed and its videos were stopped")
}

@main
enum MacTestRunner {
    static func main() throws {
        assertTrue(AdBlockerRules.isAllowedServiceHost("cinejoy.pk"), "cinejoy.pk allowed")
        assertTrue(AdBlockerRules.isAllowedServiceHost("server2.wing.st"), "server2.wing.st allowed")
        assertTrue(AdBlockerRules.isAllowedServiceHost("lists2.wing.st"), "lists2.wing.st allowed")
        assertTrue(AdBlockerRules.isAllowedServiceHost("api2.wing.st"), "api2.wing.st allowed")
        assertTrue(AdBlockerRules.isAllowedServiceHost("subs2.wing.st"), "subs2.wing.st allowed")
        assertTrue(AdBlockerRules.isAllowedServiceHost("imdb2.wing.st"), "imdb2.wing.st allowed")
        assertTrue(AdBlockerRules.isAllowedServiceHost("trailers.wing.st"), "trailers.wing.st allowed")
        assertTrue(AdBlockerRules.isAllowedServiceHost("challenges.cloudflare.com"), "challenges.cloudflare.com allowed")
        assertTrue(AdBlockerRules.isAllowedServiceHost("cloudflarecaptcha.com"), "cloudflarecaptcha.com allowed")
        assertTrue(AdBlockerRules.isAllowedServiceHost("sub.cloudflarecaptcha.com"), "sub.cloudflarecaptcha.com allowed")
        assertTrue(AdBlockerRules.isAllowedServiceHost("dnstest.dev"), "dnstest.dev allowed")
        assertTrue(AdBlockerRules.isAllowedServiceHost("check.ddos-guard.net"), "check.ddos-guard.net allowed")
        assertTrue(!AdBlockerRules.isAllowedServiceHost("a.wing.st"), "a.wing.st tracker rejected")
        assertTrue(!AdBlockerRules.isAllowedServiceHost(""), "empty host rejected")
        assertTrue(AdBlockerRules.isBlocked(URL(string: "https://a.wing.st/ad.js")), "a.wing.st tracker blocked")
        assertTrue(AdBlockerRules.isBlocked(URL(string: "https://doubleclick.net/pixel")), "ad host blocked")
        assertTrue(AdBlockerRules.isBlocked(URL(string: "https://googlesyndication.com/pagead/js")), "googlesyndication blocked")
        assertTrue(AdBlockerRules.isBlocked(URL(string: "https://popads.net/js/p.js")), "popads blocked")
        assertTrue(AdBlockerRules.isBlocked(URL(string: "https://cdn.example.com/popunder/loader.js")), "popunder fragment blocked")
        assertTrue(!AdBlockerRules.isBlocked(URL(string: "https://api2.wing.st/health")), "api2.wing.st allowed")
        assertTrue(!AdBlockerRules.isBlocked(URL(string: "https://subs2.wing.st/sub/1.vtt")), "subs2.wing.st allowed")
        assertTrue(!AdBlockerRules.isBlocked(URL(string: "https://lightspeed.st/hls/x.m3u8")), "lightspeed.st hls stream allowed")
        assertTrue(!AdBlockerRules.isBlocked(URL(string: "https://server2.wing.st/api/auth/login")), "auth login not blocked")
        assertTrue(AdBlockerRules.isCineJoyHttpsURL(URL(string: "https://cinejoy.pk/watch/1")), "cinejoy https valid")
        assertTrue(!AdBlockerRules.isCineJoyHttpsURL(URL(string: "http://cinejoy.pk/")), "cinejoy http rejected")
        assertTrue(!AdBlockerRules.isCineJoyHttpsURL(URL(string: "https://evil.cinejoy.pk.attacker.com/")), "spoof host rejected")
        assertTrue(!AdBlockerRules.isCineJoyHttpsURL(URL(string: "https://user@cinejoy.pk/")), "userinfo rejected")
        assertTrue(!AdBlockerRules.isCineJoyHttpsURL(URL(string: "https://@cinejoy.pk/")), "empty userinfo rejected")
        assertTrue(!AdBlockerRules.isCineJoyHttpsURL(URL(string: "https://cinejoy.pk:8443/")), "non-443 port rejected")
        assertTrue(AdBlockerRules.isCineJoyHost("cinejoy.pk"), "cinejoy.pk strict host allowed")
        assertTrue(AdBlockerRules.isCineJoyHost("www.cinejoy.pk"), "www.cinejoy.pk strict host allowed")
        assertTrue(!AdBlockerRules.isCineJoyHost("sub.cinejoy.pk"), "sub.cinejoy.pk strict host rejected")
        assertTrue(AdBlockerRules.hasRawUserInfo(URL(string: "https://@cinejoy.pk/")!), "hasRawUserInfo detects empty userinfo")
        assertTrue(AdBlockerRules.isCineJoyHttpsURL(URL(string: "https://cinejoy.pk:443/watch/1")), "explicit 443 allowed")

        assertTrue(AdBlockerRules.isAllowedMediaURL("https://cdn.example.com/hls/master.m3u8"), "public media URL allowed")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://@cdn.example.com/hls/master.m3u8"), "empty userinfo media URL rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://localhost/video.mp4"), "localhost media rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://127.0.0.1/video.mp4"), "loopback IPv4 rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://10.0.0.1/video.mp4"), "RFC1918 10/8 rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://172.16.5.4/video.mp4"), "RFC1918 172.16/12 rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://192.168.1.1/video.mp4"), "RFC1918 192.168/16 rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://169.254.169.254/latest/meta-data"), "link-local metadata rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://[::1]/video.mp4"), "IPv6 loopback rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://[fe80::1]/video.mp4"), "IPv6 link-local rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://[fd00::1]/video.mp4"), "IPv6 ULA rejected")
        assertTrue(AdBlockerRules.isDisallowedIPAddress("100.64.0.1"), "CGNAT IP rejected")
        assertTrue(!AdBlockerRules.isDisallowedIPAddress("1.1.1.1"), "public IP allowed")
        assertTrue(AdBlockerRules.resolveAndValidatePublicHost("cdn.example.com", resolver: { _ in ["1.1.1.1"] }), "public DNS host allowed")
        assertTrue(!AdBlockerRules.resolveAndValidatePublicHost("cdn.example.com", resolver: { _ in ["100.64.0.1"] }), "CGNAT DNS resolution rejected")
        assertTrue(!AdBlockerRules.resolveAndValidatePublicHost("cdn.example.com", resolver: { _ in ["169.254.169.254"] }), "metadata DNS resolution rejected")
        assertTrue(!AdBlockerRules.resolveAndValidatePublicHost("cdn.example.com", resolver: { _ in ["fe80::1"] }), "IPv6 link-local DNS resolution rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://cdn.example.com:8443/video.mp4"), "non-443 media URL rejected")
        assertTrue(
            !AdBlockerRules.isAllowedMediaURL("https://100.64.0.1/video.mp4") &&
            !AdBlockerRules.isAllowedMediaURL("https://[fc00::1]/video.mp4"),
            "CGNAT and fc00 media URLs rejected"
        )
        let validBridgeTok = String(repeating: "a1", count: 32)
        let cjURL = URL(string: "https://cinejoy.pk/settings")!
        assertTrue(BridgeTokenValidator.validateCall(providedToken: validBridgeTok, expectedToken: validBridgeTok, topFrameURL: cjURL, isMainFrame: true), "valid bridge call accepted")
        assertTrue(!BridgeTokenValidator.validateCall(providedToken: nil, expectedToken: validBridgeTok, topFrameURL: cjURL, isMainFrame: true), "missing token rejected")
        assertTrue(!BridgeTokenValidator.validateCall(providedToken: String(repeating: "b2", count: 32), expectedToken: validBridgeTok, topFrameURL: cjURL, isMainFrame: true), "wrong token rejected")
        assertTrue(!BridgeTokenValidator.validateCall(providedToken: validBridgeTok, expectedToken: validBridgeTok, topFrameURL: cjURL, isMainFrame: false), "non-main-frame bridge call rejected")
        assertTrue(!BridgeTokenValidator.validateCall(providedToken: validBridgeTok, expectedToken: validBridgeTok, topFrameURL: URL(string: "https://evil.example/"), isMainFrame: true), "non-cinejoy origin bridge call rejected")
        assertTrue(BridgeTokenValidator.isRecentUserGesture(lastInputTime: 100.0, now: 101.0), "fresh user gesture accepted")
        assertTrue(!BridgeTokenValidator.isRecentUserGesture(lastInputTime: 100.0, now: 105.0), "stale user gesture rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://2130706433/video.mp4"), "decimal loopback rejected")
        let cleanHdrs = AdBlockerRules.sanitizeMediaHeaders([
            "referer": "https://cinejoy.pk/",
            "User-Agent": "CineJoy",
            "X-Evil-Header": "bad",
            "Authorization": "Bearer secret",
            "Accept": "foo\r\nInjected: bar"
        ])
        assertEqual(cleanHdrs["Referer"] ?? "", "https://cinejoy.pk/", "Referer allowlisted")
        assertEqual(cleanHdrs["User-Agent"] ?? "", "CineJoy", "User-Agent allowlisted")
        assertTrue(cleanHdrs["X-Evil-Header"] == nil && cleanHdrs["Authorization"] == nil && cleanHdrs["Accept"] == nil, "disallowed and CRLF headers dropped")

        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "about:blank"), isMainFrame: true), "about:blank allowed")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "about:srcdoc"), isMainFrame: true), "about:srcdoc main frame rejected")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "about:srcdoc"), isMainFrame: false), "about:srcdoc subframe allowed")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "https://cinejoy.pk/"), isMainFrame: true), "https cinejoy nav allowed")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "https://challenges.cloudflare.com/turnstile"), isMainFrame: true), "https turnstile nav allowed")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "http://cinejoy.pk/"), isMainFrame: true), "http cinejoy nav rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://cdn.example/"), isMainFrame: true), "external main-frame HTTPS nav rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://cdn.example/embed"), isMainFrame: false), "arbitrary external subframe HTTPS rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://challenges.cloudflare.com:8443/turnstile"), isMainFrame: false), "non-443 subframe rejected")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "https://challenges.cloudflare.com/turnstile"), isMainFrame: false), "Turnstile subframe allowed")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "https://check.ddos-guard.net/challenge"), isMainFrame: false), "challenge subframe allowed")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://127.0.0.1/"), isMainFrame: false), "loopback IPv4 subframe rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://[::1]/"), isMainFrame: false), "loopback IPv6 subframe rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://[fc00::1]/"), isMainFrame: true), "ULA IPv6 nav rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://[fe80::1]/"), isMainFrame: true), "link-local IPv6 nav rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://subs2.wing.st/subtitles"), isMainFrame: false), "non-subframe service host rejected in subframe")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "http://cdn.example/frame"), isMainFrame: false), "http subframe rejected")

        let contentRules = AdBlockerRules.buildContentRuleListJSON() ?? ""
        let ruleObjects = (try? JSONSerialization.jsonObject(with: Data(contentRules.utf8))) as? [[String: Any]] ?? []
        let blocksTracker = ruleObjects.contains { rule in
            let trigger = rule["trigger"] as? [String: Any]
            let action = rule["action"] as? [String: Any]
            return (trigger?["url-filter"] as? String)?.contains(NSRegularExpression.escapedPattern(for: "a.wing.st")) == true &&
                (action?["type"] as? String) == "block"
        }
        let exemptsServices = ruleObjects.contains { rule in
            let trigger = rule["trigger"] as? [String: Any]
            let action = rule["action"] as? [String: Any]
            return (trigger?["url-filter"] as? String)?.contains(NSRegularExpression.escapedPattern(for: "api2.wing.st")) == true &&
                (action?["type"] as? String) == "ignore-previous-rules"
        }
        assertTrue(blocksTracker && exemptsServices, "content rule list built with tracker block and service exemptions")

        assertTrue(GitHubUpdater.isNewerVersion(tag: "v1.0.4", currentVersion: "1.0.3"), "v1.0.4 > 1.0.3")
        assertTrue(GitHubUpdater.isNewerVersion(tag: "  v1.0.4\n", currentVersion: "1.0.3"), "trimmed v1.0.4 > 1.0.3")
        assertEqual(MacUpdateCheckStatus.downloading.rawValue, "downloading", "downloading status wire value")
        assertTrue(!GitHubUpdater.isNewerVersion(tag: "v1.0.3", currentVersion: "1.0.3"), "v1.0.3 not > 1.0.3")
        assertTrue(!GitHubUpdater.isNewerVersion(tag: "v1.0.4-rc1", currentVersion: "1.0.3"), "prerelease tag rejected")
        assertTrue(!GitHubUpdater.isNewerVersion(tag: "1.0.4", currentVersion: "1.0.3"), "missing v prefix rejected")

        assertTrue(GitHubUpdater.shouldShowBanner(stagedVersion: "1.0.4", dismissedVersion: nil), "banner shown for new version")
        assertTrue(!GitHubUpdater.shouldShowBanner(stagedVersion: "1.0.4", dismissedVersion: "1.0.4"), "dismissed version banner suppressed")
        assertTrue(!GitHubUpdater.shouldShowBanner(stagedVersion: "", dismissedVersion: nil), "empty staged version suppresses banner")
        assertTrue(GitHubUpdater.periodicCheckIntervalSeconds == 1200.0, "macOS updater repeats every 20 minutes")
        assertTrue(GitHubUpdater.initialCheckDelaySeconds < 10.0, "macOS updater initial launch check is prompt")

        assertTrue(GitHubUpdater.isAllowedDownloadURL(URL(string: "https://github.com/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-macos-arm64.zip")!), "github.com allowed")
        assertTrue(GitHubUpdater.isAllowedDownloadURL(URL(string: "https://objects.githubusercontent.com/file")!), "objects.githubusercontent.com allowed")
        assertTrue(GitHubUpdater.isAllowedDownloadURL(URL(string: "https://release-assets.githubusercontent.com/file")!), "release-assets.githubusercontent.com allowed")
        assertTrue(!GitHubUpdater.isAllowedDownloadURL(URL(string: "http://github.com/file")!), "http rejected")
        assertTrue(!GitHubUpdater.isAllowedDownloadURL(URL(string: "https://evil.example/file")!), "evil host rejected")
        assertTrue(!GitHubUpdater.isAllowedDownloadURL(URL(string: "https://evil@github.com/file")!), "userinfo rejected")
        assertTrue(!GitHubUpdater.isAllowedDownloadURL(URL(string: "https://@github.com/file")!), "empty userinfo rejected")
        assertTrue(!GitHubUpdater.isAllowedDownloadURL(URL(string: "https://github.com:8443/file")!), "non-443 port rejected")
        assertTrue(GitHubUpdater.isAllowedDownloadURL(URL(string: "https://github.com:443/file")!), "explicit 443 port allowed")
        assertTrue(GitHubUpdater.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/tag/v1.0.9")!), "release tag page allowed")
        assertTrue(GitHubUpdater.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/latest")!), "release latest page allowed")
        assertTrue(!GitHubUpdater.isAllowedReleasePageURL(URL(string: "http://github.com/jewguard/cinejoy/releases/latest")!), "http release page rejected")
        assertTrue(!GitHubUpdater.isAllowedReleasePageURL(URL(string: "https://github.com/evil/cinejoy/releases/latest")!), "wrong repo release page rejected")
        assertTrue(!GitHubUpdater.isAllowedReleasePageURL(URL(string: "https://user@github.com/jewguard/cinejoy/releases/latest")!), "userinfo release page rejected")
        assertTrue(!GitHubUpdater.isAllowedReleasePageURL(URL(string: "https://github.com:8443/jewguard/cinejoy/releases/latest")!), "non-443 release page rejected")
        assertTrue(!GitHubUpdater.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/../evil")!), "dotdot release page rejected")
        assertTrue(!GitHubUpdater.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/latest%0a")!), "control char release page rejected")
        assertTrue(!GitHubUpdater.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/%2e./evil")!), "mixed dotdot release page rejected")
        assertTrue(!GitHubUpdater.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/latest%5cevil")!), "encoded backslash release page rejected")

        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("cinejoy-mac-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }
        let updatesRoot = tmpRoot.appendingPathComponent("Updates", isDirectory: true)
        let stagedApp = updatesRoot.appendingPathComponent("1.0.4/extracted/CineJoy.app", isDirectory: true)
        let outsideApp = tmpRoot.appendingPathComponent("Outside/CineJoy.app", isDirectory: true)
        let targetApp = tmpRoot.appendingPathComponent("Apps/CineJoy.app", isDirectory: true)
        let wrongNameApp = tmpRoot.appendingPathComponent("Apps/Other.app", isDirectory: true)
        let wrongIdApp = tmpRoot.appendingPathComponent("WrongId/CineJoy.app", isDirectory: true)

        try createMockAppBundle(at: stagedApp, bundleId: "pk.cinejoy.macos", includeExecutable: true)
        try createMockAppBundle(at: outsideApp, bundleId: "pk.cinejoy.macos")
        try createMockAppBundle(at: targetApp, bundleId: "pk.cinejoy.macos")
        try createMockAppBundle(at: wrongNameApp, bundleId: "pk.cinejoy.macos")
        try createMockAppBundle(at: wrongIdApp, bundleId: "com.example.other")

        assertTrue(GitHubUpdater.validateApplyUpdatePaths(sourceURL: stagedApp, targetURL: targetApp, updatesRootURL: updatesRoot), "valid staged -> target passes")
        assertTrue(!GitHubUpdater.validateApplyUpdatePaths(sourceURL: outsideApp, targetURL: targetApp, updatesRootURL: updatesRoot), "source outside updates root rejected")
        assertTrue(!GitHubUpdater.validateApplyUpdatePaths(sourceURL: stagedApp, targetURL: wrongNameApp, updatesRootURL: updatesRoot), "non-CineJoy.app target rejected")
        assertTrue(!GitHubUpdater.validateApplyUpdatePaths(sourceURL: stagedApp, targetURL: wrongIdApp, updatesRootURL: updatesRoot), "mismatched bundle id rejected")
        let missingTargetDir = tmpRoot.appendingPathComponent("WritableMissingParent", isDirectory: true)
        try FileManager.default.createDirectory(at: missingTargetDir, withIntermediateDirectories: true)
        let missingTarget = missingTargetDir.appendingPathComponent("CineJoy.app", isDirectory: true)
        assertTrue(!GitHubUpdater.validateApplyUpdatePaths(sourceURL: stagedApp, targetURL: missingTarget, updatesRootURL: updatesRoot), "non-existent target rejected")

        let symContentsParent = tmpRoot.appendingPathComponent("SymContents/CineJoy.app", isDirectory: true)
        let realContents = targetApp.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: symContentsParent, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symContentsParent.appendingPathComponent("Contents"), withDestinationURL: realContents)
        assertTrue(!GitHubUpdater.validateApplyUpdatePaths(sourceURL: stagedApp, targetURL: symContentsParent, updatesRootURL: updatesRoot), "symlinked Contents in target rejected")

        assertTrue(!GitHubUpdater.isTargetBundleWritable(URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/ABC/d/CineJoy.app")), "AppTranslocation rejected")

        assertTrue(GitHubUpdater.validateBundleInfoPlist(stagedApp), "unsigned app bundle with matching identifier stays acceptable")
        var launchCount = 0
        var shouldThrowOnLaunch = true
        let stagedBin = stagedApp.appendingPathComponent("Contents/MacOS/CineJoy")
        let stagedBinSha = GitHubUpdater.sha256Hex(fileURL: stagedBin)
        let badShaStaged = MacStagedUpdate(
            version: "1.0.8",
            canApplyInPlace: true,
            releaseURL: GitHubUpdater.fallbackReleasesPageURL,
            stagedAppURL: stagedApp,
            stagedBinaryURL: stagedBin,
            sha256: nil,
            stagedBinarySha256: String(repeating: "0", count: 64),
            changelog: MacChangelogSummary(added: [], fixed: [], removed: [])
        )
        let mockStaged = MacStagedUpdate(
            version: "1.0.8",
            canApplyInPlace: true,
            releaseURL: GitHubUpdater.fallbackReleasesPageURL,
            stagedAppURL: stagedApp,
            stagedBinaryURL: stagedBin,
            sha256: nil,
            stagedBinarySha256: stagedBinSha,
            changelog: MacChangelogSummary(added: [], fixed: [], removed: [])
        )
        assertTrue(!GitHubUpdater.shouldOpenReleasePageInsteadOfRestart(mockStaged), "macOS in-place update asks to restart")
        assertTrue(!GitHubUpdater.shouldOpenReleasePageInsteadOfRestart(nil), "macOS no staged update does nothing")
        let downloadOnlyStaged = MacStagedUpdate(
            version: "1.0.8",
            canApplyInPlace: false,
            releaseURL: GitHubUpdater.fallbackReleasesPageURL,
            stagedAppURL: nil,
            stagedBinaryURL: nil,
            sha256: nil,
            stagedBinarySha256: nil,
            changelog: MacChangelogSummary(added: [], fixed: [], removed: [])
        )
        assertTrue(GitHubUpdater.shouldOpenReleasePageInsteadOfRestart(downloadOnlyStaged), "macOS Download opens the release page, not a restart prompt")
        let launchGuardUpdater = GitHubUpdater(
            currentVersion: "1.0.7",
            updatesRootOverride: updatesRoot,
            targetBundleOverride: targetApp,
            processLauncher: { _, _ in
                if shouldThrowOnLaunch {
                    throw NSError(domain: "test", code: 1)
                }
                launchCount += 1
            }
        )
        launchGuardUpdater.seedStagedUpdateForTesting(badShaStaged)
        assertTrue(!launchGuardUpdater.launchStagedUpdater(relaunch: true), "mismatched staged binary sha256 rejected before launch")
        launchGuardUpdater.seedStagedUpdateForTesting(mockStaged)
        assertTrue(!launchGuardUpdater.launchStagedUpdater(relaunch: true), "throwing launcher returns false and resets flag")
        shouldThrowOnLaunch = false
        assertTrue(launchGuardUpdater.launchStagedUpdater(relaunch: true), "retry after failed launch succeeds")
        assertTrue(!launchGuardUpdater.launchStagedUpdater(relaunch: true), "double-launch prevented cleanly")
        assertEqual(launchCount, 1, "updater helper invoked exactly once")

        let symTarget = tmpRoot.appendingPathComponent("SymApps/CineJoy.app", isDirectory: true)
        try FileManager.default.createDirectory(at: symTarget.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symTarget, withDestinationURL: targetApp)
        assertTrue(!GitHubUpdater.validateApplyUpdatePaths(sourceURL: stagedApp, targetURL: symTarget, updatesRootURL: updatesRoot), "symlink target rejected")

        let escapingLink = stagedApp.appendingPathComponent("Contents/escape")
        try FileManager.default.createSymbolicLink(at: escapingLink, withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        assertTrue(!GitHubUpdater.validateApplyUpdatePaths(sourceURL: stagedApp, targetURL: targetApp, updatesRootURL: updatesRoot), "escaping symlink inside staged bundle rejected")
        try? FileManager.default.removeItem(at: escapingLink)

        let danglingEscapeLink = stagedApp.appendingPathComponent("Contents/dangling-escape")
        try FileManager.default.createSymbolicLink(
            atPath: danglingEscapeLink.path,
            withDestinationPath: "../../../../tmp/nonexistent-cinejoy-target-\(UUID().uuidString)"
        )
        assertTrue(!GitHubUpdater.verifyNoEscapingSymlinks(inside: stagedApp), "dangling escaping symlink rejected")
        assertTrue(!GitHubUpdater.validateApplyUpdatePaths(sourceURL: stagedApp, targetURL: targetApp, updatesRootURL: updatesRoot), "dangling escaping symlink rejected during apply validation")
        try? FileManager.default.removeItem(at: danglingEscapeLink)

        let internalLink = stagedApp.appendingPathComponent("Contents/MacOS/CineJoyLink")
        try FileManager.default.createSymbolicLink(atPath: internalLink.path, withDestinationPath: "CineJoy")
        assertTrue(GitHubUpdater.verifyNoEscapingSymlinks(inside: stagedApp), "internal relative symlink accepted")
        try? FileManager.default.removeItem(at: internalLink)

        assertTrue(InjectedScriptCompactor.compact("  a();\n\n  // note\n    b();\n") == "a();\nb();\n", "macOS compactor drops indentation, blank and comment lines")
        assertTrue(InjectedScriptCompactor.compact("var s = `x`;\n  y();\n") == "var s = `x`;\n  y();\n", "macOS compactor leaves template-literal scripts unchanged")
        assertTrue(DesktopWebScripts.documentStartSource.utf8.count < 51000, "macOS document-start script stays under 51000 bytes")
        assertTrue(DesktopWebScripts.documentEndSource.utf8.count < 54000, "macOS document-end script stays under 54000 bytes")
        assertTrue(!DesktopWebScripts.documentStartSource.contains("\n    "), "macOS document-start script is compacted")
        let docStart = DesktopWebScripts.documentStartSource
        let docEnd = DesktopWebScripts.documentEndSource
        assertTrue(docEnd.contains("Installed app version. \u{00A9} 2026 CineJoy, GPL v3."), "macOS settings show the copyright line")
        assertTrue(docStart.contains("https://subs2.wing.st"), "macOS subs2 preconnect present")
        assertTrue(docStart.contains("dns-prefetch"), "macOS dns-prefetch present")
        assertTrue(docStart.contains("__cinejoyEnsureWatchPreconnects"), "macOS deferred watch preconnect present")
        assertTrue(docStart.contains("__cinejoyPruneSubtitleTracks"), "macOS subtitle track pruning present")
        assertTrue(docStart.contains("__cinejoyAttachVideoStallRecovery"), "macOS stall recovery present")
        for name in ["__cj_attach_stall_recovery", "__cj_prune_subtitle_tracks", "__cj_ensure_watch_preconnects", "__cj_content_ready"] {
            assertTrue(docStart.contains("document.addEventListener(\"\(name)\""), "macOS page world listens for \(name)")
            assertTrue(docEnd.contains("dispatchPageBridgeEvent(\"\(name)\""), "macOS end script sends \(name)")
        }
        for fn in ["__cinejoyAttachVideoStallRecovery(", "__cinejoyPruneSubtitleTracks(", "__cinejoyEnsureWatchPreconnects(", "__cinejoyNotifyContentReady("] {
            assertTrue(!docEnd.contains("window." + fn), "macOS end script does not call page function \(fn) it cannot see")
        }
        assertTrue(docStart.contains("if (vid.seeking) {"), "macOS stall gap nudge skips pending seeks")
        assertTrue(docStart.contains("!nudged && !vid.seeking"), "macOS stall blind nudge skips pending seeks")
        assertTrue(docStart.contains("navigator.serviceWorker"), "macOS serviceWorker deferral present")
        assertTrue(docStart.contains("pointerover"), "macOS hover/focus watch preconnect trigger present")
        assertTrue(docStart.contains("__cjTrackHooked"), "macOS track mutation hook present")
        assertTrue(docEnd.contains("100vw"), "macOS viewport fallback present")
        assertTrue(!docStart.contains("cinejoy_blank_reload_at"), "macOS injected blank reload removed; native watchdog owns it")
        assertTrue(!docStart.contains("scheduleBlankCheck"), "macOS injected blank timer removed")
        assertTrue(docStart.contains("XMLHttpRequest"), "macOS XHR media retry wrapper present")
        assertTrue(docStart.contains("retry-after"), "macOS retry-after header handling present")
        assertTrue(docEnd.contains("#cinejoy-"), "macOS update overlay CSS selector present")
        assertTrue(docEnd.contains("exitNativeFullscreen"), "macOS Esc fullscreen exit hook present")
        assertTrue(docEnd.contains("data-cj-toast"), "macOS Later toast present")
        assertTrue(docEnd.contains("180000"), "macOS 180s downloading timer present")
        assertTrue(docStart.contains("https://recaps.wing.st"), "macOS recaps preconnect present")
        assertTrue(docStart.contains("https://subs2.wing.st/sub/"), "macOS subs2 subtitle retry present")
        assertTrue(docStart.contains(".login-panel"), "macOS .login-panel notice mount present")
        assertTrue(docEnd.contains("webkitDisplayingFullscreen"), "macOS webkit fullscreen exit guard present")
        assertTrue(docEnd.contains("preferStorage"), "macOS storage zoom precedence present")
        assertTrue(docStart.contains("Storage.prototype.setItem"), "macOS same-tab setItem hook in page world")
        assertTrue(docStart.contains("__cj_route_changed"), "macOS route event dispatched from page world")
        assertTrue(docEnd.contains("__cinejoySetBridgeToken"), "macOS bridge token setter present")
        assertTrue(docEnd.contains("__cinejoyResetApplyState"), "macOS apply reset hook present")
        assertTrue(docEnd.contains("__cinejoySyncUpdateState"), "macOS unified update state hook present")
        assertTrue(docEnd.contains("isTrustedUserGesture"), "macOS user gesture check present")
        assertTrue(docEnd.contains("Mirror (git.jewguard.dev)"), "macOS mirror label present")
        assertTrue(docEnd.contains("vid.style.objectFit"), "macOS inline objectFit read present")
        assertTrue(docEnd.contains("attributeFilter: [\"class\", \"style\"]"), "macOS style mutation observer present")
        assertTrue(docEnd.contains("data-layout"), "macOS update banner data-layout present")
        assertTrue(docEnd.contains("\"compact\""), "macOS watch compact banner layout present")
        assertTrue(docEnd.contains("cinejoy-app-updates"), "macOS app updates settings card present")
        assertTrue(docEnd.contains("Switch to Beta"), "macOS switch to beta settings row present")
        assertTrue(docEnd.contains("openBetaSite"), "macOS switch to beta bridge message present")
        assertEqual(GitHubUpdater.betaSiteURL.absoluteString, "https://beta.jewguard.dev", "macOS switch to beta opens the beta site only")
        assertTrue(docEnd.contains("cinejoy-settings-tab-updates"), "macOS updates settings nav tab present")
        assertTrue(docEnd.contains("cinejoy_auto_update"), "macOS auto update storage key present")
        assertTrue(docEnd.contains("setAutoUpdateEnabled"), "macOS auto update bridge message present")
        assertTrue(docEnd.contains("__cinejoySyncNativeAutoUpdate"), "macOS native auto update sync present")
        assertTrue(docEnd.contains("data-cj-nav-bound"), "macOS settings nav delegation guard present")
        assertTrue(docEnd.contains("is-active"), "macOS settings tab active class handling present")
        assertTrue(docEnd.contains("location.pathname === \"/settings\""), "macOS exact settings route match present")
        assertTrue(!docEnd.contains("location.pathname.indexOf(\"/settings\")"), "macOS settings prefix match removed")
        assertTrue(docEnd.contains("ev.key === \"cinejoy_auto_update\""), "macOS auto update storage listener present")
        assertTrue(docEnd.contains("Update now?"), "macOS compact update label present")
        assertTrue(docEnd.contains("Hide"), "macOS compact Hide button present")
        assertTrue(docEnd.contains("Show Popups in Video"), "macOS video popup setting row present")
        assertTrue(docEnd.contains("Check for Updates"), "macOS manual update check button present")
        assertTrue(docEnd.contains("Restart?"), "macOS settings restart button present")
        assertTrue(docEnd.contains("Show fixes"), "macOS collapsible fixes toggle present")
        assertTrue(docEnd.contains("cinejoy_update_video_popups"), "macOS video popups storage key present")
        assertTrue(docEnd.contains("checkForUpdatesNow"), "macOS manual update check bridge message present")
        assertTrue(docEnd.contains("__cinejoyUpdateCheckResult"), "macOS update check result handler present")
        assertTrue(docEnd.contains("retryAfterSeconds"), "macOS retryAfterSeconds UI handling present")
        assertTrue(docEnd.contains("data-cinejoy-update-styles"), "macOS update stylesheet marker present")
        assertTrue(!docEnd.contains("location.pathname !== \"/\""), "macOS update banner not restricted to home route")

        let tmpFile = tmpRoot.appendingPathComponent("payload.bin")
        try "cinejoy-sha-test".data(using: .utf8)!.write(to: tmpFile)
        let computed = GitHubUpdater.sha256Hex(fileURL: tmpFile)
        let otherHash = "9f7d6760c3041c0d1f7f03923e8f06253b6db0bb7b8f91009911420389f53d21"
        assertTrue(computed != nil && computed!.count == 64, "sha256 computed")
        let parsedSums = GitHubUpdater.parseSha256Sums("\(computed!)  cinejoy-macos-arm64.zip\n\(otherHash) *cinejoy-windows.exe\n")
        assertEqual(parsedSums["cinejoy-macos-arm64.zip"] ?? "", computed!, "parsed macos sha")
        assertTrue(GitHubUpdater.constantTimeEquals(computed!, parsedSums["cinejoy-macos-arm64.zip"]!), "constant-time match")
        assertTrue(!GitHubUpdater.constantTimeEquals(computed!, otherHash), "constant-time mismatch")

        let xssStaged = MacStagedUpdate(
            version: "1.0.9",
            canApplyInPlace: true,
            releaseURL: GitHubUpdater.fallbackReleasesPageURL,
            stagedAppURL: nil,
            stagedBinaryURL: nil,
            sha256: nil,
            stagedBinarySha256: nil,
            changelog: MacChangelogSummary(
                added: ["<script>alert(1)&</script>"],
                fixed: ["Line\u{2028}Sep\u{2029}End"],
                removed: []
            )
        )
        let xssJson = xssStaged.toBannerJSON() ?? ""
        assertTrue(xssJson.contains("\\u003cscript\\u003e"), "macOS banner JSON escapes < and >")
        assertTrue(xssJson.contains("\\u0026"), "macOS banner JSON escapes &")
        assertTrue(xssJson.contains("\\u2028") && xssJson.contains("\\u2029"), "macOS banner JSON escapes U+2028 and U+2029")
        assertTrue(!xssJson.contains("<") && !xssJson.contains(">") && !xssJson.contains("&"), "macOS banner JSON contains no raw < > &")
        assertTrue(!xssJson.contains("\u{2028}") && !xssJson.contains("\u{2029}"), "macOS banner JSON contains no raw line/paragraph separators")
        let manualRes = MacUpdateCheckResult(
            status: .error,
            currentVersion: "1.0.9",
            staged: nil,
            message: "<img src=x>&\u{2028}err"
        )
        let resJson = manualRes.toResultJSON() ?? ""
        assertTrue(resJson.contains("\\u003cimg") && resJson.contains("\\u0026") && resJson.contains("\\u2028"), "macOS update result JSON escaped")
        assertTrue(!resJson.contains("<") && !resJson.contains(">") && !resJson.contains("&"), "macOS update result JSON contains no raw < > &")
        let limitedRes = MacUpdateCheckResult(
            status: .rateLimited,
            currentVersion: "1.0.9",
            staged: nil,
            message: "Please wait before checking again.",
            retryAfterSeconds: 8.2
        )
        let limitedJson = limitedRes.toResultJSON() ?? ""
        assertTrue(limitedJson.contains("\"status\":\"rate_limited\""), "macOS rate_limited status serialized")
        assertTrue(limitedJson.contains("\"retryAfterSeconds\":9"), "macOS rate_limited retryAfterSeconds ceiled")

        let cl = GitHubUpdater.parseShortChangelog("### Added\n- Native macOS arm64 app\n### Fixed\n- Turnstile signup\n### Removed\n- Fullscreen toggle\n")
        assertEqual(cl.added, ["Native macOS arm64 app"], "changelog added")
        assertEqual(cl.fixed, ["Turnstile signup"], "changelog fixed")
        assertEqual(cl.removed, ["Fullscreen toggle"], "changelog removed")
        let plainCl = GitHubUpdater.parseShortChangelog("Fixed\n- Faster loading\n- Fixed Back button\n\nSupport is on the Website.\n")
        assertEqual(plainCl.fixed, ["Faster loading", "Fixed Back button"], "macOS plain Fixed heading parsed")
        assertEqual(GitHubUpdater.parseShortChangelog("Fixed Back button\n- Not an item\n").fixed, [], "macOS sentence is not a heading")
        assertTrue(GitHubUpdater.isAllowedReleasePageURL(GitHubUpdater.fallbackGiteaReleasesPageURL), "macOS Gitea fallback release page passes its own allow-list")

        assertTrue(GitHubUpdater.isAllowedDownloadURL(URL(string: "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/cinejoy-macos-arm64.zip")!, source: .gitea), "gitea release download URL allowed")
        assertTrue(GitHubUpdater.isAllowedDownloadURL(URL(string: "https://git.jewguard.dev/attachments/12345")!, source: .gitea), "gitea attachment URL allowed")
        assertTrue(!GitHubUpdater.isAllowedDownloadURL(URL(string: "https://git.jewguard.dev/other/repo/releases/download/v1.0.8/a.zip")!, source: .gitea), "gitea wrong repo rejected")
        assertTrue(!GitHubUpdater.isAllowedDownloadURL(URL(string: "https://github.com/jewguard/cinejoy/releases/download/v1.0.8/a.zip")!, source: .gitea), "cross-source GitHub URL rejected for Gitea")
        assertTrue(!GitHubUpdater.isAllowedDownloadURL(URL(string: "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/a.zip")!, source: .github), "cross-source Gitea URL rejected for GitHub")

        let mirrorZipSrc = tmpRoot.appendingPathComponent("MirrorPayload", isDirectory: true)
        let mirrorBundleSrc = mirrorZipSrc.appendingPathComponent("CineJoy.app", isDirectory: true)
        try createMockAppBundle(at: mirrorBundleSrc, bundleId: "pk.cinejoy.macos", includeExecutable: true)
        let mirrorArchiveURL = tmpRoot.appendingPathComponent("cinejoy-macos-arm64.zip")
        let dittoZipProc = Process()
        dittoZipProc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        dittoZipProc.arguments = ["-c", "-k", "--keepParent", mirrorBundleSrc.path, mirrorArchiveURL.path]
        try dittoZipProc.run()
        dittoZipProc.waitUntilExit()
        assertEqual(dittoZipProc.terminationStatus, Int32(0), "created test macOS zip")
        let archiveData = try Data(contentsOf: mirrorArchiveURL)
        let archiveSha = GitHubUpdater.sha256Hex(fileURL: mirrorArchiveURL)!

        func runMacCheck(_ updater: GitHubUpdater, manual: Bool = true) -> MacUpdateCheckResult {
            var got: MacUpdateCheckResult?
            updater.checkForUpdateDetailed(manual: manual) { res in
                if res.status != .downloading {
                    got = res
                }
            }
            let deadline = Date().addingTimeInterval(5.0)
            while got == nil && Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            }
            assertTrue(got != nil, "macOS update check completed before timeout")
            return got!
        }

        let mirrorAssetURL = "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/cinejoy-macos-arm64.zip"
        let mirrorSumsURL = "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/SHA256SUMS.txt"
        let mirrorSigURL = "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/SHA256SUMS.txt.sig"
        let validGiteaPayload = """
        {"tag_name":"v1.0.8","draft":false,"prerelease":false,"body":"### Fixed\\n- Mirror update","assets":[{"name":"cinejoy-macos-arm64.zip","browser_download_url":"\(mirrorAssetURL)"},{"name":"SHA256SUMS.txt","browser_download_url":"\(mirrorSumsURL)"},{"name":"SHA256SUMS.txt.sig","browser_download_url":"\(mirrorSigURL)"}]}
        """.data(using: .utf8)!
        let unsignedGiteaPayload = """
        {"tag_name":"v1.0.8","draft":false,"prerelease":false,"body":"","assets":[{"name":"cinejoy-macos-arm64.zip","browser_download_url":"\(mirrorAssetURL)"},{"name":"SHA256SUMS.txt","browser_download_url":"\(mirrorSumsURL)"}]}
        """.data(using: .utf8)!
        let validSumsData = "\(archiveSha)  cinejoy-macos-arm64.zip\n".data(using: .utf8)!
        let testSigningKey = P256.Signing.PrivateKey()
        let otherSigningKey = P256.Signing.PrivateKey()
        let testPublicKey = testSigningKey.publicKey.derRepresentation.base64EncodedString()
        func signSums(_ data: Data, _ key: P256.Signing.PrivateKey) -> Data {
            let sig = try! key.signature(for: data)
            return (sig.derRepresentation.base64EncodedString() + "\n").data(using: .utf8)!
        }
        let validSigData = signSums(validSumsData, testSigningKey)

        let vectorPub = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEquE+PyN7oZhSDE8WZ0xeLv/S1MmyrPOm++CuvdPskJNIn8S4LFFpNpktphA7uciMcWr2GvCE5xP4ggF0qaHQ5Q=="
        let vectorSig = "MEYCIQD67wYJquvc8A9iDiFcBqciE9ojJI0B5GoW+ETOMJKv8gIhANmOKFWxK+hTOErtm6LEHTmUK7WlYMKC5p2fxBydQ38i"
        let vectorNames = ["cinejoy-firestick.apk", "cinejoy-android.apk", "cinejoy-ios.ipa", "cinejoy-macos-arm64.zip", "cinejoy-macos-arm64.dmg", "cinejoy-windows.exe"]
        let vectorLetters = Array("abcdef")
        let vectorSums = vectorNames.enumerated().map { String(repeating: String(vectorLetters[$0.offset]), count: 64) + "  " + $0.element + "\n" }.joined()
        let vectorData = vectorSums.data(using: .utf8)!
        assertTrue(GitHubUpdater.verifySumsSignature(sumsData: vectorData, signatureText: vectorSig, publicKeyBase64: vectorPub), "macOS verifies fixed signature vector")
        assertTrue(GitHubUpdater.verifySumsSignature(sumsData: vectorData, signatureText: vectorSig + "\n", publicKeyBase64: vectorPub), "macOS allows trailing newline on signature")
        assertTrue(!GitHubUpdater.verifySumsSignature(sumsData: vectorSums.replacingOccurrences(of: "aaaa", with: "aaab").data(using: .utf8)!, signatureText: vectorSig, publicKeyBase64: vectorPub), "macOS refuses tampered sums")
        assertTrue(!GitHubUpdater.verifySumsSignature(sumsData: vectorData, signatureText: vectorSig, publicKeyBase64: GitHubUpdater.sumsPublicKeyBase64), "macOS refuses a signature from another key")
        assertTrue(!GitHubUpdater.verifySumsSignature(sumsData: vectorData, signatureText: "", publicKeyBase64: vectorPub), "macOS refuses empty signature")
        assertTrue(!GitHubUpdater.verifySumsSignature(sumsData: vectorData, signatureText: "!!!!", publicKeyBase64: vectorPub), "macOS refuses garbage signature")
        assertEqual(GitHubUpdater.sumsPublicKeyBase64, "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE0qnnxw5BjhhHWoI4cPifM263s4VB90dzl+vx8mPC84igyhXqxt6mdsMmOyrTMW9aJbl94kwhZo2PE2bHusyLRw==", "macOS pins the owner key")

        let fallbackStatuses = [404, 410, 451, 403, 0, 502]
        for (idx, ghCode) in fallbackStatuses.enumerated() {
            let caseRoot = updatesRoot.appendingPathComponent("case-\(idx)", isDirectory: true)
            var ghMetaHits = 0
            var giteaSentEtag: String? = "unexpected"
            let ghUpdater = GitHubUpdater(
                currentVersion: "1.0.7",
                updatesRootOverride: caseRoot,
                targetBundleOverride: targetApp,
                mockTransport: { req in
                    let abs = req.url?.absoluteString ?? ""
                    if abs == GitHubUpdater.latestReleaseAPIURL.absoluteString {
                        ghMetaHits += 1
                        if ghCode == 0 { return nil }
                        return MacFetchResult(statusCode: ghCode)
                    }
                    if abs == GitHubUpdater.latestGiteaReleaseAPIURL.absoluteString {
                        giteaSentEtag = req.value(forHTTPHeaderField: "If-None-Match")
                        return MacFetchResult(statusCode: 200, data: validGiteaPayload)
                    }
                    if abs == mirrorSumsURL {
                        return MacFetchResult(statusCode: 200, data: validSumsData)
                    }
                    if abs == mirrorSigURL {
                        return MacFetchResult(statusCode: 200, data: validSigData)
                    }
                    if abs == mirrorAssetURL {
                        return MacFetchResult(statusCode: 200, data: archiveData)
                    }
                    return nil
                }
            )
            ghUpdater.sumsPublicKeyOverride = testPublicKey
            let res = runMacCheck(ghUpdater, manual: false)
            assertEqual(res.status, .available, "macOS fallback case \(ghCode) reaches Gitea available")
            assertEqual(res.source, .gitea, "macOS fallback reports gitea source")
            assertTrue(giteaSentEtag == nil, "GitHub ETag never sent to Gitea")
            if ghCode == 0 || ghCode >= 500 {
                assertEqual(ghMetaHits, 2, "macOS retries GitHub once before Gitea fallback")
            }
            ghUpdater.shutdown()
        }

        let emptyJsonRoot = updatesRoot.appendingPathComponent("case-empty-json", isDirectory: true)
        let emptyJsonUpdater = GitHubUpdater(
            currentVersion: "1.0.7",
            updatesRootOverride: emptyJsonRoot,
            targetBundleOverride: targetApp,
            mockTransport: { req in
                let abs = req.url?.absoluteString ?? ""
                if abs == GitHubUpdater.latestReleaseAPIURL.absoluteString {
                    return MacFetchResult(statusCode: 200, data: Data())
                }
                if abs == GitHubUpdater.latestGiteaReleaseAPIURL.absoluteString {
                    return MacFetchResult(statusCode: 200, data: validGiteaPayload)
                }
                if abs == mirrorSumsURL {
                    return MacFetchResult(statusCode: 200, data: validSumsData)
                }
                if abs == mirrorSigURL {
                    return MacFetchResult(statusCode: 200, data: validSigData)
                }
                if abs == mirrorAssetURL {
                    return MacFetchResult(statusCode: 200, data: archiveData)
                }
                return nil
            }
        )
        emptyJsonUpdater.sumsPublicKeyOverride = testPublicKey
        let emptyRes = runMacCheck(emptyJsonUpdater)
        assertEqual(emptyRes.status, .available, "macOS empty GitHub JSON falls back to Gitea")
        emptyJsonUpdater.shutdown()

        let offlineUpdater = GitHubUpdater(
            currentVersion: "1.0.7",
            updatesRootOverride: updatesRoot.appendingPathComponent("case-offline", isDirectory: true),
            targetBundleOverride: targetApp,
            mockTransport: { _ in nil }
        )
        let offlineRes = runMacCheck(offlineUpdater)
        assertEqual(offlineRes.status, .offline, "macOS both sources down returns offline")
        assertEqual(offlineRes.source, .offline, "macOS offline source preserved")
        offlineUpdater.shutdown()

        var replayFetched = false
        let replayUpdater = GitHubUpdater(
            currentVersion: "1.0.7",
            updatesRootOverride: updatesRoot.appendingPathComponent("case-replay", isDirectory: true),
            targetBundleOverride: targetApp,
            mockTransport: { req in
                let abs = (req.url?.absoluteString ?? "").replacingOccurrences(of: "v1.0.9", with: "v1.0.8")
                if abs == GitHubUpdater.latestReleaseAPIURL.absoluteString {
                    return MacFetchResult(statusCode: 404)
                }
                if abs == GitHubUpdater.latestGiteaReleaseAPIURL.absoluteString {
                    let renamed = String(data: validGiteaPayload, encoding: .utf8)!.replacingOccurrences(of: "v1.0.8", with: "v1.0.9")
                    return MacFetchResult(statusCode: 200, data: renamed.data(using: .utf8)!)
                }
                if abs == mirrorSumsURL {
                    return MacFetchResult(statusCode: 200, data: validSumsData)
                }
                if abs == mirrorSigURL {
                    return MacFetchResult(statusCode: 200, data: validSigData)
                }
                if abs == mirrorAssetURL {
                    replayFetched = true
                    return MacFetchResult(statusCode: 200, data: archiveData)
                }
                return nil
            }
        )
        replayUpdater.sumsPublicKeyOverride = testPublicKey
        let replayRes = runMacCheck(replayUpdater)
        assertTrue(replayFetched, "macOS replay case reaches the signed file")
        assertEqual(replayRes.status, .error, "macOS refuses an old signed build under a new version")
        assertTrue(replayRes.staged == nil && replayUpdater.stagedUpdate == nil, "macOS replay case stages nothing")
        replayUpdater.shutdown()

        let badSums = "\(String(repeating: "0", count: 64))  cinejoy-macos-arm64.zip\n".data(using: .utf8)!
        let signedCases: [(String, Data, Data, Data, String?)] = [
            ("bad-sha", validGiteaPayload, badSums, signSums(badSums, testSigningKey), testPublicKey),
            ("tampered", validGiteaPayload, badSums, validSigData, testPublicKey),
            ("wrong-key", validGiteaPayload, validSumsData, signSums(validSumsData, otherSigningKey), testPublicKey),
            ("unsigned", unsignedGiteaPayload, validSumsData, validSigData, testPublicKey),
            ("garbage-sig", validGiteaPayload, validSumsData, "bm90IGEgc2lnbmF0dXJl".data(using: .utf8)!, testPublicKey),
            ("pinned-key", validGiteaPayload, validSumsData, validSigData, nil)
        ]
        for (name, payload, sums, sig, key) in signedCases {
            var archiveFetched = false
            let caseUpdater = GitHubUpdater(
                currentVersion: "1.0.7",
                updatesRootOverride: updatesRoot.appendingPathComponent("case-\(name)", isDirectory: true),
                targetBundleOverride: targetApp,
                mockTransport: { req in
                    let abs = req.url?.absoluteString ?? ""
                    if abs == GitHubUpdater.latestReleaseAPIURL.absoluteString {
                        return MacFetchResult(statusCode: 404)
                    }
                    if abs == GitHubUpdater.latestGiteaReleaseAPIURL.absoluteString {
                        return MacFetchResult(statusCode: 200, data: payload)
                    }
                    if abs == mirrorSumsURL {
                        return MacFetchResult(statusCode: 200, data: sums)
                    }
                    if abs == mirrorSigURL {
                        return MacFetchResult(statusCode: 200, data: sig)
                    }
                    if abs == mirrorAssetURL {
                        archiveFetched = true
                        return MacFetchResult(statusCode: 200, data: archiveData)
                    }
                    return nil
                }
            )
            caseUpdater.sumsPublicKeyOverride = key
            let caseRes = runMacCheck(caseUpdater)
            assertEqual(caseRes.status, .error, "macOS \(name) fails closed")
            assertTrue(caseRes.staged == nil, "macOS \(name) stages nothing")
            if name != "bad-sha" {
                assertTrue(!archiveFetched, "macOS \(name) never downloads the update")
                assertEqual(caseRes.message ?? "", "Update verification failed.", "macOS \(name) says verification failed")
            }
            caseUpdater.shutdown()
        }

        let readOnlyTarget = URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/ABC/d/CineJoy.app")
        let readOnlyCases = signedCases.filter { $0.0 != "bad-sha" } + [("signed", validGiteaPayload, validSumsData, validSigData, testPublicKey)]
        for (name, payload, sums, sig, key) in readOnlyCases {
            var archiveFetched = false
            let readOnlyUpdater = GitHubUpdater(
                currentVersion: "1.0.7",
                updatesRootOverride: updatesRoot.appendingPathComponent("case-readonly-\(name)", isDirectory: true),
                targetBundleOverride: readOnlyTarget,
                mockTransport: { req in
                    let abs = req.url?.absoluteString ?? ""
                    if abs == GitHubUpdater.latestReleaseAPIURL.absoluteString {
                        return MacFetchResult(statusCode: 404)
                    }
                    if abs == GitHubUpdater.latestGiteaReleaseAPIURL.absoluteString {
                        return MacFetchResult(statusCode: 200, data: payload)
                    }
                    if abs == mirrorSumsURL {
                        return MacFetchResult(statusCode: 200, data: sums)
                    }
                    if abs == mirrorSigURL {
                        return MacFetchResult(statusCode: 200, data: sig)
                    }
                    if abs == mirrorAssetURL {
                        archiveFetched = true
                        return MacFetchResult(statusCode: 200, data: archiveData)
                    }
                    return nil
                }
            )
            readOnlyUpdater.sumsPublicKeyOverride = key
            let readOnlyRes = runMacCheck(readOnlyUpdater)
            assertTrue(!archiveFetched, "macOS read-only folder \(name) downloads nothing")
            if name == "signed" {
                assertEqual(readOnlyRes.status, .available, "macOS read-only folder offers a signed release")
                assertTrue(readOnlyRes.staged?.canApplyInPlace == false, "macOS read-only folder offers a download, not a restart")
            } else {
                assertEqual(readOnlyRes.status, .error, "macOS read-only folder never offers a \(name) release")
                assertEqual(readOnlyRes.message ?? "", "Update verification failed.", "macOS read-only folder says \(name) failed verification")
                assertTrue(readOnlyRes.staged == nil && readOnlyUpdater.stagedUpdate == nil, "macOS read-only folder keeps nothing from a \(name) release")
            }
            readOnlyUpdater.shutdown()
        }

        for (laggingTag, manual) in [("v1.0.7", false), ("v1.0.7", true), ("v1.0.6", false), ("v1.0.6", true), ("v1.0.5", true)] {
            var currentPayload = validGiteaPayload
            var laggingAssetFetched = false
            let laggingUpdater = GitHubUpdater(
                currentVersion: "1.0.6",
                updatesRootOverride: updatesRoot.appendingPathComponent("case-lagging-\(laggingTag)-\(manual)", isDirectory: true),
                targetBundleOverride: targetApp,
                mockTransport: { req in
                    let abs = req.url?.absoluteString ?? ""
                    if abs == GitHubUpdater.latestReleaseAPIURL.absoluteString {
                        return MacFetchResult(statusCode: 404)
                    }
                    if abs == GitHubUpdater.latestGiteaReleaseAPIURL.absoluteString {
                        return MacFetchResult(statusCode: 200, data: currentPayload)
                    }
                    if abs.contains(laggingTag) && abs.hasSuffix(".zip") {
                        laggingAssetFetched = true
                    }
                    let same = abs.replacingOccurrences(of: laggingTag, with: "v1.0.8")
                    if same == mirrorSumsURL {
                        return MacFetchResult(statusCode: 200, data: validSumsData)
                    }
                    if same == mirrorSigURL {
                        return MacFetchResult(statusCode: 200, data: validSigData)
                    }
                    if same == mirrorAssetURL {
                        return MacFetchResult(statusCode: 200, data: archiveData)
                    }
                    return nil
                }
            )
            laggingUpdater.sumsPublicKeyOverride = testPublicKey
            assertEqual(runMacCheck(laggingUpdater, manual: false).status, .available, "macOS stages the newest release first")
            let stagedPath = laggingUpdater.stagedUpdate?.stagedAppURL?.path ?? ""
            currentPayload = String(data: validGiteaPayload, encoding: .utf8)!.replacingOccurrences(of: "v1.0.8", with: laggingTag).data(using: .utf8)!
            let laggingRes = runMacCheck(laggingUpdater, manual: manual)
            assertEqual(laggingRes.status, .available, "macOS keeps offering the staged update when the source shows \(laggingTag)")
            assertEqual(laggingRes.staged?.version ?? "", "1.0.8", "macOS never swaps a staged update for \(laggingTag)")
            assertEqual(laggingUpdater.stagedUpdate?.version ?? "", "1.0.8", "macOS still holds the newest update")
            assertTrue(!laggingAssetFetched, "macOS does not download \(laggingTag) over a newer staged update")
            assertTrue(!stagedPath.isEmpty && FileManager.default.fileExists(atPath: stagedPath), "macOS keeps the staged files")
            laggingUpdater.shutdown()
        }

        for (target, backTag, manual) in [(targetApp, "v1.0.6", false), (targetApp, "v1.0.6", true), (readOnlyTarget, "v1.0.7", false), (readOnlyTarget, "v1.0.7", true)] {
            let name = "case-withdrawn-\(backTag)-\(manual)"
            var githubTag = "v1.0.8"
            var githubNotModified = false
            let withdrawnUpdater = GitHubUpdater(
                currentVersion: "1.0.6",
                updatesRootOverride: updatesRoot.appendingPathComponent(name, isDirectory: true),
                targetBundleOverride: target,
                mockTransport: { req in
                    let abs = req.url?.absoluteString ?? ""
                    if abs == GitHubUpdater.latestReleaseAPIURL.absoluteString {
                        if githubNotModified {
                            return MacFetchResult(statusCode: 304)
                        }
                        let payload = String(data: validGiteaPayload, encoding: .utf8)!
                            .replacingOccurrences(of: "https://git.jewguard.dev/admin/cinejoy/", with: "https://github.com/jewguard/cinejoy/")
                            .replacingOccurrences(of: "v1.0.8", with: githubTag)
                        return MacFetchResult(statusCode: 200, data: payload.data(using: .utf8)!)
                    }
                    let same = abs
                        .replacingOccurrences(of: "https://github.com/jewguard/cinejoy/", with: "https://git.jewguard.dev/admin/cinejoy/")
                        .replacingOccurrences(of: "v1.0.7", with: "v1.0.8")
                        .replacingOccurrences(of: "v1.0.9", with: "v1.0.8")
                    if same == mirrorSumsURL {
                        return MacFetchResult(statusCode: 200, data: validSumsData)
                    }
                    if same == mirrorSigURL {
                        return MacFetchResult(statusCode: 200, data: validSigData)
                    }
                    if same == mirrorAssetURL {
                        return MacFetchResult(statusCode: 200, data: archiveData)
                    }
                    return nil
                }
            )
            withdrawnUpdater.sumsPublicKeyOverride = testPublicKey
            assertEqual(runMacCheck(withdrawnUpdater, manual: false).staged?.version ?? "", "1.0.8", "macOS \(name) gets the release first")
            withdrawnUpdater.armDeferredApply()
            assertEqual(withdrawnUpdater.isDeferredApplyArmed, target == targetApp, "macOS \(name) installs when the app closes")
            githubTag = backTag
            let backRes = runMacCheck(withdrawnUpdater, manual: manual)
            let kept = backTag == "v1.0.7" ? "1.0.7" : ""
            assertEqual(withdrawnUpdater.stagedUpdate?.version ?? "", kept, "macOS \(name) lets go of a release GitHub took back")
            assertEqual(withdrawnUpdater.nothingIsReady(backRes), kept.isEmpty, "macOS \(name) tells the window whether something is still ready")
            assertTrue(!withdrawnUpdater.isDeferredApplyArmed, "macOS \(name) no longer installs it when the app closes")
            assertEqual(backRes.status, kept.isEmpty ? .upToDate : .available, "macOS \(name) answers with what GitHub offers now")
            githubNotModified = true
            _ = runMacCheck(withdrawnUpdater, manual: false)
            assertEqual(withdrawnUpdater.stagedUpdate?.version ?? "", kept, "macOS \(name) does not bring it back")
            if target == targetApp {
                githubNotModified = false
                githubTag = "v1.0.8"
                assertEqual(runMacCheck(withdrawnUpdater, manual: false).status, .available, "macOS \(name) takes it when it returns")
                githubTag = "v1.0.9"
                let brokenRes = runMacCheck(withdrawnUpdater, manual: false)
                assertEqual(brokenRes.status, .error, "macOS \(name) refuses a build with another version inside")
                assertTrue(withdrawnUpdater.nothingIsReady(brokenRes), "macOS \(name) does not leave a dead Restart button")
            }
            withdrawnUpdater.shutdown()
        }

        let unsignedGithubPayload = String(data: unsignedGiteaPayload, encoding: .utf8)!
            .replacingOccurrences(of: "https://git.jewguard.dev/admin/cinejoy/", with: "https://github.com/jewguard/cinejoy/")
            .data(using: .utf8)!
        let currentGiteaPayload = String(data: validGiteaPayload, encoding: .utf8)!.replacingOccurrences(of: "v1.0.8", with: "v1.0.7").data(using: .utf8)!
        for (mirrorPayload, expected) in [(currentGiteaPayload, MacUpdateCheckStatus.error), (validGiteaPayload, MacUpdateCheckStatus.available)] {
            let hiddenUpdater = GitHubUpdater(
                currentVersion: "1.0.7",
                updatesRootOverride: updatesRoot.appendingPathComponent("case-hidden-\(expected)", isDirectory: true),
                targetBundleOverride: targetApp,
                mockTransport: { req in
                    let abs = req.url?.absoluteString ?? ""
                    if abs == GitHubUpdater.latestReleaseAPIURL.absoluteString {
                        return MacFetchResult(statusCode: 200, data: unsignedGithubPayload)
                    }
                    if abs == GitHubUpdater.latestGiteaReleaseAPIURL.absoluteString {
                        return MacFetchResult(statusCode: 200, data: mirrorPayload)
                    }
                    if abs == mirrorSumsURL {
                        return MacFetchResult(statusCode: 200, data: validSumsData)
                    }
                    if abs == mirrorSigURL {
                        return MacFetchResult(statusCode: 200, data: validSigData)
                    }
                    if abs == mirrorAssetURL {
                        return MacFetchResult(statusCode: 200, data: archiveData)
                    }
                    return nil
                }
            )
            hiddenUpdater.sumsPublicKeyOverride = testPublicKey
            let hiddenRes = runMacCheck(hiddenUpdater)
            assertEqual(hiddenRes.status, expected, "macOS never says up to date after an unsigned GitHub release")
            if expected == .error {
                assertEqual(hiddenRes.message ?? "", "Update verification failed.", "macOS says the GitHub release failed verification")
                assertEqual(hiddenRes.source, .github, "macOS names the source that failed")
            }
            hiddenUpdater.shutdown()
        }

        guard let vectorSigBytes = Data(base64Encoded: vectorSig), let vectorPubBytes = Data(base64Encoded: vectorPub) else {
            fatalError("vector")
        }
        var brokenSigs: [(String, Data)] = [
            ("trailing byte", vectorSigBytes + Data([0])),
            ("cut", vectorSigBytes.dropLast()),
            ("raw form", (try! P256.Signing.ECDSASignature(derRepresentation: vectorSigBytes)).rawRepresentation),
            ("zero numbers", Data([0x30, 0x06, 0x02, 0x01, 0x00, 0x02, 0x01, 0x00])),
            ("twice", vectorSigBytes + vectorSigBytes)
        ]
        for index in 0..<vectorSigBytes.count {
            var flipped = vectorSigBytes
            flipped[flipped.startIndex + index] ^= 0x01
            brokenSigs.append(("flipped \(index)", flipped))
        }
        for (name, sig) in brokenSigs {
            assertTrue(!GitHubUpdater.verifySumsSignature(sumsData: vectorData, signatureText: sig.base64EncodedString(), publicKeyBase64: vectorPub), "macOS refuses a \(name) signature")
        }
        assertTrue(!GitHubUpdater.verifySumsSignature(sumsData: vectorData + Data([0x0A]), signatureText: vectorSig, publicKeyBase64: vectorPub), "macOS refuses sums with an extra line end")
        assertTrue(!GitHubUpdater.verifySumsSignature(sumsData: vectorData, signatureText: vectorSig, publicKeyBase64: vectorPubBytes.dropLast().base64EncodedString()), "macOS refuses a cut key")

        let downgradePayload = """
        {"tag_name":"v1.0.2","draft":false,"prerelease":false,"body":"","assets":[]}
        """.data(using: .utf8)!
        let downgradeUpdater = GitHubUpdater(
            currentVersion: "1.0.7",
            updatesRootOverride: updatesRoot.appendingPathComponent("case-downgrade", isDirectory: true),
            targetBundleOverride: targetApp,
            mockTransport: { req in
                let abs = req.url?.absoluteString ?? ""
                if abs == GitHubUpdater.latestReleaseAPIURL.absoluteString {
                    return MacFetchResult(statusCode: 404)
                }
                if abs == GitHubUpdater.latestGiteaReleaseAPIURL.absoluteString {
                    return MacFetchResult(statusCode: 200, data: downgradePayload)
                }
                return nil
            }
        )
        let downRes = runMacCheck(downgradeUpdater)
        assertEqual(downRes.status, .upToDate, "macOS Gitea downgrade tag rejected")
        assertTrue(downRes.staged == nil, "macOS Gitea downgrade stages nothing")
        downgradeUpdater.shutdown()

        let macSanitizedRange = AdBlockerRules.sanitizeMediaHeaders(["range": "bytes=0-2047", "Cookie": "a=b"])
        assertEqual(macSanitizedRange["Range"], "bytes=0-2047", "macOS sanitizeMediaHeaders preserves Range header")
        assertTrue(macSanitizedRange["Cookie"] == nil, "macOS sanitizeMediaHeaders strips Cookie header")
        assertTrue(DesktopWebScripts.documentStartSource.contains("seenKeys"), "macOS subtitle pruner deduplicates without dropping non-English tracks")
        assertTrue(!DesktopWebScripts.documentStartSource.contains("syncTimedOut"), "macOS script omits dead syncTimedOut branch")
        assertTrue(DesktopWebScripts.documentStartSource.contains("pictureInPictureEnabled"), "macOS documentStartSource polyfills pictureInPictureEnabled")
        assertTrue(DesktopWebScripts.documentStartSource.contains("pictureInPictureElement"), "macOS documentStartSource polyfills pictureInPictureElement")
        assertTrue(DesktopWebScripts.documentStartSource.contains("exitPictureInPicture"), "macOS documentStartSource polyfills exitPictureInPicture")
        assertTrue(DesktopWebScripts.documentStartSource.contains("webkitSetPresentationMode"), "macOS documentStartSource bridges requestPictureInPicture to webkitSetPresentationMode")
        assertTrue(DesktopWebScripts.documentStartSource.contains("_cjPipHandled"), "macOS documentStartSource guards PiP click fallback against double-toggle")
        assertTrue(DesktopWebScripts.documentStartSource.contains("mayTogglePip"), "macOS PiP needs a playing video")
        assertTrue(DesktopWebScripts.documentStartSource.contains("addTextTrack"), "macOS PiP window gets the page subtitles")

        if let macRuleJSON = AdBlockerRules.buildContentRuleListJSON(),
           let macRuleData = macRuleJSON.data(using: .utf8),
           let macRuleObjects = (try? JSONSerialization.jsonObject(with: macRuleData)) as? [[String: Any]] {
            let macHasPipe = macRuleObjects.contains { rule in
                let trigger = rule["trigger"] as? [String: Any]
                return (trigger?["url-filter"] as? String)?.contains("|") == true
            }
            assertTrue(!macHasPipe, "macOS content rule list contains zero pipe alternations")
            if let store = WKContentRuleListStore.default() {
                var compileDone = false
                var compiledList: WKContentRuleList?
                var compileErr: Error?
                let testRuleId = "cinejoy_macos_test_rules_\(UUID().uuidString)"
                store.compileContentRuleList(forIdentifier: testRuleId, encodedContentRuleList: macRuleJSON) { list, err in
                    compiledList = list
                    compileErr = err
                    compileDone = true
                }
                let deadline = Date().addingTimeInterval(10.0)
                while !compileDone && Date() < deadline {
                    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
                }
                store.removeContentRuleList(forIdentifier: testRuleId) { _ in }
                assertTrue(compileDone && compileErr == nil && compiledList != nil, "macOS WKContentRuleListStore compiles rule list cleanly")
            } else {
                assertTrue(false, "macOS WKContentRuleListStore.default() available")
            }
        } else {
            assertTrue(false, "macOS content rule list JSON parses for WKContentRuleListStore check")
        }

        func runHelperFlow(relaunch: Bool = true, lock: Bool = true, valid: [Bool] = [true, true], parentGone: Bool = true, installCode: Int32 = 0, targetOk: Bool = true) -> (Int32, Bool, Bool) {
            var checks = valid
            var installed = false
            var relaunched = false
            let code = AppApplyHelperFlow.run(
                relaunch: relaunch,
                lock: { lock },
                pathsValid: { checks.isEmpty ? false : checks.removeFirst() },
                waitForParent: { parentGone },
                install: {
                    installed = true
                    return installCode
                },
                targetRelaunchable: { targetOk },
                relaunchTarget: { relaunched = true }
            )
            return (code, installed, relaunched)
        }
        let helperOk = runHelperFlow()
        assertTrue(helperOk.0 == 0 && helperOk.1 && helperOk.2, "a good update installs and reopens")
        let helperBadFirst = runHelperFlow(valid: [false, true])
        assertTrue(helperBadFirst.0 == 1 && !helperBadFirst.1 && helperBadFirst.2, "a failed check before the app quits still reopens the old app")
        let helperBadSecond = runHelperFlow(valid: [true, false])
        assertTrue(helperBadSecond.0 == 1 && !helperBadSecond.1 && helperBadSecond.2, "a failed check after the app quits still reopens the old app")
        let helperCopyFailed = runHelperFlow(installCode: 2)
        assertTrue(helperCopyFailed.0 == 2 && helperCopyFailed.2, "a failed copy reopens the old app")
        let helperParentStuck = runHelperFlow(parentGone: false)
        assertTrue(helperParentStuck.0 == 2 && !helperParentStuck.1 && !helperParentStuck.2, "an app that did not quit is not opened twice")
        let helperLocked = runHelperFlow(lock: false)
        assertTrue(helperLocked.0 == 1 && !helperLocked.1 && !helperLocked.2, "a second helper leaves the running one alone")
        let helperNoRelaunch = runHelperFlow(relaunch: false, valid: [false])
        assertTrue(helperNoRelaunch.0 == 1 && !helperNoRelaunch.2, "no reopen when not asked")
        let helperBrokenTarget = runHelperFlow(valid: [false], targetOk: false)
        assertTrue(!helperBrokenTarget.2, "a target that is not the app is never opened")

        assertTrue(StartupPolicy.keepSplash(pageCommitted: false, errorVisible: false), "the splash stays while the page has not arrived")
        assertTrue(!StartupPolicy.keepSplash(pageCommitted: true, errorVisible: false), "the splash leaves once the page arrives")
        assertTrue(!StartupPolicy.keepSplash(pageCommitted: false, errorVisible: true), "the splash leaves for an error")
        for page in ["https://cinejoy.pk", "https://cinejoy.pk/", "https://www.cinejoy.pk/?a=1"] {
            assertTrue(!StartupPolicy.offersHome(failedURL: URL(string: page)), "the home page only offers Retry")
        }
        assertTrue(!StartupPolicy.offersHome(failedURL: nil), "no page means home")
        assertTrue(PageDownloads.isFile(URL(string: "blob:https://cinejoy.pk/1-2"), asksToDownload: true), "a file the site made can be saved")
        assertTrue(!PageDownloads.isFile(URL(string: "blob:https://cinejoy.pk/1-2"), asksToDownload: false), "only a download link saves a file")
        assertTrue(!PageDownloads.isFile(URL(string: "blob:https://example.com/1-2"), asksToDownload: true), "other sites can not offer files")
        assertTrue(!PageDownloads.isFile(URL(string: "https://cinejoy.pk/a.zip"), asksToDownload: true), "only files made on the page")
        assertEqual(PageDownloads.fileName("my lists.json"), "my lists.json", "a normal name stays")
        assertEqual(PageDownloads.fileName("../a:b/c.json"), "_a_b_c.json", "a name can not point to another folder")
        assertEqual(PageDownloads.fileName(" . "), "cinejoy", "an empty name gets one")
        for page in ["https://cinejoy.pk/movie/1", "https://cinejoy.pk/watch/tv/1/1/1"] {
            assertTrue(StartupPolicy.offersHome(failedURL: URL(string: page)), "a page that keeps failing has a way home")
        }
        assertTrue(StartupPolicy.retryOnNetworkReturn(wasLost: true, errorVisible: true, errorFromNetwork: true), "the page reloads when the network is back")
        assertTrue(!StartupPolicy.retryOnNetworkReturn(wasLost: false, errorVisible: true, errorFromNetwork: true), "a steady network does not reload")
        assertTrue(!StartupPolicy.retryOnNetworkReturn(wasLost: true, errorVisible: false, errorFromNetwork: true), "a working page is never reloaded")
        assertTrue(!StartupPolicy.retryOnNetworkReturn(wasLost: true, errorVisible: true, errorFromNetwork: false), "a crashed page is not reloaded by the network")
        assertTrue(!PlaybackRetryRule.madeProgress(position: 61, from: 60), "failing at the same spot is not progress")
        assertTrue(PlaybackRetryRule.madeProgress(position: 90, from: 60), "playing on is progress")
        assertTrue(PlaybackRetryRule.resumesAfterCall(pausedSeconds: nil) && PlaybackRetryRule.resumesAfterCall(pausedSeconds: 0.2), "a video the call paused plays again")
        assertTrue(!PlaybackRetryRule.resumesAfterCall(pausedSeconds: 30), "a video you paused stays paused after a call")
        assertTrue(!PlaybackRetryRule.madeProgress(position: .nan, from: 0), "unknown position is not progress")
        assertTrue(StartupPolicy.maySuspendMedia(isIdle: true, smallWindowOpen: false, fullScreen: false), "a hidden window with nothing playing saves power")
        assertTrue(StartupPolicy.maySuspendMedia(isIdle: true, smallWindowOpen: nil, fullScreen: false), "a page that does not answer still saves power")
        assertTrue(!StartupPolicy.maySuspendMedia(isIdle: false, smallWindowOpen: false, fullScreen: false), "a playing video is never held")
        assertTrue(!StartupPolicy.maySuspendMedia(isIdle: true, smallWindowOpen: true, fullScreen: false), "a video paused in the small window can play again")
        assertTrue(!StartupPolicy.maySuspendMedia(isIdle: true, smallWindowOpen: false, fullScreen: true), "a video paused in full screen can play again")
        assertTrue(StartupPolicy.smallWindowOpenJS.contains("picture-in-picture"), "the page is asked about the small window")
        let preferences = WKPreferences()
        assertTrue(preferences.value(forKey: "allowsPictureInPictureMediaPlayback") as? Bool == false, "the Mac web view starts with the small window off")
        StartupPolicy.allowSmallWindow(in: preferences)
        assertTrue(preferences.value(forKey: "allowsPictureInPictureMediaPlayback") as? Bool == true, "the Mac app turns the small window on")
        StartupPolicy.allowSmallWindow(in: NSObject())
        let listId = AdBlockerRules.ruleListIdentifier()
        assertTrue(listId.hasPrefix(AdBlockerRules.ruleListPrefix) && listId == AdBlockerRules.ruleListIdentifier(), "the block list name is stable")
        assertEqual(AdBlockerRules.staleRuleListIdentifiers(["cinejoy-adblock-rules-v3", "cinejoy-adblock-rules-v4", listId, "other"], current: listId), ["cinejoy-adblock-rules-v3", "cinejoy-adblock-rules-v4"], "old block lists are cleaned up")

        testClosingAWindowAnswersThePage()

        print("ALL MACOS SWIFT TESTS PASSED")
    }
}
