import Foundation
import WebKit

enum AdBlockerRules {

    private static let legacyRuleListIdentifier = "cinejoy-adblock-rules-v3"
    private static let legacyMigrationKey = "cinejoy_removed_legacy_rules_v3"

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
              url.user == nil,
              url.password == nil,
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
        let raw = url.absoluteString
        if raw == "about:blank" {
            return true
        }
        if !isMainFrame && raw == "about:srcdoc" {
            return true
        }
        guard url.user == nil,
              url.password == nil,
              url.scheme?.lowercased() == "https",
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
              url.user == nil,
              url.password == nil,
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
