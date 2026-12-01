import Foundation

enum CrashGuard {
    static let homeURL = URL(string: "https://cinejoy.pk")!
    private static let lastUrlKey = "cinejoy_last_valid_url"

    static func install() {
        signal(SIGPIPE, SIG_IGN)
    }

    static func saveLastURL(_ urlString: String?) {
        guard let raw = urlString, !raw.isEmpty, raw != "about:blank",
              let url = URL(string: raw),
              AdBlockerRules.isCineJoyHttpsURL(url) else {
            return
        }
        UserDefaults.standard.set(raw, forKey: lastUrlKey)
    }

    static func consumeRecoveryURL() -> URL {
        if let saved = UserDefaults.standard.string(forKey: lastUrlKey),
           let url = URL(string: saved),
           AdBlockerRules.isCineJoyHttpsURL(url) {
            return url
        }
        return homeURL
    }
}
