import Foundation
import WebKit

enum AdBlockerRules {

    static let blockedHosts: Set<String> = []

    static let blockedPathFragments: [String] = []

    static let mediaExtensions: [String] = [
        ".m3u8",
        ".mp4",
        ".ts",
        ".vtt",
        ".srt"
    ]

    static let allowedServiceExactHosts: [String] = [
        "server2.wing.st",
        "lists2.wing.st",
        "api2.wing.st",
        "feb2.wing.st",
        "imdb2.wing.st",
        "trailers.wing.st",
        "dnstest.dev",
        "check.ddos-guard.net"
    ]

    static let allowedServiceSuffixHosts: [String] = [
        "cinejoy.pk",
        "challenges.cloudflare.com",
        "cloudflarecaptcha.com",
        "tmdb.org"
    ]

    static func isCineJoyHost(_ host: String?) -> Bool {
        guard let host = host, !host.isEmpty else {
            return false
        }
        let normalized = host.lowercased()
        return normalized == "cinejoy.pk" || normalized.hasSuffix(".cinejoy.pk")
    }

    static func isAllowedServiceHost(_ host: String?) -> Bool {
        guard let host = host, !host.isEmpty else {
            return false
        }
        return true
    }

    static func isCineJoyHttpsURL(_ url: URL?) -> Bool {
        guard let url = url,
              url.scheme?.lowercased() == "https",
              isCineJoyHost(url.host) else {
            return false
        }
        return true
    }

    static func isAllowedNavigationURL(_ url: URL?, isMainFrame: Bool) -> Bool {
        guard let url = url else {
            return false
        }
        if url.absoluteString == "about:blank" {
            return true
        }
        guard url.scheme?.lowercased() == "https",
              !isBlocked(url) else {
            return false
        }
        if isMainFrame {
            return isAllowedServiceHost(url.host)
        }
        return true
    }

    static func isAllowedMediaURL(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString),
              url.scheme?.lowercased() == "https",
              let host = url.host,
              !host.isEmpty,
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
        WKContentRuleListStore.default().removeContentRuleList(forIdentifier: "cinejoy-adblock-rules-v3") { _ in
            DispatchQueue.main.async {
                completion(nil)
            }
        }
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
}
