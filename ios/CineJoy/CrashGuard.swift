import Foundation

enum CrashGuard {
    static let homeURL = URL(string: "https://cinejoy.pk")!
    private static let lastUrlKey = "cinejoy_last_valid_url"

    static func install() {
        signal(SIGPIPE, SIG_IGN)
    }

    static func saveLastURL(_ urlString: String?, defaults: UserDefaults = .standard) {
        guard let raw = urlString, !raw.isEmpty, raw != "about:blank",
              let url = URL(string: raw),
              AdBlockerRules.isCineJoyHttpsURL(url) else {
            return
        }
        defaults.set(raw, forKey: lastUrlKey)
    }

    static func clearRecoveryURL(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: lastUrlKey)
    }

    static func consumeRecoveryURL(defaults: UserDefaults = .standard) -> URL {
        let saved = defaults.string(forKey: lastUrlKey)
        defaults.removeObject(forKey: lastUrlKey)
        if let saved = saved,
           let url = URL(string: saved),
           AdBlockerRules.isCineJoyHttpsURL(url) {
            return url
        }
        return homeURL
    }
}
