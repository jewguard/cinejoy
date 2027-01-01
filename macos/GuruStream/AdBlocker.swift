import Foundation
import WebKit

/// Network-level ad and tracker blocking (WebKit content rules) plus top-level navigation policy.
enum AdBlocker {

    static let allowedTopDomains = ["gurustreams.vercel.app", "ani.pm"]

    // Any host label starting with one of these is treated as an embed host.
    static let embedLabelPrefixes = ["bingeapi", "vidsrc"]

    static let blockedDomains = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com",
        "google-analytics.com", "googletagmanager.com", "googletagservices.com",
        "adservice.google.com", "adnxs.com", "adsrvr.org", "amazon-adsystem.com",
        "criteo.com", "criteo.net", "taboola.com", "outbrain.com", "mgid.com",
        "revcontent.com", "rubiconproject.com", "pubmatic.com", "openx.net",
        "casalemedia.com", "smartadserver.com", "popads.net", "popcash.net",
        "propellerads.com", "propellerclick.com", "exoclick.com", "exosrv.com",
        "juicyads.com", "trafficjunky.com", "trafficstars.com", "adsterra.com",
        "highperformanceformat.com", "highcpmgate.com", "profitablegatecpm.com",
        "effectivegatecpm.com", "topcreativeformat.com", "acscdn.com",
        "onclickalgo.com", "onclickmax.com", "onclkds.com", "adcash.com",
        "admaven.com", "hilltopads.net", "clickadu.com", "monetag.com",
        "alwingulla.com", "dolohen.com", "histats.com", "hotjar.com",
        "clarity.ms", "mixpanel.com", "segment.io", "amplitude.com",
        "scorecardresearch.com", "quantserve.com", "chartbeat.com", "bidgear.com",
        "adskeeper.com", "realsrv.com", "tsyndicate.com", "tsyndicate.net",
        "adtng.com", "wpadmngr.com",
    ]

    static let blockedPathFragments = [
        "/pagead/", "/popunder", "/adserver/", "popads.js", "/adframe", "/vast.xml",
    ]

    static func host(of url: URL) -> String {
        (url.host ?? "").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    private static func domainMatch(_ host: String, _ domain: String) -> Bool {
        host == domain || host.hasSuffix("." + domain)
    }

    static func isBlocked(_ url: URL) -> Bool {
        let host = host(of: url)
        if !host.isEmpty && blockedDomains.contains(where: { domainMatch(host, $0) }) {
            return true
        }
        let path = url.path.lowercased()
        return blockedPathFragments.contains { path.contains($0) }
    }

    static func isAllowedTopLevel(_ url: URL) -> Bool {
        let scheme = (url.scheme ?? "").lowercased()
        if ["about", "data", "blob"].contains(scheme) {
            return true
        }
        guard scheme == "http" || scheme == "https" else {
            return false  // intent://, market://, mailto:, custom protocols
        }
        let host = host(of: url)
        if host.isEmpty {
            return false
        }
        if allowedTopDomains.contains(where: { domainMatch(host, $0) }) {
            return true
        }
        return host.split(separator: ".").contains { label in
            embedLabelPrefixes.contains { label.hasPrefix($0) }
        }
    }

    static func allowsNavigation(to url: URL, mainFrame: Bool) -> Bool {
        if mainFrame {
            return isAllowedTopLevel(url) && !isBlocked(url)
        }
        let scheme = (url.scheme ?? "").lowercased()
        let webScheme = scheme == "http" || scheme == "https" || scheme == "about" || scheme == "data" || scheme == "blob"
        return webScheme && !isBlocked(url)
    }

    /// Compiles the ad-block rules with WebKit's native content blocker and installs them on the controller.
    static func installContentRules(into controller: WKUserContentController, completion: @escaping () -> Void) {
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "gurustream-ads",
            encodedContentRuleList: contentRulesJSON()
        ) { list, error in
            if let list = list {
                controller.add(list)
            } else {
                NSLog("GuruStream: ad-block rules failed to compile: \(String(describing: error))")
            }
            DispatchQueue.main.async(execute: completion)
        }
    }

    static func contentRulesJSON() -> String {
        var rules: [[String: Any]] = []
        for domain in blockedDomains {
            let filter = "^[a-z]+://([^/]+\\.)?" + NSRegularExpression.escapedPattern(for: domain) + "[:/?]"
            rules.append(["trigger": ["url-filter": filter], "action": ["type": "block"]])
        }
        for fragment in blockedPathFragments {
            rules.append([
                "trigger": ["url-filter": NSRegularExpression.escapedPattern(for: fragment)],
                "action": ["type": "block"],
            ])
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules, options: []),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }
}
