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

@main
enum IOSTestRunner {
    static func main() throws {
        assertTrue(AdBlockerRules.isCineJoyHost("cinejoy.pk"), "cinejoy.pk strict host allowed")
        assertTrue(AdBlockerRules.isCineJoyHost("www.cinejoy.pk"), "www.cinejoy.pk strict host allowed")
        assertTrue(!AdBlockerRules.isCineJoyHost("sub.cinejoy.pk"), "sub.cinejoy.pk strict host rejected")
        assertTrue(!AdBlockerRules.isAllowedServiceHost("a.wing.st"), "a.wing.st tracker rejected")
        assertTrue(!AdBlockerRules.isAllowedServiceHost("sub.a.wing.st"), "sub.a.wing.st tracker rejected")
        assertTrue(AdBlockerRules.isBlocked(URL(string: "https://a.wing.st/ad.js")), "a.wing.st tracker blocked")
        assertTrue(AdBlockerRules.isBlocked(URL(string: "https://doubleclick.net/pixel")), "doubleclick blocked")
        assertTrue(AdBlockerRules.isBlocked(URL(string: "https://googlesyndication.com/pagead/js")), "googlesyndication blocked")
        assertTrue(AdBlockerRules.isBlocked(URL(string: "https://popads.net/js/p.js")), "popads blocked")
        assertTrue(AdBlockerRules.isBlocked(URL(string: "https://cdn.example.com/popunder/loader.js")), "popunder fragment blocked")
        assertTrue(!AdBlockerRules.isBlocked(URL(string: "https://api2.wing.st/health")), "api2.wing.st allowed")
        assertTrue(!AdBlockerRules.isBlocked(URL(string: "https://subs2.wing.st/sub/1.vtt")), "subs2.wing.st allowed")
        assertTrue(!AdBlockerRules.isBlocked(URL(string: "https://lightspeed.st/hls/x.m3u8")), "lightspeed.st hls stream allowed")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://cdn.example/"), isMainFrame: true), "external main-frame HTTPS rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://cdn.example/embed"), isMainFrame: false), "arbitrary external subframe HTTPS rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://challenges.cloudflare.com:8443/turnstile"), isMainFrame: false), "non-443 subframe rejected")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "https://challenges.cloudflare.com/turnstile"), isMainFrame: false), "Turnstile subframe allowed")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "https://check.ddos-guard.net/challenge"), isMainFrame: false), "challenge subframe allowed")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "https://trakt.tv/oauth/authorize?client_id=1"), isMainFrame: true), "Trakt sign in page opens")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "https://simkl.com/oauth/authorize?client_id=1"), isMainFrame: true), "Simkl sign in page opens")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://trakt.tv/"), isMainFrame: false), "Trakt frame rejected")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://nottrakt.tv/"), isMainFrame: true), "lookalike Trakt host rejected")
        assertTrue(AdBlockerRules.isAllowedNavigationURL(URL(string: "https://www.youtube.com/embed/abc?autoplay=1"), isMainFrame: false), "trailer frame loads")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://www.youtube.com/watch?v=abc"), isMainFrame: true), "YouTube never replaces the site")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "https://youtube.com.example.com/embed/abc"), isMainFrame: false), "lookalike YouTube host rejected")
        assertTrue(AdBlockerRules.isContactMail(URL(string: "mailto:contact@cinejoy.pk")), "contact mail link opens the mail app")
        assertTrue(!AdBlockerRules.isAllowedNavigationURL(URL(string: "mailto:contact@cinejoy.pk"), isMainFrame: true), "a mail link never replaces the page")
        assertTrue(!AdBlockerRules.isContactMail(URL(string: "mailto:contact@cinejoy.pk?bcc=a@example.com")), "mail link with extras rejected")
        assertTrue(!AdBlockerRules.isContactMail(URL(string: "mailto:a@example.com")), "another address rejected")
        assertTrue(!AdBlockerRules.isContactMail(nil), "no link rejected")
        for link in ["https://www.youtube.com/watch?v=GQo3PsPyMSU", "https://youtube.com/watch?v=GQo3PsPyMSU", "https://m.youtube.com/watch?t=5&v=GQo3PsPyMSU&list=PL1#top"] {
            assertTrue(AdBlockerRules.youTubeVideoPage(URL(string: link))?.absoluteString == "https://www.youtube.com/watch?v=GQo3PsPyMSU", "a YouTube video link opens outside the app")
        }
        for link in ["http://www.youtube.com/watch?v=GQo3PsPyMSU", "https://youtube.com.example.com/watch?v=GQo3PsPyMSU", "https://a@www.youtube.com/watch?v=GQo3PsPyMSU", "https://www.youtube.com:8443/watch?v=GQo3PsPyMSU", "https://www.youtube.com/redirect?v=GQo3PsPyMSU", "https://www.youtube.com/watch?v=short", "https://www.youtube.com/watch"] {
            assertTrue(AdBlockerRules.youTubeVideoPage(URL(string: link)) == nil, "\(link) stays closed")
        }
        let iosContentRules = AdBlockerRules.buildContentRuleListJSON() ?? ""
        let iosRuleObjects = (try? JSONSerialization.jsonObject(with: Data(iosContentRules.utf8))) as? [[String: Any]] ?? []
        let iosBlocksTracker = iosRuleObjects.contains { rule in
            let trigger = rule["trigger"] as? [String: Any]
            let action = rule["action"] as? [String: Any]
            return (trigger?["url-filter"] as? String)?.contains(NSRegularExpression.escapedPattern(for: "a.wing.st")) == true &&
                (action?["type"] as? String) == "block"
        }
        let iosExemptsServices = iosRuleObjects.contains { rule in
            let trigger = rule["trigger"] as? [String: Any]
            let action = rule["action"] as? [String: Any]
            return (trigger?["url-filter"] as? String)?.contains(NSRegularExpression.escapedPattern(for: "api2.wing.st")) == true &&
                (action?["type"] as? String) == "ignore-previous-rules"
        }
        assertTrue(iosBlocksTracker && iosExemptsServices, "iOS content rule list built with tracker block and service exemptions")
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
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://cdn.example.com:8443/stream.m3u8"), "non-443 media URL rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://100.64.0.1/stream.m3u8"), "CGNAT media URL rejected")
        assertTrue(!AdBlockerRules.isAllowedMediaURL("https://[fe80::1]/stream.m3u8"), "IPv6 link-local media URL rejected")
        assertTrue(AdBlockerRules.isDisallowedIPAddress("100.64.0.1"), "CGNAT IP rejected")
        assertTrue(!AdBlockerRules.isDisallowedIPAddress("1.1.1.1"), "public IP allowed")
        assertTrue(AdBlockerRules.resolveAndValidatePublicHost("cdn.example.com", resolver: { _ in ["1.1.1.1"] }), "public DNS host allowed")
        assertTrue(!AdBlockerRules.resolveAndValidatePublicHost("cdn.example.com", resolver: { _ in ["100.64.0.1"] }), "CGNAT DNS resolution rejected")
        assertTrue(!AdBlockerRules.resolveAndValidatePublicHost("cdn.example.com", resolver: { _ in ["169.254.169.254"] }), "metadata DNS resolution rejected")
        assertTrue(!AdBlockerRules.resolveAndValidatePublicHost("cdn.example.com", resolver: { _ in ["fe80::1"] }), "IPv6 link-local DNS resolution rejected")

        let validBridgeTok = String(repeating: "c3", count: 32)
        let cjURL = URL(string: "https://cinejoy.pk/watch/1")!
        assertTrue(BridgeTokenValidator.validateCall(providedToken: validBridgeTok, expectedToken: validBridgeTok, topFrameURL: cjURL, isMainFrame: true), "iOS valid bridge call accepted")
        assertTrue(!BridgeTokenValidator.validateCall(providedToken: nil, expectedToken: validBridgeTok, topFrameURL: cjURL, isMainFrame: true), "iOS missing token rejected")
        assertTrue(!BridgeTokenValidator.validateCall(providedToken: String(repeating: "d4", count: 32), expectedToken: validBridgeTok, topFrameURL: cjURL, isMainFrame: true), "iOS wrong token rejected")
        assertTrue(!BridgeTokenValidator.validateCall(providedToken: validBridgeTok, expectedToken: validBridgeTok, topFrameURL: cjURL, isMainFrame: false), "iOS non-main-frame rejected")
        assertTrue(!BridgeTokenValidator.validateCall(providedToken: validBridgeTok, expectedToken: validBridgeTok, topFrameURL: URL(string: "https://evil.example/"), isMainFrame: true), "iOS non-cinejoy origin rejected")
        assertTrue(BridgeTokenValidator.isRecentUserGesture(lastInputTime: 100.0, now: 101.0), "iOS fresh gesture accepted")
        assertTrue(!BridgeTokenValidator.isRecentUserGesture(lastInputTime: 100.0, now: 105.0), "iOS stale gesture rejected")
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
        notifier.setSessionEtag("\"sess456\"")
        let upgradedNotifier = GitHubUpdateNotifier(currentVersion: "1.0.8", defaults: testDefaults)
        assertTrue(upgradedNotifier.storedEtagIfValid() == nil, "ETag invalidated on version change")
        notifier.cancel()

        CrashGuard.saveLastURL("https://cinejoy.pk/watch/42", defaults: testDefaults)
        assertEqual(CrashGuard.consumeRecoveryURL(defaults: testDefaults).absoluteString, "https://cinejoy.pk/watch/42", "recovery URL returned first time")
        assertEqual(CrashGuard.consumeRecoveryURL(defaults: testDefaults).absoluteString, "https://cinejoy.pk/watch/42", "recovery URL persists until explicitly cleared")
        CrashGuard.saveLastURL("https://cinejoy.pk/watch/77", defaults: testDefaults)
        CrashGuard.clearRecoveryURL(defaults: testDefaults)
        assertEqual(CrashGuard.consumeRecoveryURL(defaults: testDefaults), CrashGuard.homeURL, "clearRecoveryURL resets to homeURL")

        let cl = GitHubUpdateNotifier.parseShortChangelog("### Added\n- Fast splash\n### Fixed\n- Audio session timing\n### Removed\n- Polling timer\n")
        assertEqual(cl.added, ["Fast splash"], "iOS changelog added")
        assertEqual(cl.fixed, ["Audio session timing"], "iOS changelog fixed")
        assertEqual(cl.removed, ["Polling timer"], "iOS changelog removed")
        let plainCl = GitHubUpdateNotifier.parseShortChangelog("Fixed\n- Faster loading\n- Fixed Back button\n\nSupport is on the Website.\n")
        assertEqual(plainCl.fixed, ["Faster loading", "Fixed Back button"], "iOS plain Fixed heading parsed")
        assertEqual(GitHubUpdateNotifier.parseShortChangelog("Fixed Back button\n- Not an item\n").fixed, [], "iOS sentence is not a heading")
        assertTrue(GitHubUpdateNotifier.isAllowedReleasePageURL(GitHubUpdateNotifier.fallbackGiteaReleasesPageURL), "iOS Gitea fallback release page passes its own allow-list")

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

        let ssrfRedirectURLs = [
            "https://127.0.0.1/seg.ts",
            "https://10.0.0.1/seg.ts",
            "https://100.64.0.1/seg.ts",
            "https://169.254.169.254/latest/meta-data",
            "https://[::1]/seg.ts",
            "https://[fe80::1]/seg.ts",
            "https://[fc00::1]/seg.ts",
            "https://mirror.othercdn.net:8443/seg.ts"
        ]
        for rawRedirect in ssrfRedirectURLs {
            assertTrue(
                ResilientMediaLoader.sanitizedRedirectRequest(
                    from: origHTTPS,
                    to: URLRequest(url: URL(string: rawRedirect)!),
                    customHeaderKeys: ["Referer"]
                ) == nil,
                "SSRF or non-443 redirect blocked: \(rawRedirect)"
            )
        }
        assertTrue(
            ResilientMediaLoader.sanitizedRedirectRequest(
                from: origHTTPS,
                to: crossOriginReq,
                customHeaderKeys: ["Referer"],
                resolver: { _ in ["169.254.169.254"] }
            ) == nil,
            "redirect target resolving to IMDS IP blocked via DNS validation"
        )

        assertTrue(InjectedScriptCompactor.compact("  a();\n\n  // note\n    b();\n") == "a();\nb();\n", "iOS compactor drops indentation, blank and comment lines")
        assertTrue(InjectedScriptCompactor.compact("var s = `x`;\n  y();\n") == "var s = `x`;\n  y();\n", "iOS compactor leaves template-literal scripts unchanged")
        assertTrue(CineJoyWebScripts.documentStartSource.utf8.count < 51000, "iOS document-start script stays under 51000 bytes")
        assertTrue(CineJoyWebScripts.documentEndSource.utf8.count < 66000, "iOS document-end script stays under 66000 bytes")
        assertTrue(!CineJoyWebScripts.documentStartSource.contains("\n    "), "iOS document-start script is compacted")
        let iosDocStart = CineJoyWebScripts.documentStartSource
        let iosDocEnd = CineJoyWebScripts.documentEndSource
        assertTrue(iosDocEnd.contains("Installed app version. \u{00A9} 2026 CineJoy, GPL v3."), "iOS settings show the copyright line")
        assertTrue(iosDocStart.contains("https://subs2.wing.st"), "iOS subs2 preconnect present")
        assertTrue(iosDocStart.contains("dns-prefetch"), "iOS dns-prefetch present")
        assertTrue(iosDocStart.contains("__cinejoyEnsureWatchPreconnects"), "iOS deferred watch preconnect present")
        assertTrue(iosDocStart.contains("__cinejoyPruneSubtitleTracks"), "iOS subtitle track pruning present")
        assertTrue(iosDocStart.contains("__cinejoyAttachVideoStallRecovery"), "iOS stall recovery present")
        assertTrue(iosDocStart.contains("if (vid.seeking) {"), "iOS stall gap nudge skips pending seeks")
        assertTrue(iosDocStart.contains("!nudged && !vid.seeking"), "iOS stall blind nudge skips pending seeks")
        assertTrue(iosDocStart.contains("navigator.serviceWorker"), "iOS serviceWorker deferral present")
        assertTrue(iosDocStart.contains("pointerover"), "iOS hover/focus watch preconnect trigger present")
        assertTrue(iosDocStart.contains("__cjTrackHooked"), "iOS track mutation hook present")
        assertTrue(iosDocEnd.contains("100vw"), "iOS viewport fallback present")
        assertTrue(!iosDocStart.contains("cinejoy_blank_reload_at"), "iOS injected blank reload removed; native watchdog owns it")
        assertTrue(!iosDocStart.contains("scheduleBlankCheck"), "iOS injected blank timer removed")
        assertTrue(iosDocStart.contains("XMLHttpRequest"), "iOS XHR media retry wrapper present")
        assertTrue(iosDocStart.contains("retry-after"), "iOS retry-after header handling present")
        assertTrue(iosDocEnd.contains("viewport-fit=cover"), "iOS viewport-fit=cover update present")
        assertTrue(iosDocEnd.contains("#cinejoy-"), "iOS update overlay CSS selector present")
        assertTrue(iosDocEnd.contains("\"Later\""), "iOS Later dismiss button present")
        assertTrue(iosDocEnd.contains("180000"), "iOS 180s downloading timer present")
        assertTrue(iosDocStart.contains("https://recaps.wing.st"), "iOS recaps preconnect present")
        assertTrue(iosDocStart.contains("https://subs2.wing.st/sub/"), "iOS subs2 subtitle retry present")
        assertTrue(iosDocStart.contains(".login-panel"), "iOS .login-panel notice mount present")
        assertTrue(iosDocEnd.contains("webkitCurrentPlaybackTargetIsWireless"), "iOS AirPlay release guard present")
        assertTrue(iosDocEnd.contains("preferStorage"), "iOS storage zoom precedence present")
        assertTrue(iosDocStart.contains("Storage.prototype.setItem"), "iOS same-tab setItem hook in page world")
        assertTrue(iosDocStart.contains("__cj_route_changed"), "iOS route event dispatched from page world")
        assertTrue(iosDocEnd.contains("__cinejoySetBridgeToken"), "iOS bridge token setter present")
        assertTrue(iosDocEnd.contains("__cinejoyResetApplyState"), "iOS apply reset hook present")
        assertTrue(iosDocEnd.contains("__cinejoySyncUpdateState"), "iOS unified update state hook present")
        assertTrue(iosDocEnd.contains("isTrustedUserGesture"), "iOS user gesture check present")
        assertTrue(iosDocEnd.contains("Mirror (git.jewguard.dev)"), "iOS mirror label present")
        assertTrue(iosDocEnd.contains("vid.style.objectFit"), "iOS inline objectFit read present")
        assertTrue(iosDocEnd.contains("attributeFilter: [\"class\", \"style\"]"), "iOS style mutation observer present")
        assertTrue(iosDocEnd.contains(".settings-popover"), "iOS .settings-popover HUD dialog guard present")
        assertTrue(iosDocEnd.contains("webkitpresentationmodechanged"), "iOS PiP listener present")
        assertTrue(iosDocEnd.contains("webExternalPlaybackChanged"), "iOS AirPlay/PiP bridge message present")
        assertTrue(iosDocEnd.contains("data-layout"), "iOS update banner data-layout present")
        assertTrue(iosDocEnd.contains("\"compact\""), "iOS watch compact banner layout present")
        assertTrue(iosDocEnd.contains("cinejoy-app-updates"), "iOS app updates settings card present")
        assertTrue(iosDocEnd.contains("Switch to Beta"), "iOS switch to beta settings row present")
        assertTrue(iosDocEnd.contains("openBetaSite"), "iOS switch to beta bridge message present")
        assertEqual(GitHubUpdateNotifier.betaSiteURL.absoluteString, "https://beta.jewguard.dev", "iOS switch to beta opens the beta site only")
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
        assertTrue(iosDocEnd.contains("}, 60000);"), "iOS 60s manual check watchdog present")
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
        assertTrue(rewritten.contains("\ncinejoy-resilient-piece://cdn.example.com/stream/seg001.ts"), "rewrites relative segment URL")
        let masterList = "\u{23}EXTM3U\n\u{23}EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID=\"s\",URI=\"subs.m3u8\"\n\u{23}EXT-X-STREAM-INF:BANDWIDTH=1\nlow\n"
        let rewrittenMaster = ResilientMediaLoader.rewritePlaylist(masterList, baseURL: baseM3U8)
        assertTrue(rewrittenMaster.contains("\ncinejoy-resilient-https://cdn.example.com/stream/low") && rewrittenMaster.contains("URI=\"cinejoy-resilient-https://cdn.example.com/stream/subs.m3u8\"") && !rewrittenMaster.contains("resilient-piece"), "playlists inside a playlist stay with the loader")
        let mapList = ResilientMediaLoader.rewritePlaylist("\u{23}EXTM3U\n\u{23}EXT-X-MAP:URI=\"init.mp4\"\n\u{23}EXTINF:4,\n1.m4s\n", baseURL: baseM3U8)
        assertTrue(mapList.contains("URI=\"cinejoy-resilient-piece://cdn.example.com/stream/init.mp4\""), "the start of an fmp4 stream goes to its source")
        assertEqual(ResilientMediaLoader.originalURL(from: ResilientMediaLoader.resilientURL(from: origHTTPS, isPiece: true)), origHTTPS, "a media piece goes back to its real address")
        let pieceLoader = ResilientMediaLoader(customHeaders: ["Referer": "https://cinejoy.pk/"])
        let pieceAsset = pieceLoader.asset(for: origHTTPS, queue: .main)
        assertTrue(pieceAsset.url.scheme == ResilientMediaLoader.resilientHTTPS && pieceAsset.resourceLoader.delegate === pieceLoader, "the native player loads through the loader")
        assertEqual(ResilientMediaLoader.resolveUTI(mimeType: "application/octet-stream", url: URL(string: "https://cdn.example.com/a.mp4")!, isManifest: false), "public.mpeg-4", "a video sent without a real type plays by its name")
        assertEqual(ResilientMediaLoader.resolveUTI(mimeType: "video/mp4", url: URL(string: "https://cdn.example.com/a.bin")!, isManifest: false), "public.mpeg-4", "a real video type wins over the name")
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

        assertTrue(GitHubUpdateNotifier.isAllowedDownloadURL(URL(string: "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/cinejoy-ios.ipa")!, source: .gitea), "iOS gitea download allowed")
        assertTrue(GitHubUpdateNotifier.isAllowedDownloadURL(URL(string: "https://git.jewguard.dev/attachments/77")!, source: .gitea), "iOS gitea attachment allowed")
        assertTrue(!GitHubUpdateNotifier.isAllowedDownloadURL(URL(string: "https://github.com/jewguard/cinejoy/releases/download/v1.0.8/cinejoy-ios.ipa")!, source: .gitea), "iOS cross-source GitHub rejected for Gitea")
        assertTrue(!GitHubUpdateNotifier.isAllowedDownloadURL(URL(string: "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/cinejoy-ios.ipa")!, source: .github), "iOS cross-source Gitea rejected for GitHub")

        func runIOSCheck(_ n: GitHubUpdateNotifier, manual: Bool = false) -> IOSUpdateCheckResult {
            var got: IOSUpdateCheckResult?
            n.checkForUpdateDetailed(manual: manual) { res in
                got = res
            }
            let deadline = Date().addingTimeInterval(5.0)
            while got == nil && Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            }
            assertTrue(got != nil, "iOS update check completed before timeout")
            return got!
        }

        let iosSigningKey = P256.Signing.PrivateKey()
        let iosOtherKey = P256.Signing.PrivateKey()
        let iosTestPublicKey = iosSigningKey.publicKey.derRepresentation.base64EncodedString()
        func iosSign(_ data: Data, _ key: P256.Signing.PrivateKey) -> Data {
            let sig = try! key.signature(for: data)
            return (sig.derRepresentation.base64EncodedString() + "\n").data(using: .utf8)!
        }
        let iosSums = "\(String(repeating: "c", count: 64))  cinejoy-ios.ipa\n\(String(repeating: "a", count: 64))  cinejoy-firestick.apk\n".data(using: .utf8)!
        let iosSig = iosSign(iosSums, iosSigningKey)
        let giteaSumsURL = "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/SHA256SUMS.txt"
        let giteaSigURL = "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/SHA256SUMS.txt.sig"
        let githubSumsURL = "https://github.com/jewguard/cinejoy/releases/download/v1.0.8/SHA256SUMS.txt"
        let githubSigURL = "https://github.com/jewguard/cinejoy/releases/download/v1.0.8/SHA256SUMS.txt.sig"
        func serveSigned(_ abs: String) -> Data? {
            if abs == giteaSumsURL || abs == githubSumsURL { return iosSums }
            if abs == giteaSigURL || abs == githubSigURL { return iosSig }
            return nil
        }

        let vectorPub = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEquE+PyN7oZhSDE8WZ0xeLv/S1MmyrPOm++CuvdPskJNIn8S4LFFpNpktphA7uciMcWr2GvCE5xP4ggF0qaHQ5Q=="
        let vectorSig = "MEYCIQD67wYJquvc8A9iDiFcBqciE9ojJI0B5GoW+ETOMJKv8gIhANmOKFWxK+hTOErtm6LEHTmUK7WlYMKC5p2fxBydQ38i"
        let vectorNames = ["cinejoy-firestick.apk", "cinejoy-android.apk", "cinejoy-ios.ipa", "cinejoy-macos-arm64.zip", "cinejoy-macos-arm64.dmg", "cinejoy-windows.exe"]
        let vectorLetters = Array("abcdef")
        let vectorSums = vectorNames.enumerated().map { String(repeating: String(vectorLetters[$0.offset]), count: 64) + "  " + $0.element + "\n" }.joined()
        let vectorData = vectorSums.data(using: .utf8)!
        assertTrue(GitHubUpdateNotifier.verifySumsSignature(sumsData: vectorData, signatureText: vectorSig, publicKeyBase64: vectorPub), "iOS verifies fixed signature vector")
        assertTrue(!GitHubUpdateNotifier.verifySumsSignature(sumsData: vectorSums.replacingOccurrences(of: "cccc", with: "cccd").data(using: .utf8)!, signatureText: vectorSig, publicKeyBase64: vectorPub), "iOS refuses tampered sums")
        assertTrue(!GitHubUpdateNotifier.verifySumsSignature(sumsData: vectorData, signatureText: vectorSig, publicKeyBase64: GitHubUpdateNotifier.sumsPublicKeyBase64), "iOS refuses a signature from another key")
        assertTrue(!GitHubUpdateNotifier.verifySumsSignature(sumsData: vectorData, signatureText: "", publicKeyBase64: vectorPub), "iOS refuses empty signature")
        assertEqual(GitHubUpdateNotifier.sumsPublicKeyBase64, "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE0qnnxw5BjhhHWoI4cPifM263s4VB90dzl+vx8mPC84igyhXqxt6mdsMmOyrTMW9aJbl94kwhZo2PE2bHusyLRw==", "iOS pins the owner key")
        assertTrue(GitHubUpdateNotifier.sumsListsAsset(vectorSums), "iOS finds its build in the signed list")
        assertTrue(!GitHubUpdateNotifier.sumsListsAsset("abc  cinejoy-ios.ipa\n"), "iOS refuses a short hash")

        let validIOSGiteaPayload = """
        {"tag_name":"v1.0.8","draft":false,"prerelease":false,"body":"### Fixed\\n- Mirror iOS build","assets":[{"name":"cinejoy-ios.ipa","browser_download_url":"https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/cinejoy-ios.ipa"},{"name":"SHA256SUMS.txt","browser_download_url":"\(giteaSumsURL)"},{"name":"SHA256SUMS.txt.sig","browser_download_url":"\(giteaSigURL)"}]}
        """.data(using: .utf8)!
        let unsignedIOSGiteaPayload = """
        {"tag_name":"v1.0.8","draft":false,"prerelease":false,"body":"","assets":[{"name":"cinejoy-ios.ipa","browser_download_url":"https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/cinejoy-ios.ipa"},{"name":"SHA256SUMS.txt","browser_download_url":"\(giteaSumsURL)"}]}
        """.data(using: .utf8)!

        let iosFallbackCodes = [404, 410, 451, 403, 0, 503, 200]
        for ghCode in iosFallbackCodes {
            let sName = "pk.cinejoy.ios.mirror.\(UUID().uuidString)"
            let sDefs = UserDefaults(suiteName: sName)!
            var ghAttempts = 0
            var giteaSentEtag: String? = "unexpected"
            let mirrorNotifier = GitHubUpdateNotifier(
                currentVersion: "1.0.7",
                defaults: sDefs,
                metadataFetcher: { req, completion in
                    let abs = req.url?.absoluteString ?? ""
                    if abs == GitHubUpdateNotifier.latestReleaseAPIURL.absoluteString {
                        ghAttempts += 1
                        if ghCode == 200 {
                            completion(200, Data("{}".utf8), nil)
                        } else {
                            completion(ghCode, nil, nil)
                        }
                        return
                    }
                    if abs == GitHubUpdateNotifier.latestGiteaReleaseAPIURL.absoluteString {
                        giteaSentEtag = req.value(forHTTPHeaderField: "If-None-Match")
                        completion(200, validIOSGiteaPayload, nil)
                        return
                    }
                    if let body = serveSigned(abs) {
                        completion(200, body, nil)
                        return
                    }
                    completion(0, nil, nil)
                }
            )
            mirrorNotifier.sumsPublicKeyOverride = iosTestPublicKey
            mirrorNotifier.saveEtag("\"gh-saved-etag\"")
            let res = runIOSCheck(mirrorNotifier, manual: false)
            assertEqual(res.status, .available, "iOS fallback case \(ghCode) succeeds on Gitea")
            assertEqual(res.source, .gitea, "iOS fallback reports gitea source")
            assertEqual(res.notice?.source ?? .none, .gitea, "iOS notice carries gitea source")
            assertTrue(giteaSentEtag == nil, "iOS never sends GitHub ETag to Gitea")
            if ghCode == 0 || ghCode >= 500 {
                assertEqual(ghAttempts, 2, "iOS retries GitHub once before Gitea fallback")
            }
            mirrorNotifier.cancel()
            sDefs.removePersistentDomain(forName: sName)
        }

        let iosOfflineDefs = UserDefaults(suiteName: "pk.cinejoy.ios.offline.\(UUID().uuidString)")!
        let iosOfflineNotifier = GitHubUpdateNotifier(
            currentVersion: "1.0.7",
            defaults: iosOfflineDefs,
            metadataFetcher: { _, completion in
                completion(0, nil, nil)
            }
        )
        let iosOffRes = runIOSCheck(iosOfflineNotifier, manual: true)
        assertEqual(iosOffRes.status, .offline, "iOS both unreachable returns offline")
        assertEqual(iosOffRes.source, .offline, "iOS offline source preserved")
        iosOfflineNotifier.cancel()

        let iosMissingAssetsNotifier = GitHubUpdateNotifier(
            currentVersion: "1.0.7",
            defaults: iosOfflineDefs,
            metadataFetcher: { req, completion in
                let abs = req.url?.absoluteString ?? ""
                if abs == GitHubUpdateNotifier.latestReleaseAPIURL.absoluteString {
                    completion(404, nil, nil)
                } else {
                    completion(200, """
                    {"tag_name":"v1.0.8","draft":false,"prerelease":false,"body":""}
                    """.data(using: .utf8), nil)
                }
            }
        )
        let iosMissingRes = runIOSCheck(iosMissingAssetsNotifier, manual: true)
        assertEqual(iosMissingRes.status, .offline, "iOS Gitea release missing assets fails closed to offline")
        iosMissingAssetsNotifier.cancel()

        let iosBadSums = "\(String(repeating: "d", count: 64))  cinejoy-ios.ipa\n".data(using: .utf8)!
        let iosSignedCases: [(String, Data, Data, Data, String?)] = [
            ("tampered", validIOSGiteaPayload, iosBadSums, iosSig, iosTestPublicKey),
            ("wrong-key", validIOSGiteaPayload, iosSums, iosSign(iosSums, iosOtherKey), iosTestPublicKey),
            ("unsigned", unsignedIOSGiteaPayload, iosSums, iosSig, iosTestPublicKey),
            ("garbage-sig", validIOSGiteaPayload, iosSums, Data("bm90IGEgc2lnbmF0dXJl".utf8), iosTestPublicKey),
            ("pinned-key", validIOSGiteaPayload, iosSums, iosSig, nil)
        ]
        for (name, payload, sums, sig, key) in iosSignedCases {
            let caseNotifier = GitHubUpdateNotifier(
                currentVersion: "1.0.7",
                defaults: iosOfflineDefs,
                metadataFetcher: { req, completion in
                    let abs = req.url?.absoluteString ?? ""
                    if abs == GitHubUpdateNotifier.latestReleaseAPIURL.absoluteString {
                        completion(404, nil, nil)
                    } else if abs == GitHubUpdateNotifier.latestGiteaReleaseAPIURL.absoluteString {
                        completion(200, payload, nil)
                    } else if abs == giteaSumsURL {
                        completion(200, sums, nil)
                    } else if abs == giteaSigURL {
                        completion(200, sig, nil)
                    } else {
                        completion(0, nil, nil)
                    }
                }
            )
            caseNotifier.sumsPublicKeyOverride = key
            let caseRes = runIOSCheck(caseNotifier, manual: true)
            assertEqual(caseRes.status, .error, "iOS \(name) shows no update")
            assertTrue(caseRes.notice == nil, "iOS \(name) gives no notice")
            assertEqual(caseRes.message, "Update verification failed.", "iOS \(name) says verification failed")
            caseNotifier.cancel()
        }

        let unsignedIOSGithubPayload = String(data: unsignedIOSGiteaPayload, encoding: .utf8)!
            .replacingOccurrences(of: "https://git.jewguard.dev/admin/cinejoy/", with: "https://github.com/jewguard/cinejoy/")
            .data(using: .utf8)!
        func iosMirrorPayload(_ tag: String) -> Data {
            return String(data: validIOSGiteaPayload, encoding: .utf8)!.replacingOccurrences(of: "v1.0.8", with: tag).data(using: .utf8)!
        }
        for (mirrorTag, expected) in [("v1.0.7", IOSUpdateCheckStatus.error), ("v1.0.8", IOSUpdateCheckStatus.available)] {
            let hiddenNotifier = GitHubUpdateNotifier(
                currentVersion: "1.0.7",
                defaults: iosOfflineDefs,
                metadataFetcher: { req, completion in
                    let abs = req.url?.absoluteString ?? ""
                    if abs == GitHubUpdateNotifier.latestReleaseAPIURL.absoluteString {
                        completion(200, unsignedIOSGithubPayload, nil)
                    } else if abs == GitHubUpdateNotifier.latestGiteaReleaseAPIURL.absoluteString {
                        completion(200, iosMirrorPayload(mirrorTag), nil)
                    } else {
                        completion(serveSigned(abs) == nil ? 0 : 200, serveSigned(abs), nil)
                    }
                }
            )
            hiddenNotifier.sumsPublicKeyOverride = iosTestPublicKey
            let hiddenRes = runIOSCheck(hiddenNotifier, manual: true)
            assertEqual(hiddenRes.status, expected, "iOS never says up to date after an unsigned GitHub release")
            if expected == .error {
                assertEqual(hiddenRes.message, "Update verification failed.", "iOS says the GitHub release failed verification")
                assertEqual(hiddenRes.source, .github, "iOS names the source that failed")
            }
            hiddenNotifier.cancel()
        }

        for laggingTag in ["v1.0.7", "v1.0.6", "v1.0.5"] {
            var iosMirrorTag = "v1.0.8"
            let laggingNotifier = GitHubUpdateNotifier(
                currentVersion: "1.0.6",
                defaults: iosOfflineDefs,
                metadataFetcher: { req, completion in
                    let abs = (req.url?.absoluteString ?? "").replacingOccurrences(of: laggingTag, with: "v1.0.8")
                    if abs == GitHubUpdateNotifier.latestReleaseAPIURL.absoluteString {
                        completion(404, nil, nil)
                    } else if abs == GitHubUpdateNotifier.latestGiteaReleaseAPIURL.absoluteString {
                        completion(200, iosMirrorPayload(iosMirrorTag), nil)
                    } else {
                        completion(serveSigned(abs) == nil ? 0 : 200, serveSigned(abs), nil)
                    }
                }
            )
            laggingNotifier.sumsPublicKeyOverride = iosTestPublicKey
            assertEqual(runIOSCheck(laggingNotifier, manual: false).notice?.version ?? "", "1.0.8", "iOS finds the newest release first")
            iosMirrorTag = laggingTag
            let laggingRes = runIOSCheck(laggingNotifier, manual: true)
            assertEqual(laggingRes.status, .available, "iOS keeps offering the newest release when a source shows \(laggingTag)")
            assertEqual(laggingRes.notice?.version ?? "", "1.0.8", "iOS never swaps the notice for \(laggingTag)")
            assertEqual(laggingNotifier.latestNotice?.version ?? "", "1.0.8", "iOS still holds the newest notice")
            laggingNotifier.cancel()
        }

        func iosOnGithub(_ payload: Data) -> Data {
            return String(data: payload, encoding: .utf8)!
                .replacingOccurrences(of: "https://git.jewguard.dev/admin/cinejoy/", with: "https://github.com/jewguard/cinejoy/")
                .data(using: .utf8)!
        }
        var iosGithubTag = "v1.0.8"
        var iosGithubCode = 200
        let withdrawnNotifier = GitHubUpdateNotifier(
            currentVersion: "1.0.6",
            defaults: iosOfflineDefs,
            metadataFetcher: { req, completion in
                let abs = req.url?.absoluteString ?? ""
                if abs == GitHubUpdateNotifier.latestReleaseAPIURL.absoluteString {
                    completion(iosGithubCode, iosGithubCode == 200 ? iosOnGithub(iosMirrorPayload(iosGithubTag)) : nil, "\"\(iosGithubTag)\"")
                } else if abs == GitHubUpdateNotifier.latestGiteaReleaseAPIURL.absoluteString {
                    completion(200, iosMirrorPayload("v1.0.6"), nil)
                } else {
                    completion(serveSigned(abs) == nil ? 0 : 200, serveSigned(abs), nil)
                }
            }
        )
        withdrawnNotifier.sumsPublicKeyOverride = iosTestPublicKey
        let offeredRes = runIOSCheck(withdrawnNotifier)
        assertEqual(offeredRes.status, .available, "iOS offers the release while GitHub does")
        assertTrue(!withdrawnNotifier.nothingIsReady(offeredRes), "iOS keeps the offer on screen")
        iosGithubTag = "v1.0.6"
        let takenBackRes = runIOSCheck(withdrawnNotifier)
        assertEqual(takenBackRes.status, .upToDate, "iOS follows GitHub when it takes a release back")
        assertTrue(withdrawnNotifier.nothingIsReady(takenBackRes), "iOS takes the offer off the screen")
        for code in [304, 404] {
            iosGithubCode = code
            let laterRes = runIOSCheck(withdrawnNotifier)
            assertEqual(laterRes.status, .upToDate, "iOS does not offer a withdrawn release again after \(code)")
            assertTrue(withdrawnNotifier.latestNotice == nil && withdrawnNotifier.lastAvailableReleaseURL == nil, "iOS forgets a withdrawn release after \(code)")
        }
        withdrawnNotifier.cancel()

        guard let vectorSigBytes = Data(base64Encoded: vectorSig) else {
            fatalError("vector")
        }
        var brokenSigs: [(String, Data)] = [
            ("trailing byte", vectorSigBytes + Data([0])),
            ("cut", vectorSigBytes.dropLast()),
            ("zero numbers", Data([0x30, 0x06, 0x02, 0x01, 0x00, 0x02, 0x01, 0x00])),
            ("twice", vectorSigBytes + vectorSigBytes)
        ]
        for index in 0..<vectorSigBytes.count {
            var flipped = vectorSigBytes
            flipped[flipped.startIndex + index] ^= 0x01
            brokenSigs.append(("flipped \(index)", flipped))
        }
        for (name, sig) in brokenSigs {
            assertTrue(!GitHubUpdateNotifier.verifySumsSignature(sumsData: vectorData, signatureText: sig.base64EncodedString(), publicKeyBase64: vectorPub), "iOS refuses a \(name) signature")
        }

        let iosDowngradeNotifier = GitHubUpdateNotifier(
            currentVersion: "1.0.7",
            defaults: iosOfflineDefs,
            metadataFetcher: { req, completion in
                let abs = req.url?.absoluteString ?? ""
                if abs == GitHubUpdateNotifier.latestReleaseAPIURL.absoluteString {
                    completion(404, nil, nil)
                } else {
                    completion(200, """
                    {"tag_name":"v1.0.5","draft":false,"prerelease":false,"body":"","assets":[]}
                    """.data(using: .utf8), nil)
                }
            }
        )
        let iosDownRes = runIOSCheck(iosDowngradeNotifier, manual: true)
        assertEqual(iosDownRes.status, .upToDate, "iOS Gitea downgrade tag rejected")
        assertTrue(iosDownRes.notice == nil, "iOS Gitea downgrade produces no notice")
        iosDowngradeNotifier.cancel()

        let iosDismissName = "pk.cinejoy.ios.dismiss.\(UUID().uuidString)"
        let iosDismissDefs = UserDefaults(suiteName: iosDismissName)!
        let validIOSGithubPayload = """
        {"tag_name":"v1.0.8","draft":false,"prerelease":false,"body":"Fixed\\n- Faster loading","assets":[{"name":"cinejoy-ios.ipa","browser_download_url":"https://github.com/jewguard/cinejoy/releases/download/v1.0.8/cinejoy-ios.ipa"},{"name":"SHA256SUMS.txt","browser_download_url":"\(githubSumsURL)"},{"name":"SHA256SUMS.txt.sig","browser_download_url":"\(githubSigURL)"}]}
        """.data(using: .utf8)!
        var dismissCalls = 0
        let iosDismissNotifier = GitHubUpdateNotifier(
            currentVersion: "1.0.7",
            defaults: iosDismissDefs,
            metadataFetcher: { req, completion in
                let abs = req.url?.absoluteString ?? ""
                if let body = serveSigned(abs) {
                    completion(200, body, nil)
                    return
                }
                guard abs == GitHubUpdateNotifier.latestReleaseAPIURL.absoluteString else {
                    completion(404, nil, nil)
                    return
                }
                dismissCalls += 1
                if dismissCalls >= 3 && req.value(forHTTPHeaderField: "If-None-Match") == "\"e2\"" {
                    completion(304, nil, "\"e2\"")
                } else {
                    completion(200, validIOSGithubPayload, dismissCalls == 1 ? "\"e1\"" : "\"e2\"")
                }
            }
        )
        iosDismissNotifier.sumsPublicKeyOverride = iosTestPublicKey
        let firstDismissRes = runIOSCheck(iosDismissNotifier, manual: false)
        assertEqual(firstDismissRes.status, .available, "iOS update shows before it is dismissed")
        assertEqual(firstDismissRes.notice?.fixed ?? [], ["Faster loading"], "iOS plain release notes reach the banner")
        iosDismissNotifier.dismissCurrentNotice()
        assertEqual(runIOSCheck(iosDismissNotifier, manual: false).status, .upToDate, "iOS dismissed update stays hidden on a full response")
        let hiddenDismissRes = runIOSCheck(iosDismissNotifier, manual: false)
        assertEqual(hiddenDismissRes.status, .upToDate, "iOS dismissed update stays hidden on a not modified response")
        assertTrue(!iosDismissNotifier.nothingIsReady(hiddenDismissRes), "iOS dismissed update can still be opened from settings")
        assertEqual(dismissCalls, 3, "iOS dismissal test made three checks")
        iosDismissNotifier.cancel()
        iosDismissDefs.removePersistentDomain(forName: iosDismissName)

        let sanitizedRange = AdBlockerRules.sanitizeMediaHeaders(["range": "bytes=0-1023", "Authorization": "Bearer secret"])
        assertEqual(sanitizedRange["Range"], "bytes=0-1023", "iOS sanitizeMediaHeaders preserves Range header")
        assertTrue(sanitizedRange["Authorization"] == nil, "iOS sanitizeMediaHeaders strips Authorization header")
        let loaderHeaders = ResilientMediaLoader.loaderHeaders(["Range": "bytes=0-1023", "Referer": "https://cinejoy.pk/"])
        assertTrue(loaderHeaders["Range"] == nil && loaderHeaders["range"] == nil, "iOS native loader drops a Range copied from the page")
        assertEqual(loaderHeaders["Referer"], "https://cinejoy.pk/", "iOS native loader keeps Referer")

        if let ruleJSON = AdBlockerRules.buildContentRuleListJSON(),
           let ruleData = ruleJSON.data(using: .utf8),
           let ruleObjects = (try? JSONSerialization.jsonObject(with: ruleData)) as? [[String: Any]] {
            let hasMediaExemption = ruleObjects.contains { rule in
                let trigger = rule["trigger"] as? [String: Any]
                let action = rule["action"] as? [String: Any]
                return (trigger?["url-filter"] as? String)?.contains(NSRegularExpression.escapedPattern(for: ".m3u8")) == true &&
                    (action?["type"] as? String) == "ignore-previous-rules"
            }
            assertTrue(hasMediaExemption, "iOS content rule list exempts media extensions from path fragment blocks")
            let hasPipeAlternation = ruleObjects.contains { rule in
                let trigger = rule["trigger"] as? [String: Any]
                return (trigger?["url-filter"] as? String)?.contains("|") == true
            }
            assertTrue(!hasPipeAlternation, "iOS content rule list contains zero pipe alternations")
            if let store = WKContentRuleListStore.default() {
                var compileDone = false
                var compiledList: WKContentRuleList?
                var compileErr: Error?
                let testRuleId = "cinejoy_ios_test_rules_\(UUID().uuidString)"
                store.compileContentRuleList(forIdentifier: testRuleId, encodedContentRuleList: ruleJSON) { list, err in
                    compiledList = list
                    compileErr = err
                    compileDone = true
                }
                let deadline = Date().addingTimeInterval(10.0)
                while !compileDone && Date() < deadline {
                    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
                }
                store.removeContentRuleList(forIdentifier: testRuleId) { _ in }
                assertTrue(compileDone && compileErr == nil && compiledList != nil, "iOS WKContentRuleListStore compiles rule list cleanly")
            } else {
                assertTrue(false, "iOS WKContentRuleListStore.default() available")
            }
        } else {
            assertTrue(false, "iOS content rule list JSON parses for media exemption check")
        }

        assertTrue(CineJoyWebScripts.documentEndSource.contains("window.__cinejoyReleaseMedia"), "iOS documentEndSource defines __cinejoyReleaseMedia in defaultClient world")
        assertTrue(CineJoyWebScripts.documentEndSource.contains("window.__cinejoyResumeMedia"), "iOS documentEndSource defines __cinejoyResumeMedia in defaultClient world")
        assertTrue(CineJoyWebScripts.documentEndSource.contains("window.__cinejoyClampResumeTime"), "iOS documentEndSource clamps the resume position before the end")
        assertTrue(CineJoyWebScripts.documentEndSource.contains("__cj_content_ready"), "iOS documentEndSource bridges __cj_content_ready across worlds")
        assertTrue(CineJoyWebScripts.documentEndSource.contains("openNativePlayer"), "iOS documentEndSource wires openNativePlayer bridge message")
        assertTrue(CineJoyWebScripts.documentStartSource.contains("pictureInPictureEnabled"), "iOS documentStartSource polyfills pictureInPictureEnabled")
        assertTrue(CineJoyWebScripts.documentStartSource.contains("pictureInPictureElement"), "iOS documentStartSource polyfills pictureInPictureElement")
        assertTrue(CineJoyWebScripts.documentStartSource.contains("exitPictureInPicture"), "iOS documentStartSource polyfills exitPictureInPicture")
        assertTrue(CineJoyWebScripts.documentStartSource.contains("webkitSetPresentationMode"), "iOS documentStartSource bridges requestPictureInPicture to webkitSetPresentationMode")
        assertTrue(CineJoyWebScripts.documentStartSource.contains("_cjPipHandled"), "iOS documentStartSource guards PiP click fallback against double-toggle")
        assertTrue(CineJoyWebScripts.documentStartSource.contains("mayTogglePip"), "iOS PiP needs a playing video")
        assertTrue(CineJoyWebScripts.documentStartSource.contains("addTextTrack"), "iOS PiP window gets the page subtitles")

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
        var pauses = PauseMemory()
        pauses.failed(at: 100)
        assertTrue(!pauses.reconnect(), "a playing video plays on after a reconnect")
        pauses.playerChanged(paused: true, itemReady: true, at: 200)
        pauses.failed(at: 200.2)
        assertTrue(!pauses.reconnect(), "the stop that comes with the failure is not a pause by you")
        pauses.failed(at: 205)
        assertTrue(!pauses.reconnect(), "a second failure right after does not turn it into one")
        pauses.playerChanged(paused: true, itemReady: false, at: 207)
        assertTrue(!pauses.reconnect(), "a broken player falling still is not a pause by you")
        pauses.failed(at: 300)
        pauses.playerChanged(paused: true, itemReady: true, at: 303)
        assertTrue(pauses.reconnect(), "a pause pressed while it waits to reconnect is kept")
        pauses.failed(at: 310)
        assertTrue(pauses.reconnect() && !pauses.resumesAfterCall(at: 311), "it is still kept after the next failure and a call")
        pauses.playerChanged(paused: false, itemReady: true, at: 320)
        assertTrue(!pauses.reconnect() && pauses.resumesAfterCall(at: 321), "pressing play ends the pause")
        pauses.playerChanged(paused: true, itemReady: true, at: 400)
        pauses.failed(at: 460)
        assertTrue(pauses.reconnect(), "a video you paused before the connection dropped stays paused")
        pauses = PauseMemory()
        pauses.stopped(at: 500)
        assertTrue(!pauses.resumesAfterCall(at: 510), "a video the app stopped in the background does not start after a call")
        let offline = NSError(domain: "AVFoundationErrorDomain", code: -11800, userInfo: [NSUnderlyingErrorKey: URLError(.notConnectedToInternet) as NSError])
        assertTrue(PlaybackRetryRule.isNetworkError(offline), "a wrapped offline error counts as network trouble")
        assertTrue(PlaybackRetryRule.isNetworkError(URLError(.cannotFindHost)), "no address counts as network trouble")
        assertTrue(PlaybackRetryRule.isNetworkError(URLError(.resourceUnavailable)), "a busy server counts as network trouble")
        assertTrue(!PlaybackRetryRule.isNetworkError(URLError(.badServerResponse)) && PlaybackRetryRule.isRefused(URLError(.badServerResponse)), "a refusal is not network trouble")
        assertTrue(!PlaybackRetryRule.isNetworkError(NSError(domain: "AVFoundationErrorDomain", code: -1009)), "codes from other domains do not count")
        assertTrue(!PlaybackRetryRule.isNetworkError(nil) && !PlaybackRetryRule.isRefused(nil), "no error is neither")
        assertTrue([408, 429, 500, 503].allSatisfy(PlaybackRetryRule.isTemporaryStatus) && ![200, 401, 403, 404, 410].contains(where: PlaybackRetryRule.isTemporaryStatus), "only busy answers are temporary")
        assertTrue(PlaybackRetryRule.delaySeconds(attempt: 2, network: false) == 2.0 && PlaybackRetryRule.delaySeconds(attempt: 3, network: false) == nil, "other errors give up after three tries")
        let waits = (0..<100).compactMap { PlaybackRetryRule.delaySeconds(attempt: $0, network: true) }
        assertTrue(Array(waits.prefix(5)) == [1, 2, 4, 8, 8] && waits.reduce(0, +) >= 300, "network trouble is retried for at least five minutes")
        let listId = AdBlockerRules.ruleListIdentifier()
        assertTrue(listId.hasPrefix(AdBlockerRules.ruleListPrefix) && listId == AdBlockerRules.ruleListIdentifier(), "the block list name is stable")
        assertEqual(AdBlockerRules.staleRuleListIdentifiers(["cinejoy-adblock-rules-v3", "cinejoy-adblock-rules-v4", listId, "other"], current: listId), ["cinejoy-adblock-rules-v3", "cinejoy-adblock-rules-v4"], "old block lists are cleaned up")

        print("ALL IOS SWIFT TESTS PASSED")
    }
}
