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

@main
enum IOSTestRunner {
    static func main() throws {
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "about:blank"), isMainFrame: true), "about:blank allowed")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "about:srcdoc"), isMainFrame: true), "about:srcdoc main frame rejected")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "about:srcdoc"), isMainFrame: false), "about:srcdoc subframe allowed")
        assertTrue(AdBlockerRules.isCineJoyHttpsURL(URL(string: "https://cinejoy.pk/")), "cinejoy https valid")
        assertTrue(!AdBlockerRules.isCineJoyHttpsURL(URL(string: "https://user@cinejoy.pk/")), "userinfo rejected")

        assertTrue(GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "https://api.github.com/repos/jewguard/cinejoy/releases/latest")!), "api.github.com allowed")
        assertTrue(GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "https://github.com/jewguard/cinejoy/releases/latest")!), "github.com allowed")
        assertTrue(!GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "http://api.github.com/test")!), "http rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "https://evil.example/test")!), "evil host rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "https://evil@api.github.com/test")!), "userinfo rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "https://api.github.com:8443/test")!), "non-443 port rejected")
        assertTrue(GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "https://api.github.com:443/test")!), "explicit 443 port allowed")
        assertTrue(GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/tag/v1.0.9")!), "iOS release tag page allowed")
        assertTrue(GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/latest")!), "iOS release latest page allowed")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "http://github.com/jewguard/cinejoy/releases/latest")!), "http release page rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com/evil/cinejoy/releases/latest")!), "wrong repo release page rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://user@github.com/jewguard/cinejoy/releases/latest")!), "userinfo release page rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com:8443/jewguard/cinejoy/releases/latest")!), "non-443 release page rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/../evil")!), "dotdot release page rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/latest%0a")!), "control char release page rejected")

        assertTrue(GitHubUpdateNotifier.isNewer(tag: "v1.0.8", than: "1.0.7"), "v1.0.8 > 1.0.7")
        assertTrue(!GitHubUpdateNotifier.isNewer(tag: "v1.0.7", than: "1.0.7"), "same version not newer")
        assertTrue(!GitHubUpdateNotifier.isNewer(tag: "v1.0.8-beta", than: "1.0.7"), "prerelease rejected")
        assertTrue(GitHubUpdateNotifier.periodicCheckIntervalSeconds == 1200.0, "iOS repeats every 20 min")
        assertTrue(GitHubUpdateNotifier.initialCheckDelaySeconds < 10.0, "iOS initial check delay bounded")

        let suiteName = "pk.cinejoy.ios.test.\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let notifier = GitHubUpdateNotifier(currentVersion: "1.0.7", defaults: testDefaults)
        assertTrue(notifier.storedEtagIfValid() == nil, "no initial ETag")
        notifier.saveEtag("\"abc123\"")
        assertEqual(notifier.storedEtagIfValid(), "\"abc123\"", "ETag persisted for matching version")
        assertEqual(notifier.activeEtagForRequest(), "\"abc123\"", "active ETag falls back to persisted ETag")
        notifier.setSessionEtag("\"sess456\"")
        assertEqual(notifier.activeEtagForRequest(), "\"sess456\"", "in-memory session ETag overrides persisted ETag")
        let upgradedNotifier = GitHubUpdateNotifier(currentVersion: "1.0.8", defaults: testDefaults)
        assertTrue(upgradedNotifier.storedEtagIfValid() == nil, "ETag invalidated on version change")
        notifier.cancel()

        CrashGuard.saveLastURL("https://cinejoy.pk/watch/42", defaults: testDefaults)
        assertEqual(CrashGuard.consumeRecoveryURL(defaults: testDefaults).absoluteString, "https://cinejoy.pk/watch/42", "recovery URL consumed first time")
        assertEqual(CrashGuard.consumeRecoveryURL(defaults: testDefaults), CrashGuard.homeURL, "recovery URL consumed one-shot")
        CrashGuard.saveLastURL("https://cinejoy.pk/watch/77", defaults: testDefaults)
        CrashGuard.clearRecoveryURL(defaults: testDefaults)
        assertEqual(CrashGuard.consumeRecoveryURL(defaults: testDefaults), CrashGuard.homeURL, "clearRecoveryURL resets to homeURL")

        let cl = GitHubUpdateNotifier.parseShortChangelog("### Added\n- Fast splash\n### Fixed\n- Audio session timing\n### Removed\n- Polling timer\n")
        assertEqual(cl.added, ["Fast splash"], "iOS changelog added")
        assertEqual(cl.fixed, ["Audio session timing"], "iOS changelog fixed")
        assertEqual(cl.removed, ["Polling timer"], "iOS changelog removed")

        let xssNotice = IOSUpdateNotice(
            version: "1.0.9",
            releaseURL: GitHubUpdateNotifier.fallbackReleasesPageURL,
            added: ["<script>alert(1)&</script>"],
            fixed: ["Line\u{2028}Sep\u{2029}End"],
            removed: []
        )
        let xssJson = xssNotice.toBannerJSON() ?? ""
        assertTrue(xssJson.contains("\\u003cscript\\u003e"), "iOS banner JSON escapes < and >")
        assertTrue(xssJson.contains("\\u0026"), "iOS banner JSON escapes &")
        assertTrue(xssJson.contains("\\u2028") && xssJson.contains("\\u2029"), "iOS banner JSON escapes U+2028 and U+2029")
        assertTrue(!xssJson.contains("<") && !xssJson.contains(">") && !xssJson.contains("&"), "iOS banner JSON contains no raw < > &")
        assertTrue(!xssJson.contains("\u{2028}") && !xssJson.contains("\u{2029}"), "iOS banner JSON contains no raw line/paragraph separators")

        let origHTTPS = URL(string: "https://cdn.example.com/hls/master.m3u8?token=abc")!
        let wrappedHTTPS = ResilientMediaLoader.resilientURL(from: origHTTPS)
        assertTrue(wrappedHTTPS.scheme == ResilientMediaLoader.resilientHTTPS, "https scheme rewritten")
        assertEqual(ResilientMediaLoader.originalURL(from: wrappedHTTPS), origHTTPS, "https scheme roundtrip")
        let origHTTP = URL(string: "http://cdn.example.com/seg.ts")!
        assertEqual(ResilientMediaLoader.resilientURL(from: origHTTP).scheme, "http", "plain http not rewritten to custom scheme")

        let iosDocStart = CineJoyWebScripts.documentStartSource
        let iosDocEnd = CineJoyWebScripts.documentEndSource
        assertTrue(iosDocStart.contains("https://subs2.wing.st"), "iOS subs2 preconnect present")
        assertTrue(iosDocStart.contains("https://recaps.wing.st"), "iOS recaps preconnect present")
        assertTrue(iosDocStart.contains("https://subs2.wing.st/sub/"), "iOS subs2 subtitle retry present")
        assertTrue(iosDocStart.contains(".login-panel"), "iOS .login-panel notice mount present")
        assertTrue(iosDocStart.contains("webkitCurrentPlaybackTargetIsWireless"), "iOS AirPlay release guard present")
        assertTrue(iosDocEnd.contains("preferStorage"), "iOS storage zoom precedence present")
        assertTrue(iosDocEnd.contains("Storage.prototype.setItem"), "iOS same-tab setItem hook present")
        assertTrue(iosDocEnd.contains("vid.style.objectFit"), "iOS inline objectFit read present")
        assertTrue(iosDocEnd.contains("attributeFilter: [\"class\", \"style\"]"), "iOS style mutation observer present")
        assertTrue(iosDocEnd.contains(".settings-popover"), "iOS .settings-popover HUD dialog guard present")
        assertTrue(iosDocEnd.contains("webkitpresentationmodechanged"), "iOS PiP listener present")
        assertTrue(iosDocEnd.contains("webExternalPlaybackChanged"), "iOS AirPlay/PiP bridge message present")
        assertTrue(iosDocEnd.contains("data-layout"), "iOS update banner data-layout present")
        assertTrue(iosDocEnd.contains("\"compact\""), "iOS watch compact banner layout present")
        assertTrue(iosDocEnd.contains("cinejoy-app-updates"), "iOS app updates settings card present")
        assertTrue(iosDocEnd.contains("cinejoy-settings-tab-updates"), "iOS updates settings nav tab present")
        assertTrue(iosDocEnd.contains("cinejoy_auto_update"), "iOS auto update storage key present")
        assertTrue(iosDocEnd.contains("setAutoUpdateEnabled"), "iOS auto update bridge message present")
        assertTrue(iosDocEnd.contains("__cinejoySyncNativeAutoUpdate"), "iOS native auto update sync present")
        assertTrue(iosDocEnd.contains("data-cj-nav-bound"), "iOS settings nav delegation guard present")
        assertTrue(iosDocEnd.contains("is-active"), "iOS settings tab active class handling present")
        assertTrue(iosDocEnd.contains("location.pathname === \"/settings\""), "iOS exact settings route match present")
        assertTrue(!iosDocEnd.contains("location.pathname.indexOf(\"/settings\")"), "iOS settings prefix match removed")
        assertTrue(iosDocEnd.contains("ev.key === \"cinejoy_auto_update\""), "iOS auto update storage listener present")
        assertTrue(!iosDocEnd.contains("location.pathname !== \"/\""), "iOS update banner not restricted to home route")

        assertTrue(ResilientMediaLoader.looksLikeM3U8Playlist("\u{23}EXTM3U\n\u{23}EXT-X-VERSION:3".data(using: .utf8)!), "detects #EXTM3U")
        assertTrue(!ResilientMediaLoader.looksLikeM3U8Playlist(Data([0x47, 0x40, 0x11, 0x10, 0x00, 0x47, 0x00, 0x00])), "ignores TS packet")
        assertEqual(ResilientMediaLoader.extractTotalLength(contentRange: "bytes 0-1023/65536", expectedContentLength: 1024, fallbackCount: 0), 65536, "parses Content-Range total")
        assertTrue(ResilientMediaLoader.maxManifestBytes == 4 * 1024 * 1024, "manifest cap set to 4 MB")

        let baseM3U8 = URL(string: "https://cdn.example.com/stream/playlist.m3u8")!
        let samplePlaylist = "\u{23}EXTM3U\n\u{23}EXT-X-KEY:METHOD=AES-128,URI=\"keys/k1.key\"\nseg001.ts\n"
        let rewritten = ResilientMediaLoader.rewritePlaylist(samplePlaylist, baseURL: baseM3U8)
        assertTrue(rewritten.contains("URI=\"cinejoy-resilient-https://cdn.example.com/stream/keys/k1.key\""), "rewrites URI attribute")
        assertTrue(rewritten.contains("cinejoy-resilient-https://cdn.example.com/stream/seg001.ts"), "rewrites relative segment URL")

        let probeSlice = ResilientMediaLoader.sliceForRangeDelivery(
            chunkCount: 16384,
            remainingToSkip: 0,
            remainingToDeliver: 2
        )
        assertEqual(probeSlice.sliceStart, 0, "probe slice starts at 0")
        assertEqual(probeSlice.sliceEnd, 2, "probe slice caps at 2 bytes")
        assertEqual(probeSlice.nextDeliver ?? -1, 0, "probe remaining delivery exhausted")
        assertTrue(probeSlice.reachedLimit, "probe marks reachedLimit immediately")

        let skipSlice1 = ResilientMediaLoader.sliceForRangeDelivery(
            chunkCount: 8,
            remainingToSkip: 10,
            remainingToDeliver: 4
        )
        assertEqual(skipSlice1.sliceStart, 0, "full skip chunk starts at 0")
        assertEqual(skipSlice1.sliceEnd, 0, "full skip chunk delivers nothing")
        assertEqual(skipSlice1.nextSkip, 2, "2 bytes left to skip")
        assertTrue(!skipSlice1.reachedLimit, "not done while skipping")

        let skipSlice2 = ResilientMediaLoader.sliceForRangeDelivery(
            chunkCount: 8,
            remainingToSkip: skipSlice1.nextSkip,
            remainingToDeliver: skipSlice1.nextDeliver
        )
        assertEqual(skipSlice2.sliceStart, 2, "resumes at offset 2")
        assertEqual(skipSlice2.sliceEnd, 6, "ends at offset 6")
        assertEqual(skipSlice2.nextDeliver ?? -1, 0, "exact range delivered")
        assertTrue(skipSlice2.reachedLimit, "marks reachedLimit on partial overlap")

        assertTrue(
            ResilientMediaLoader.isRangeLimitCompletion(completedByRangeLimit: true, requestCancelled: false),
            "bounded range task cancel completes loading cleanly"
        )
        assertTrue(
            !ResilientMediaLoader.isRangeLimitCompletion(completedByRangeLimit: true, requestCancelled: true),
            "cancelled AVAssetResourceLoadingRequest still fails as cancelled"
        )
        assertTrue(
            !ResilientMediaLoader.isRangeLimitCompletion(completedByRangeLimit: false, requestCancelled: false),
            "non-range task without limit flag does not short-circuit"
        )

        let extlessPlaylistURL = URL(string: "https://cdn.example.com/stream/master")!
        assertTrue(
            ResilientMediaLoader.shouldRefetchManifestWithoutRange(
                statusCode: 206,
                mimeType: "application/vnd.apple.mpegurl",
                resolvedURL: extlessPlaylistURL,
                sentRangeHeader: true,
                forceFullManifest: false
            ),
            "extensionless 206 mpegurl triggers full refetch"
        )
        assertTrue(
            !ResilientMediaLoader.shouldRefetchManifestWithoutRange(
                statusCode: 200,
                mimeType: "application/vnd.apple.mpegurl",
                resolvedURL: extlessPlaylistURL,
                sentRangeHeader: true,
                forceFullManifest: false
            ),
            "200 mpegurl does not trigger refetch"
        )
        assertTrue(
            !ResilientMediaLoader.shouldRefetchManifestWithoutRange(
                statusCode: 206,
                mimeType: "video/mp4",
                resolvedURL: extlessPlaylistURL,
                sentRangeHeader: true,
                forceFullManifest: false
            ),
            "206 video/mp4 does not trigger manifest refetch"
        )
        assertTrue(
            !ResilientMediaLoader.shouldRefetchManifestWithoutRange(
                statusCode: 206,
                mimeType: "application/vnd.apple.mpegurl",
                resolvedURL: extlessPlaylistURL,
                sentRangeHeader: true,
                forceFullManifest: true
            ),
            "already forced full manifest does not loop refetch"
        )

        let loader = ResilientMediaLoader()
        loader.invalidate()

        print("ALL IOS SWIFT TESTS PASSED")
    }
}
