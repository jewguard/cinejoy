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
        assertTrue(AdBlockerRules.isCineJoyHost("cinejoy.pk"), "cinejoy.pk strict host allowed")
        assertTrue(AdBlockerRules.isCineJoyHost("www.cinejoy.pk"), "www.cinejoy.pk strict host allowed")
        assertTrue(!AdBlockerRules.isCineJoyHost("sub.cinejoy.pk"), "sub.cinejoy.pk strict host rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://cdn.example/"), isMainFrame: true), "external main-frame HTTPS rejected")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "https://cdn.example/embed"), isMainFrame: false), "external subframe HTTPS allowed")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://127.0.0.1/"), isMainFrame: false), "loopback subframe rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://[::1]/"), isMainFrame: false), "IPv6 loopback subframe rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://[fc00::1]/"), isMainFrame: true), "IPv6 ULA nav rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://[fe80::1]/"), isMainFrame: true), "IPv6 link-local nav rejected")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "about:blank"), isMainFrame: true), "about:blank allowed")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "about:srcdoc"), isMainFrame: true), "about:srcdoc main frame rejected")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "about:srcdoc"), isMainFrame: false), "about:srcdoc subframe allowed")
        assertTrue(AdBlockerRules.isCineJoyHttpsURL(URL(string: "https://cinejoy.pk/")), "cinejoy https valid")
        assertTrue(!AdBlockerRules.isCineJoyHttpsURL(URL(string: "https://user@cinejoy.pk/")), "userinfo rejected")
        assertTrue(!AdBlockerRules.isCineJoyHttpsURL(URL(string: "https://@cinejoy.pk/")), "empty userinfo rejected")
        assertTrue(AdBlockerRules.hasRawUserInfo(URL(string: "https://@cinejoy.pk/")!), "hasRawUserInfo detects empty userinfo")
        assertTrue(!AdBlockerRules.isCineJoyHttpsURL(URL(string: "https://cinejoy.pk:8443/")), "non-443 cinejoy port rejected")
        assertTrue(AdBlockerRules.isCineJoyHttpsURL(URL(string: "https://cinejoy.pk:443/")), "explicit 443 cinejoy port allowed")

        assertTrue(AdBlockerRules.isAllowedMediaURL("https://cdn.example.com/stream.m3u8"), "public HTTPS media URL allowed")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://@cdn.example.com/stream.m3u8"), "empty userinfo media URL rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("http://127.0.0.1/stream.m3u8"), "http loopback media URL rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://127.0.0.1/stream.m3u8"), "loopback IPv4 media URL rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://10.0.0.5/stream.m3u8"), "private IPv4 media URL rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://169.254.169.254/latest/meta-data"), "metadata IMDS IPv4 rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://localhost/stream.m3u8"), "localhost media URL rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://[::1]/stream.m3u8"), "IPv6 loopback media URL rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://[fc00::1]/stream.m3u8"), "IPv6 ULA media URL rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://[fe80::1]/stream.m3u8"), "IPv6 link-local media URL rejected")
        let cleanHeaders = AdBlockerRules.sanitizeMediaHeaders([
            "Referer": "https://cinejoy.pk/",
            "Origin": "https://cinejoy.pk",
            "Authorization": "Bearer secret",
            "X-Injected": "bad\r\nvalue",
            "X-Blank": "   "
        ])
        assertEqual(cleanHeaders["Referer"], "https://cinejoy.pk/", "allowlisted Referer header preserved")
        assertTrue(cleanHeaders["Authorization"] == nil, "disallowed Authorization header stripped")
        assertTrue(cleanHeaders["X-Injected"] == nil, "CRLF header stripped")

        assertTrue(GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "https://api.github.com/repos/jewguard/cinejoy/releases/latest")!), "api.github.com allowed")
        assertTrue(GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "https://github.com/jewguard/cinejoy/releases/latest")!), "github.com allowed")
        assertTrue(!GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "http://api.github.com/test")!), "http rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "https://evil.example/test")!), "evil host rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "https://evil@api.github.com/test")!), "userinfo rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "https://@api.github.com/test")!), "empty userinfo rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "https://api.github.com:8443/test")!), "non-443 port rejected")
        assertTrue(GitHubUpdateNotifier.isAllowedAPIURL(URL(string: "https://api.github.com:443/test")!), "explicit 443 port allowed")
        assertTrue(GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/tag/v1.0.9")!), "iOS release tag page allowed")
        assertTrue(GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/latest")!), "iOS release latest page allowed")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "http://github.com/jewguard/cinejoy/releases/latest")!), "http release page rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com/evil/cinejoy/releases/latest")!), "wrong repo release page rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://user@github.com/jewguard/cinejoy/releases/latest")!), "userinfo release page rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://@github.com/jewguard/cinejoy/releases/latest")!), "empty userinfo release page rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com:8443/jewguard/cinejoy/releases/latest")!), "non-443 release page rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/../evil")!), "dotdot release page rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/%2e./evil")!), "mixed encoded dotdot release page rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/.%2e/evil")!), "trailing encoded dotdot release page rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/tag%5cevil")!), "encoded backslash release page rejected")
        assertTrue(!GitHubUpdateNotifier.isAllowedReleasePageURL(URL(string: "https://github.com/jewguard/cinejoy/releases/latest%0a")!), "control char release page rejected")

        assertTrue(GitHubUpdateNotifier.isNewer(tag: "v1.0.8", than: "1.0.7"), "v1.0.8 > 1.0.7")
        assertTrue(GitHubUpdateNotifier.isNewer(tag: "  v1.0.8\n", than: "1.0.7"), "trimmed v1.0.8 > 1.0.7")
        assertEqual(IOSUpdateCheckStatus.downloading.rawValue, "downloading", "downloading status wire value")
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

        let checkRes = IOSUpdateCheckResult(
            status: .available,
            notice: xssNotice,
            message: "Update <available> & ready",
            retryAfterSeconds: nil
        )
        let checkResJson = checkRes.toResultJSON() ?? ""
        assertTrue(checkResJson.contains("\"status\":\"available\""), "iOS check result status serialized")
        assertTrue(checkResJson.contains("\\u003cavailable\\u003e"), "iOS check result message escapes < and >")
        assertTrue(!checkResJson.contains("<") && !checkResJson.contains(">") && !checkResJson.contains("&"), "iOS check result JSON contains no raw < > &")

        let rateRes = IOSUpdateCheckResult(
            status: .rateLimited,
            notice: nil,
            message: "Please wait before checking again.",
            retryAfterSeconds: 9.2
        )
        let rateResJson = rateRes.toResultJSON() ?? ""
        assertTrue(rateResJson.contains("\"status\":\"rate_limited\""), "iOS rate_limited status serialized")
        assertTrue(rateResJson.contains("\"retryAfterSeconds\":10"), "iOS rate_limited retryAfterSeconds ceiled")

        let origHTTPS = URL(string: "https://cdn.example.com/hls/master.m3u8?token=abc")!
        let wrappedHTTPS = ResilientMediaLoader.resilientURL(from: origHTTPS)
        assertTrue(wrappedHTTPS.scheme == ResilientMediaLoader.resilientHTTPS, "https scheme rewritten")
        assertEqual(ResilientMediaLoader.originalURL(from: wrappedHTTPS), origHTTPS, "https scheme roundtrip")
        let origHTTP = URL(string: "http://cdn.example.com/seg.ts")!
        assertEqual(ResilientMediaLoader.resilientURL(from: origHTTP).scheme, "http", "plain http not rewritten to custom scheme")

        let crossOriginReq: URLRequest = {
            var r = URLRequest(url: URL(string: "https://mirror.othercdn.net/seg.ts")!)
            r.setValue("https://cinejoy.pk/", forHTTPHeaderField: "Referer")
            r.setValue("Bearer secret", forHTTPHeaderField: "Authorization")
            r.setValue("sid=abc", forHTTPHeaderField: "Cookie")
            return r
        }()
        let strippedRedirect = ResilientMediaLoader.sanitizedRedirectRequest(
            from: origHTTPS,
            to: crossOriginReq,
            customHeaderKeys: ["Referer"]
        )
        assertTrue(strippedRedirect != nil, "cross-origin public HTTPS redirect permitted with header stripping")
        assertTrue(strippedRedirect?.value(forHTTPHeaderField: "Referer") == nil, "cross-origin redirect strips custom header")
        assertTrue(strippedRedirect?.value(forHTTPHeaderField: "Authorization") == nil, "cross-origin redirect strips Authorization")
        assertTrue(strippedRedirect?.value(forHTTPHeaderField: "Cookie") == nil, "cross-origin redirect strips Cookie")

        let sameOriginReq: URLRequest = {
            var r = URLRequest(url: URL(string: "https://cdn.example.com/hls/seg0.ts")!)
            r.setValue("https://cinejoy.pk/", forHTTPHeaderField: "Referer")
            return r
        }()
        let preservedRedirect = ResilientMediaLoader.sanitizedRedirectRequest(
            from: origHTTPS,
            to: sameOriginReq,
            customHeaderKeys: ["Referer"]
        )
        assertEqual(preservedRedirect?.value(forHTTPHeaderField: "Referer"), "https://cinejoy.pk/", "same-origin redirect preserves custom header")

        let ssrfRedirectReq = URLRequest(url: URL(string: "https://127.0.0.1/seg.ts")!)
        assertTrue(
            ResilientMediaLoader.sanitizedRedirectRequest(
                from: origHTTPS,
                to: ssrfRedirectReq,
                customHeaderKeys: ["Referer"]
            ) == nil,
            "SSRF loopback redirect blocked"
        )

        let iosDocStart = CineJoyWebScripts.documentStartSource
        let iosDocEnd = CineJoyWebScripts.documentEndSource
        assertTrue(iosDocStart.contains("https://subs2.wing.st"), "iOS subs2 preconnect present")
        assertTrue(iosDocStart.contains("dns-prefetch"), "iOS dns-prefetch present")
        assertTrue(iosDocStart.contains("__cinejoyEnsureWatchPreconnects"), "iOS deferred watch preconnect present")
        assertTrue(iosDocStart.contains("__cinejoyPruneSubtitleTracks"), "iOS subtitle track pruning present")
        assertTrue(iosDocStart.contains("__cinejoyAttachVideoStallRecovery"), "iOS stall recovery present")
        assertTrue(iosDocStart.contains("navigator.serviceWorker"), "iOS serviceWorker deferral present")
        assertTrue(iosDocStart.contains("pointerover"), "iOS hover/focus watch preconnect trigger present")
        assertTrue(iosDocStart.contains("__cjTrackHooked"), "iOS track mutation hook present")
        assertTrue(iosDocEnd.contains("100vw"), "iOS viewport fallback present")
        assertTrue(iosDocStart.contains("innerText"), "iOS blank check innerText present")
        assertTrue(iosDocStart.contains("cinejoy-"), "iOS blank check cinejoy filter present")
        assertTrue(iosDocStart.contains("XMLHttpRequest"), "iOS XHR media retry wrapper present")
        assertTrue(iosDocStart.contains("retry-after"), "iOS retry-after header handling present")
        assertTrue(iosDocEnd.contains("viewport-fit=cover"), "iOS viewport-fit=cover update present")
        assertTrue(iosDocEnd.contains("#cinejoy-"), "iOS update overlay CSS selector present")
        assertTrue(iosDocEnd.contains("\"Later\""), "iOS Later dismiss button present")
        assertTrue(iosDocEnd.contains("180000"), "iOS 180s downloading timer present")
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
        assertTrue(iosDocEnd.contains("ev.key === \"cinejoy_auto_update\""), "iOS auto update storage listener present")
        assertTrue(!iosDocEnd.contains("location.pathname.indexOf(\"/settings\")"), "iOS settings prefix match removed")
        assertTrue(!iosDocEnd.contains("location.pathname !== \"/\""), "iOS update banner not restricted to home route")
        assertTrue(iosDocEnd.contains("data-cinejoy-update-styles"), "iOS Part A update styles marker present")
        assertTrue(iosDocEnd.contains("data-theme"), "iOS Part A light/dark theme hook present")
        assertTrue(iosDocEnd.contains("data-flat-ui"), "iOS Part A flat-ui theme hook present")
        assertTrue(iosDocEnd.contains("data-pos"), "iOS Part A bottom-center banner positioning present")
        assertTrue(iosDocEnd.contains("Update now?"), "iOS Part A in-video pill copy present")
        assertTrue(iosDocEnd.contains("Hide"), "iOS Part A in-video Hide button present")
        assertTrue(iosDocEnd.contains("cinejoy_update_video_popups"), "iOS Part A video popups setting key present")
        assertTrue(iosDocEnd.contains("Show Popups in Video"), "iOS Part A video popups settings label present")
        assertTrue(iosDocEnd.contains("checkForUpdatesNow"), "iOS manual update check bridge message present")
        assertTrue(iosDocEnd.contains("__cinejoyUpdateCheckResult"), "iOS manual update check callback present")
        assertTrue(iosDocEnd.contains("Show fixes") && iosDocEnd.contains("Hide fixes"), "iOS Part A collapsible fixes controls present")
        assertTrue(iosDocEnd.contains("syncApplyingButtonsLive"), "iOS L11 live DOM apply button sync present")
        assertTrue(iosDocEnd.contains("clickedTab.classList.add(\"is-active\")"), "iOS L13 active settings tab restore present")
        assertTrue(iosDocEnd.contains("20000"), "iOS 20s manual check watchdog present")
        assertTrue(iosDocEnd.contains("z-index:25"), "iOS watch compact pill z-index present")
        assertTrue(iosDocEnd.contains("var(--theme-global-accentA"), "iOS accent theme hook present")
        assertTrue(iosDocEnd.contains("retryAfterSeconds"), "iOS retryAfterSeconds UI handling present")

        assertTrue(ResilientMediaLoader.looksLikeM3U8Playlist("\u{23}EXTM3U\n\u{23}EXT-X-VERSION:3".data(using: .utf8)!), "detects #EXTM3U")
        assertTrue(ResilientMediaLoader.looksLikeM3U8Playlist(Data([0xEF, 0xBB, 0xBF]) + "\u{23}EXTM3U\n".data(using: .utf8)!), "detects UTF-8 BOM #EXTM3U")
        assertTrue(!ResilientMediaLoader.looksLikeM3U8Playlist(Data([0x47, 0x40, 0x11, 0x10, 0x00, 0x47, 0x00, 0x00])), "ignores TS packet")
        assertEqual(ResilientMediaLoader.extractTotalLength(contentRange: "bytes 0-1023/65536", expectedContentLength: 1024, fallbackCount: 0), 65536, "parses Content-Range total")
        assertTrue(ResilientMediaLoader.extractTotalLength(contentRange: "bytes 0-1023/*", expectedContentLength: 1024, fallbackCount: 0) == nil, "unknown wildcard Content-Range returns nil")
        assertTrue(ResilientMediaLoader.maxManifestBytes == 4 * 1024 * 1024, "manifest cap set to 4 MB")

        let baseM3U8 = URL(string: "https://cdn.example.com/stream/playlist.m3u8")!
        let samplePlaylist = "\u{23}EXTM3U\r\n\u{23}EXT-X-KEY:METHOD=AES-128,URI=\"keys/k1.key\"\r\n\u{23}EXT-X-KEY:METHOD=AES-128,URI=\"https://127.0.0.1/bad.key\"\r\nhttp://127.0.0.1/bad.ts\r\nfile:///etc/passwd\r\nseg001.ts\r\n"
        let rewritten = ResilientMediaLoader.rewritePlaylist(samplePlaylist, baseURL: baseM3U8)
        assertTrue(rewritten.contains("URI=\"cinejoy-resilient-https://cdn.example.com/stream/keys/k1.key\""), "rewrites URI attribute")
        assertTrue(rewritten.contains("cinejoy-resilient-https://cdn.example.com/stream/seg001.ts"), "rewrites relative segment URL")
        assertTrue(!rewritten.contains("127.0.0.1") && !rewritten.contains("file:///"), "drops SSRF and non-HTTPS URIs from playlist")
        let fullManifestData = "0123456789".data(using: .utf8)!
        assertEqual(String(data: ResilientMediaLoader.sliceManifestPayload(fullManifestData, requestedOffset: 2, requestedLength: 4, requestsToEnd: false), encoding: .utf8), "2345", "slices bounded manifest range")
        assertEqual(String(data: ResilientMediaLoader.sliceManifestPayload(fullManifestData, requestedOffset: 6, requestedLength: 0, requestsToEnd: true), encoding: .utf8), "6789", "slices suffix manifest range to end")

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

        let loader1a = ResilientMediaLoader()
        let loader1b = ResilientMediaLoader()
        let loader2 = ResilientMediaLoader(customHeaders: ["Referer": "https://cinejoy.pk/"])
        assertTrue(
            loader1a.underlyingSessionForTesting === loader1b.underlyingSessionForTesting,
            "identical sanitized headers reuse shared URLSession"
        )
        assertTrue(
            loader1a.underlyingSessionForTesting !== loader2.underlyingSessionForTesting,
            "distinct sanitized headers get separate pooled URLSession"
        )
        loader1a.invalidate()
        loader1b.invalidate()
        loader2.invalidate()

        print("ALL IOS SWIFT TESTS PASSED")
    }
}
