import Foundation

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

func createMockAppBundle(at appURL: URL, bundleId: String, includeExecutable: Bool = false) throws {
    let fm = FileManager.default
    let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
    try fm.createDirectory(at: contentsURL, withIntermediateDirectories: true)
    let plist: [String: Any] = ["CFBundleIdentifier": bundleId]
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
        assertTrue(AdBlockerRules.isAllowedServiceHost("a.wing.st"), "all non-empty hosts unblocked")
        assertTrue(!AdBlockerRules.isAllowedServiceHost(""), "empty host rejected")
        assertTrue(!AdBlockerRules.isBlocked(URL(string: "https://a.wing.st/ad.js")), "domains unblocked")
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
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "https://cdn.example/embed"), isMainFrame: false), "external subframe HTTPS nav allowed")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://127.0.0.1/"), isMainFrame: false), "loopback IPv4 subframe rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://[::1]/"), isMainFrame: false), "loopback IPv6 subframe rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://[fc00::1]/"), isMainFrame: true), "ULA IPv6 nav rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://[fe80::1]/"), isMainFrame: true), "link-local IPv6 nav rejected")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "https://subs2.wing.st/subtitles"), isMainFrame: false), "subs2 subtitle subframe allowed")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "http://cdn.example/frame"), isMainFrame: false), "http subframe rejected")

        assertTrue(AdBlockerRules.buildContentRuleListJSON() == nil, "content rule list disabled when domains unblocked")

        assertTrue(GitHubUpdater.isNewerVersion(tag: "v1.0.4", currentVersion: "1.0.3"), "v1.0.4 > 1.0.3")
        assertTrue(GitHubUpdater.isNewerVersion(tag: "  v1.0.4\n", currentVersion: "1.0.3"), "trimmed v1.0.4 > 1.0.3")
        assertEqual(MacUpdateCheckStatus.downloading.rawValue, "downloading", "downloading status wire value")
        assertTrue(!GitHubUpdater.isNewerVersion(tag: "v1.0.3", currentVersion: "1.0.3"), "v1.0.3 not > 1.0.3")
        assertTrue(!GitHubUpdater.isNewerVersion(tag: "v1.0.4-rc1", currentVersion: "1.0.3"), "prerelease tag rejected")
        assertTrue(!GitHubUpdater.isNewerVersion(tag: "1.0.4", currentVersion: "1.0.3"), "missing v prefix rejected")

        assertTrue(GitHubUpdater.shouldStageUpdate(tag: "v1.0.4", currentVersion: "1.0.3", alreadyStagedVersion: nil), "fresh newer tag stages")
        assertTrue(GitHubUpdater.shouldStageUpdate(tag: "v1.0.5", currentVersion: "1.0.3", alreadyStagedVersion: "1.0.4"), "newer than staged tag stages")
        assertTrue(!GitHubUpdater.shouldStageUpdate(tag: "v1.0.4", currentVersion: "1.0.3", alreadyStagedVersion: "1.0.4"), "same staged version is not re-staged")
        assertTrue(!GitHubUpdater.shouldStageUpdate(tag: "v1.0.4", currentVersion: "1.0.4", alreadyStagedVersion: nil), "current version never stages")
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

        let docStart = DesktopWebScripts.documentStartSource
        let docEnd = DesktopWebScripts.documentEndSource
        assertTrue(docStart.contains("https://subs2.wing.st"), "macOS subs2 preconnect present")
        assertTrue(docStart.contains("dns-prefetch"), "macOS dns-prefetch present")
        assertTrue(docStart.contains("__cinejoyEnsureWatchPreconnects"), "macOS deferred watch preconnect present")
        assertTrue(docStart.contains("__cinejoyPruneSubtitleTracks"), "macOS subtitle track pruning present")
        assertTrue(docStart.contains("__cinejoyAttachVideoStallRecovery"), "macOS stall recovery present")
        assertTrue(docStart.contains("navigator.serviceWorker"), "macOS serviceWorker deferral present")
        assertTrue(docStart.contains("pointerover"), "macOS hover/focus watch preconnect trigger present")
        assertTrue(docStart.contains("__cjTrackHooked"), "macOS track mutation hook present")
        assertTrue(docEnd.contains("100vw"), "macOS viewport fallback present")
        assertTrue(docStart.contains("innerText"), "macOS blank check innerText present")
        assertTrue(docStart.contains("cinejoy-"), "macOS blank check cinejoy filter present")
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
        assertTrue(docEnd.contains("Storage.prototype.setItem"), "macOS same-tab setItem hook present")
        assertTrue(docEnd.contains("vid.style.objectFit"), "macOS inline objectFit read present")
        assertTrue(docEnd.contains("attributeFilter: [\"class\", \"style\"]"), "macOS style mutation observer present")
        assertTrue(docEnd.contains("data-layout"), "macOS update banner data-layout present")
        assertTrue(docEnd.contains("\"compact\""), "macOS watch compact banner layout present")
        assertTrue(docEnd.contains("cinejoy-app-updates"), "macOS app updates settings card present")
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
        assertEqual(GitHubUpdater.classifyHTTPMetadataStatus(403), .rateLimited, "403 HTTP status classifies as rateLimited")
        assertEqual(GitHubUpdater.classifyHTTPMetadataStatus(429), .rateLimited, "429 HTTP status classifies as rateLimited")
        assertEqual(GitHubUpdater.classifyHTTPMetadataStatus(304), .upToDate, "304 HTTP status classifies as upToDate")
        assertTrue(GitHubUpdater.classifyHTTPMetadataStatus(200) == nil, "200 HTTP status continues metadata parsing")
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

        print("ALL MACOS SWIFT TESTS PASSED")
    }
}
