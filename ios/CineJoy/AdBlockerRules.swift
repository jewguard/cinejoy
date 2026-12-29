import Darwin
import Foundation
import Security
import WebKit

enum AdBlockerRules {

    static let ruleListPrefix = "cinejoy-adblock-rules-"
    private static let ruleFormat = "5"

    static let blockedHosts: Set<String> = [
        "a.wing.st",
        "plausible.io",
        "doubleclick.net",
        "googlesyndication.com",
        "googleadservices.com",
        "google-analytics.com",
        "googletagmanager.com",
        "googletagservices.com",
        "adservice.google.com",
        "adnxs.com",
        "adsrvr.org",
        "amazon-adsystem.com",
        "criteo.com",
        "criteo.net",
        "taboola.com",
        "outbrain.com",
        "mgid.com",
        "revcontent.com",
        "rubiconproject.com",
        "pubmatic.com",
        "openx.net",
        "casalemedia.com",
        "smartadserver.com",
        "popads.net",
        "popcash.net",
        "propellerads.com",
        "propellerclick.com",
        "exoclick.com",
        "exosrv.com",
        "juicyads.com",
        "trafficjunky.com",
        "trafficstars.com",
        "adsterra.com",
        "highperformanceformat.com",
        "highcpmgate.com",
        "profitablegatecpm.com",
        "effectivegatecpm.com",
        "topcreativeformat.com",
        "acscdn.com",
        "onclickalgo.com",
        "onclickmax.com",
        "onclkds.com",
        "adcash.com",
        "admaven.com",
        "hilltopads.net",
        "clickadu.com",
        "monetag.com",
        "alwingulla.com",
        "dolohen.com",
        "histats.com",
        "mc.yandex.ru",
        "connect.facebook.net",
        "hotjar.com",
        "clarity.ms",
        "sentry.io",
        "mixpanel.com",
        "segment.io",
        "amplitude.com",
        "scorecardresearch.com",
        "quantserve.com",
        "chartbeat.com",
        "bidgear.com",
        "adskeeper.com",
        "realsrv.com",
        "tsyndicate.com",
        "tsyndicate.net",
        "adtng.com",
        "wpadmngr.com"
    ]

    static let blockedPathFragments: [String] = [
        "/pagead/",
        "/popunder",
        "/adserver/",
        "popads.js",
        "/adframe",
        "/vast.xml"
    ]

    static let mediaExtensions: [String] = [
        ".m3u8",
        ".ts",
        ".m4s",
        ".mp4",
        ".vtt",
        ".srt",
        ".aac",
        ".key"
    ]

    static let allowedServiceExactHosts: [String] = [
        "cinejoy.pk",
        "www.cinejoy.pk",
        "api2.wing.st",
        "server2.wing.st",
        "lists2.wing.st",
        "subs2.wing.st",
        "imdb2.wing.st",
        "trailers.wing.st",
        "recaps.wing.st",
        "accounts.google.com",
        "appleid.apple.com",
        "github.com",
        "discord.com",
        "cdn.discordapp.com",
        "api.introdb.app",
        "api.theintrodb.org"
    ]

    static let allowedServiceSuffixHosts: [String] = [
        "themoviedb.org",
        "tmdb.org",
        "cloudflare.com",
        "cloudflarecaptcha.com",
        "dnstest.dev",
        "ddos-guard.net",
        "hcaptcha.com",
        "recaptcha.net",
        "trakt.tv",
        "simkl.com"
    ]

    static func isContactMail(_ url: URL?) -> Bool {
        return url?.absoluteString.lowercased() == "mailto:contact@cinejoy.pk"
    }

    private static let youTubePageHosts: Set<String> = ["youtube.com", "www.youtube.com", "m.youtube.com"]

    static func youTubeVideoPage(_ url: URL?) -> URL? {
        guard let url = url,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.user == nil, parts.password == nil, parts.port == nil,
              let host = parts.host, youTubePageHosts.contains(host), parts.percentEncodedPath == "/watch",
              let id = parts.percentEncodedQuery?.split(separator: "&").first(where: { $0.hasPrefix("v=") })?.dropFirst(2),
              id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil else {
            return nil
        }
        return URL(string: "https://www.youtube.com/watch?v=\(id)")
    }

    private static let allowedServiceExactHostSet: Set<String> = Set(allowedServiceExactHosts)

    private static let allowedMediaHeaderKeys: [String: String] = [
        "referer": "Referer",
        "origin": "Origin",
        "user-agent": "User-Agent",
        "accept": "Accept",
        "accept-language": "Accept-Language",
        "range": "Range"
    ]

    static func hasRawUserInfo(_ url: URL) -> Bool {
        if url.user != nil || url.password != nil {
            return true
        }
        let abs = url.absoluteString
        guard let schemeRange = abs.range(of: "://") else {
            return false
        }
        let rest = abs[schemeRange.upperBound...]
        let authorityEnd = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
        return rest[..<authorityEnd].contains("@")
    }

    private static func isDisallowedIPv4(_ addr: UInt32) -> Bool {
        let a = (addr >> 24) & 0xFF
        let b = (addr >> 16) & 0xFF
        let c = (addr >> 8) & 0xFF
        if a == 0 || a == 10 || a == 127 {
            return true
        }
        if a == 100 && b >= 64 && b <= 127 {
            return true
        }
        if a == 169 && b == 254 {
            return true
        }
        if a == 172 && b >= 16 && b <= 31 {
            return true
        }
        if a == 192 && b == 0 && (c == 0 || c == 2) {
            return true
        }
        if a == 192 && b == 168 {
            return true
        }
        if a == 198 && (b == 18 || b == 19) {
            return true
        }
        if a == 198 && b == 51 && c == 100 {
            return true
        }
        if a == 203 && b == 0 && c == 113 {
            return true
        }
        if a >= 224 {
            return true
        }
        return false
    }

    private static func parseNonStandardIPv4(_ host: String) -> UInt32? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty && parts.count <= 4 else {
            return nil
        }
        var vals: [UInt64] = []
        vals.reserveCapacity(parts.count)
        for part in parts {
            guard !part.isEmpty else { return nil }
            let lower = part.lowercased()
            let parsed: UInt64?
            if lower.hasPrefix("0x") {
                let hexBody = String(lower.dropFirst(2))
                guard !hexBody.isEmpty else { return nil }
                parsed = UInt64(hexBody, radix: 16)
            } else if lower.hasPrefix("0") && lower.count > 1 {
                let octBody = String(lower.dropFirst(1))
                guard octBody.allSatisfy({ $0 >= "0" && $0 <= "7" }) else { return nil }
                parsed = UInt64(octBody, radix: 8)
            } else {
                guard lower.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
                parsed = UInt64(lower, radix: 10)
            }
            guard let v = parsed else { return nil }
            vals.append(v)
        }
        switch vals.count {
        case 1:
            guard vals[0] <= 0xFFFF_FFFF else { return nil }
            return UInt32(vals[0])
        case 2:
            guard vals[0] <= 0xFF && vals[1] <= 0xFF_FFFF else { return nil }
            return UInt32((vals[0] << 24) | vals[1])
        case 3:
            guard vals[0] <= 0xFF && vals[1] <= 0xFF && vals[2] <= 0xFFFF else { return nil }
            return UInt32((vals[0] << 24) | (vals[1] << 16) | vals[2])
        case 4:
            guard vals.allSatisfy({ $0 <= 0xFF }) else { return nil }
            return UInt32((vals[0] << 24) | (vals[1] << 16) | (vals[2] << 8) | vals[3])
        default:
            return nil
        }
    }

    private static func isDisallowedMediaHost(_ rawHost: String) -> Bool {
        var host = rawHost.lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        while host.hasSuffix(".") {
            host.removeLast()
        }
        if host.isEmpty || host.contains("%") {
            return true
        }
        if host == "localhost" ||
            host.hasSuffix(".localhost") ||
            host.hasSuffix(".local") ||
            host.hasSuffix(".localdomain") ||
            host.hasSuffix(".internal") ||
            host.hasSuffix(".home.arpa") {
            return true
        }
        var addr4 = in_addr()
        if inet_pton(AF_INET, host, &addr4) == 1 {
            return isDisallowedIPv4(UInt32(bigEndian: addr4.s_addr))
        }
        if let shorthandIp = parseNonStandardIPv4(host) {
            return isDisallowedIPv4(shorthandIp)
        }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, host, &addr6) == 1 {
            let bytes = withUnsafeBytes(of: &addr6) { Array($0) }
            return isDisallowedIPv6Bytes(bytes)
        }
        return false
    }

    private static func isDisallowedIPv6Bytes(_ bytes: [UInt8]) -> Bool {
        if bytes.count != 16 {
            return true
        }
        let isUnspecified = bytes.allSatisfy { $0 == 0 }
        let isLoopback = bytes[0..<15].allSatisfy { $0 == 0 } && bytes[15] == 1
        let isLinkLocal = bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80
        let isSiteLocal = bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0xC0
        let isUniqueLocal = (bytes[0] & 0xFE) == 0xFC
        let isMulticast = bytes[0] == 0xFF
        let isDiscard = bytes[0] == 0x01 && bytes[1] == 0x00 && bytes[2..<8].allSatisfy { $0 == 0 }
        let isDoc = bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x0D && bytes[3] == 0xB8
        if isUnspecified || isLoopback || isLinkLocal || isSiteLocal || isUniqueLocal || isMulticast || isDiscard || isDoc {
            return true
        }
        if bytes[0] == 0x20 && bytes[1] == 0x02 {
            let sixToFour = (UInt32(bytes[2]) << 24) |
                (UInt32(bytes[3]) << 16) |
                (UInt32(bytes[4]) << 8) |
                UInt32(bytes[5])
            if isDisallowedIPv4(sixToFour) {
                return true
            }
        }
        let isV4Mapped = bytes[0..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xFF && bytes[11] == 0xFF
        let isV4Compat = bytes[0..<12].allSatisfy { $0 == 0 }
        let isNat64 = bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xFF && bytes[3] == 0x9B &&
            bytes[4..<12].allSatisfy { $0 == 0 }
        let isLocalNat64 = bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xFF && bytes[3] == 0x9B &&
            bytes[4] == 0x00 && bytes[5] == 0x01 && bytes[6..<12].allSatisfy { $0 == 0 }
        if isV4Mapped || isV4Compat || isNat64 || isLocalNat64 {
            let mapped = (UInt32(bytes[12]) << 24) |
                (UInt32(bytes[13]) << 16) |
                (UInt32(bytes[14]) << 8) |
                UInt32(bytes[15])
            return isDisallowedIPv4(mapped)
        }
        return false
    }

    static func isDisallowedIPAddress(_ address: String) -> Bool {
        var host = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") && host.count >= 2 {
            host = String(host.dropFirst().dropLast())
        }
        while host.hasSuffix(".") {
            host.removeLast()
        }
        if host.isEmpty || host.contains("%") {
            return true
        }
        var addr4 = in_addr()
        if inet_pton(AF_INET, host, &addr4) == 1 {
            return isDisallowedIPv4(UInt32(bigEndian: addr4.s_addr))
        }
        if let shorthandIp = parseNonStandardIPv4(host) {
            return isDisallowedIPv4(shorthandIp)
        }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, host, &addr6) == 1 {
            let bytes = withUnsafeBytes(of: &addr6) { Array($0) }
            return isDisallowedIPv6Bytes(bytes)
        }
        return true
    }

    static func resolveHostIPs(_ host: String) -> [String] {
        var clean = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("[") && clean.hasSuffix("]") && clean.count >= 2 {
            clean = String(clean.dropFirst().dropLast())
        }
        while clean.hasSuffix(".") {
            clean.removeLast()
        }
        guard !clean.isEmpty, !clean.contains("%") else {
            return []
        }
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(clean, nil, &hints, &res) == 0, let first = res else {
            return []
        }
        defer { freeaddrinfo(res) }
        var out: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let current = cursor {
            if let sa = current.pointee.ai_addr {
                if sa.pointee.sa_family == sa_family_t(AF_INET) {
                    var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                        out.append(String(cString: buf))
                    }
                } else if sa.pointee.sa_family == sa_family_t(AF_INET6) {
                    let scopeId = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_scope_id }
                    if scopeId != 0 {
                        return ["fe80::1%scoped"]
                    }
                    var addr6 = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                    var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                    if inet_ntop(AF_INET6, &addr6, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil {
                        out.append(String(cString: buf))
                    }
                }
            }
            cursor = current.pointee.ai_next
        }
        return out
    }

    static func resolveAndValidatePublicHost(
        _ host: String,
        resolver: ((String) -> [String])? = nil
    ) -> Bool {
        guard !isDisallowedMediaHost(host) else {
            return false
        }
        let ips = (resolver ?? resolveHostIPs)(host)
        guard !ips.isEmpty else {
            return false
        }
        return ips.allSatisfy { !isDisallowedIPAddress($0) }
    }

    static func sanitizeMediaHeaders(_ raw: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        for (rawKey, rawVal) in raw {
            if out.count >= 8 {
                break
            }
            let trimmedKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedVal = rawVal.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty,
                  trimmedKey.count <= 64,
                  !trimmedVal.isEmpty,
                  trimmedVal.count <= 512,
                  let canonicalKey = allowedMediaHeaderKeys[trimmedKey.lowercased()] else {
                continue
            }
            let keyClean = trimmedKey.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F }
            let valClean = trimmedVal.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F }
            if keyClean && valClean {
                out[canonicalKey] = trimmedVal
            }
        }
        return out
    }

    static func isCineJoyHost(_ host: String?) -> Bool {
        guard let rawHost = host else {
            return false
        }
        var normalized = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while normalized.hasSuffix(".") {
            normalized.removeLast()
        }
        guard !normalized.isEmpty else {
            return false
        }
        return normalized == "cinejoy.pk" || normalized == "www.cinejoy.pk"
    }

    private static func hostMatchesDomain(_ host: String, domain: String) -> Bool {
        return host == domain || host.hasSuffix("." + domain)
    }

    static func isAllowedServiceHost(_ host: String?) -> Bool {
        guard let rawHost = host else {
            return false
        }
        var normalized = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while normalized.hasSuffix(".") {
            normalized.removeLast()
        }
        guard !normalized.isEmpty, !isDisallowedMediaHost(normalized) else {
            return false
        }
        if hostMatchesDomain(normalized, domain: "a.wing.st") {
            return false
        }
        if allowedServiceExactHostSet.contains(normalized) {
            return true
        }
        for domain in allowedServiceSuffixHosts {
            if hostMatchesDomain(normalized, domain: domain) {
                return true
            }
        }
        return false
    }

    static func isAllowedSubframeHost(_ host: String?) -> Bool {
        guard let rawHost = host else {
            return false
        }
        var normalized = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while normalized.hasSuffix(".") {
            normalized.removeLast()
        }
        guard !normalized.isEmpty, !isDisallowedMediaHost(normalized) else {
            return false
        }
        return normalized == "cinejoy.pk" ||
            normalized == "www.cinejoy.pk" ||
            hostMatchesDomain(normalized, domain: "challenges.cloudflare.com") ||
            hostMatchesDomain(normalized, domain: "cloudflarecaptcha.com") ||
            hostMatchesDomain(normalized, domain: "ddos-guard.net") ||
            hostMatchesDomain(normalized, domain: "hcaptcha.com") ||
            hostMatchesDomain(normalized, domain: "recaptcha.net") ||
            hostMatchesDomain(normalized, domain: "youtube.com") ||
            hostMatchesDomain(normalized, domain: "youtube-nocookie.com")
    }

    static func isCineJoyHttpsURL(_ url: URL?) -> Bool {
        guard let url = url,
              !hasRawUserInfo(url),
              url.scheme?.lowercased() == "https",
              isCineJoyHost(url.host) else {
            return false
        }
        if let port = url.port, port != 443 {
            return false
        }
        return true
    }

    static func isAllowedNavigationURL(_ url: URL?, isMainFrame: Bool) -> Bool {
        guard let url = url else {
            return false
        }
        let raw = url.absoluteString
        if raw == "about:blank" {
            return true
        }
        if !isMainFrame && raw == "about:srcdoc" {
            return true
        }
        guard !hasRawUserInfo(url),
              url.scheme?.lowercased() == "https",
              let host = url.host,
              !host.isEmpty,
              !isDisallowedMediaHost(host),
              !isBlocked(url) else {
            return false
        }
        if let port = url.port, port != 443 {
            return false
        }
        if isMainFrame {
            return isAllowedServiceHost(host)
        }
        return isAllowedSubframeHost(host)
    }

    static func isAllowedMediaURL(_ urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              !hasRawUserInfo(url),
              url.scheme?.lowercased() == "https",
              let host = url.host,
              !isDisallowedMediaHost(host),
              !isBlocked(url) else {
            return false
        }
        if let port = url.port, port != 443 {
            return false
        }
        return true
    }

    private static func matchesBlockedDomain(_ host: String) -> Bool {
        var current = host
        while !current.isEmpty {
            if blockedHosts.contains(current) {
                return true
            }
            guard let dotIndex = current.firstIndex(of: ".") else {
                break
            }
            current = String(current[current.index(after: dotIndex)...])
        }
        return false
    }

    static func isBlocked(_ url: URL?) -> Bool {
        guard let url = url, let rawHost = url.host else {
            return false
        }
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while host.hasSuffix(".") {
            host.removeLast()
        }
        guard !host.isEmpty else {
            return false
        }
        if hostMatchesDomain(host, domain: "a.wing.st") {
            return true
        }
        if isAllowedServiceHost(host) {
            return false
        }
        if matchesBlockedDomain(host) {
            return true
        }
        let path = url.path.lowercased()
        for ext in mediaExtensions where path.hasSuffix(ext) {
            return false
        }
        let fullTarget = url.absoluteString.lowercased()
        for fragment in blockedPathFragments where fullTarget.contains(fragment) {
            return true
        }
        return false
    }

    static func buildContentRuleListJSON() -> String? {
        var rules: [[String: Any]] = []
        for fragment in blockedPathFragments {
            let escaped = NSRegularExpression.escapedPattern(for: fragment)
            let rule: [String: Any] = [
                "trigger": [
                    "url-filter": escaped
                ],
                "action": [
                    "type": "block"
                ]
            ]
            rules.append(rule)
        }
        for ext in mediaExtensions.sorted() {
            let escaped = NSRegularExpression.escapedPattern(for: ext)
            for suffix in ["[?#]", "$"] {
                let rule: [String: Any] = [
                    "trigger": [
                        "url-filter": "^https?://[^?#]+" + escaped + suffix
                    ],
                    "action": [
                        "type": "ignore-previous-rules"
                    ]
                ]
                rules.append(rule)
            }
        }
        for domain in blockedHosts.sorted() {
            let escaped = NSRegularExpression.escapedPattern(for: domain)
            for suffix in ["[/:?#]", "$"] {
                let rule: [String: Any] = [
                    "trigger": [
                        "url-filter": "^https?://([^/]+\\.)?" + escaped + suffix
                    ],
                    "action": [
                        "type": "block"
                    ]
                ]
                rules.append(rule)
            }
        }
        for exact in allowedServiceExactHosts {
            let escaped = NSRegularExpression.escapedPattern(for: exact)
            for suffix in ["[/:?#]", "$"] {
                let rule: [String: Any] = [
                    "trigger": [
                        "url-filter": "^https?://" + escaped + suffix
                    ],
                    "action": [
                        "type": "ignore-previous-rules"
                    ]
                ]
                rules.append(rule)
            }
        }
        for base in allowedServiceSuffixHosts {
            let escaped = NSRegularExpression.escapedPattern(for: base)
            for suffix in ["[/:?#]", "$"] {
                let rule: [String: Any] = [
                    "trigger": [
                        "url-filter": "^https?://([^/]+\\.)?" + escaped + suffix
                    ],
                    "action": [
                        "type": "ignore-previous-rules"
                    ]
                ]
                rules.append(rule)
            }
        }
        guard let jsonData = try? JSONSerialization.data(withJSONObject: rules, options: []) else {
            return nil
        }
        return String(data: jsonData, encoding: .utf8)
    }

    static func ruleListFingerprint() -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        let groups = [
            [ruleFormat],
            blockedPathFragments,
            mediaExtensions.sorted(),
            blockedHosts.sorted(),
            allowedServiceExactHosts,
            allowedServiceSuffixHosts
        ]
        for group in groups {
            for item in group {
                for byte in item.utf8 {
                    hash = (hash ^ UInt64(byte)) &* 0x100000001b3
                }
                hash = (hash ^ 0x1f) &* 0x100000001b3
            }
            hash = (hash ^ 0x1e) &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    static func ruleListIdentifier() -> String {
        return ruleListPrefix + ruleListFingerprint()
    }

    static func staleRuleListIdentifiers(_ all: [String], current: String) -> [String] {
        return all.filter { $0.hasPrefix(ruleListPrefix) && $0 != current }
    }

    static func loadContentRuleList(
        store: WKContentRuleListStore = WKContentRuleListStore.default(),
        completion: @escaping (WKContentRuleList?) -> Void
    ) {
        let identifier = ruleListIdentifier()
        store.lookUpContentRuleList(forIdentifier: identifier) { list, _ in
            if let list = list {
                DispatchQueue.main.async {
                    completion(list)
                }
                return
            }
            compileContentRuleList(store: store, identifier: identifier, completion: completion)
        }
    }

    private static func compileContentRuleList(
        store: WKContentRuleListStore,
        identifier: String,
        completion: @escaping (WKContentRuleList?) -> Void
    ) {
        guard let jsonString = buildContentRuleListJSON() else {
            DispatchQueue.main.async {
                completion(nil)
            }
            return
        }
        store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: jsonString) { list, error in
            DispatchQueue.main.async {
                completion(error == nil ? list : nil)
                guard error == nil else { return }
                store.getAvailableContentRuleListIdentifiers { all in
                    for old in staleRuleListIdentifiers(all ?? [], current: identifier) {
                        store.removeContentRuleList(forIdentifier: old) { _ in }
                    }
                }
            }
        }
    }
}

enum BridgeTokenValidator {

    static func generateTokenHex() -> String? {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return nil
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count else {
            return false
        }
        var diff: UInt8 = 0
        for idx in 0..<aBytes.count {
            diff |= (aBytes[idx] ^ bBytes[idx])
        }
        return diff == 0
    }

    static func validateCall(
        providedToken: String?,
        expectedToken: String?,
        topFrameURL: URL?,
        isMainFrame: Bool
    ) -> Bool {
        guard isMainFrame,
              AdBlockerRules.isCineJoyHttpsURL(topFrameURL),
              let expected = expectedToken, !expected.isEmpty,
              let provided = providedToken, !provided.isEmpty else {
            return false
        }
        return constantTimeEquals(provided, expected)
    }

    static func isRecentUserGesture(
        lastInputTime: TimeInterval,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime,
        maxAge: TimeInterval = 2.5
    ) -> Bool {
        guard lastInputTime > 0, maxAge > 0 else {
            return false
        }
        let elapsed = now - lastInputTime
        return elapsed >= 0 && elapsed <= maxAge
    }
}
