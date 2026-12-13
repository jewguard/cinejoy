import Darwin
import Foundation
import WebKit

enum AdBlockerRules {

    private static let legacyRuleListIdentifier = "cinejoy-adblock-rules-v3"
    private static let legacyMigrationKey = "cinejoy_removed_legacy_rules_v3"
    private static let allowedMediaHeaderKeys: [String: String] = [
        "referer": "Referer",
        "origin": "Origin",
        "user-agent": "User-Agent",
        "accept": "Accept",
        "accept-language": "Accept-Language"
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
        }
        return false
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
        return normalized == "cinejoy.pk" ||
            normalized == "www.cinejoy.pk" ||
            hostMatchesDomain(normalized, domain: "wing.st") ||
            hostMatchesDomain(normalized, domain: "themoviedb.org") ||
            hostMatchesDomain(normalized, domain: "tmdb.org") ||
            hostMatchesDomain(normalized, domain: "cloudflare.com") ||
            hostMatchesDomain(normalized, domain: "cloudflarecaptcha.com") ||
            hostMatchesDomain(normalized, domain: "dnstest.dev") ||
            hostMatchesDomain(normalized, domain: "ddos-guard.net") ||
            hostMatchesDomain(normalized, domain: "hcaptcha.com") ||
            hostMatchesDomain(normalized, domain: "recaptcha.net") ||
            normalized == "accounts.google.com" ||
            normalized == "appleid.apple.com" ||
            normalized == "github.com" ||
            normalized == "discord.com" ||
            normalized == "cdn.discordapp.com" ||
            normalized == "api.introdb.app" ||
            normalized == "api.theintrodb.org"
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
        if isMainFrame {
            return isAllowedServiceHost(host)
        }
        return true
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
        return true
    }

    static func isBlocked(_ url: URL?) -> Bool {
        return false
    }

    static func buildContentRuleListJSON() -> String? {
        return nil
    }

    static func compileContentRuleList(completion: @escaping (WKContentRuleList?) -> Void) {
        if UserDefaults.standard.bool(forKey: legacyMigrationKey) {
            DispatchQueue.main.async {
                completion(nil)
            }
            return
        }
        WKContentRuleListStore.default().removeContentRuleList(forIdentifier: legacyRuleListIdentifier) { _ in
            UserDefaults.standard.set(true, forKey: legacyMigrationKey)
            DispatchQueue.main.async {
                completion(nil)
            }
        }
    }
}
