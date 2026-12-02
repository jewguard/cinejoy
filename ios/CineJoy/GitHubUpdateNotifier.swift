import Foundation

struct IOSUpdateNotice {
    let version: String
    let releaseURL: URL
    let added: [String]
    let fixed: [String]
    let removed: [String]

    func toBannerJSON() -> String? {
        let obj: [String: Any] = [
            "version": version,
            "mode": "download",
            "added": added,
            "fixed": fixed,
            "removed": removed
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}

private final class BoundedJSONFetchDelegate: NSObject, URLSessionDataDelegate {
    private let maxBytes: Int
    private var buffer = Data()
    private var exceeded = false
    private let onComplete: (Data?) -> Void

    init(maxBytes: Int, onComplete: @escaping (Data?) -> Void) {
        self.maxBytes = maxBytes
        self.onComplete = onComplete
        super.init()
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              response.expectedContentLength <= Int64(maxBytes) else {
            exceeded = true
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if buffer.count + data.count > maxBytes {
            exceeded = true
            dataTask.cancel()
            return
        }
        buffer.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate() }
        if error != nil || exceeded || buffer.isEmpty {
            onComplete(nil)
        } else {
            onComplete(buffer)
        }
    }
}

final class GitHubUpdateNotifier {
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/jewguard/cinejoy/releases/latest")!
    static let fallbackReleasesPageURL = URL(string: "https://github.com/jewguard/cinejoy/releases/latest")!
    static let maxMetadataBytes = 1024 * 1024
    static let initialCheckDelaySeconds: TimeInterval = 1.5
    static let periodicCheckIntervalSeconds: TimeInterval = 45.0 * 60.0
    private static let dismissedKey = "cinejoy_ios_dismissed_update_version"

    private let currentVersion: String
    private(set) var latestNotice: IOSUpdateNotice?

    init(currentVersion: String = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.3") {
        self.currentVersion = currentVersion
    }

    static func parseSemVer(_ raw: String, requireVPrefix: Bool) -> (Int, Int, Int)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var body = trimmed
        if requireVPrefix {
            guard body.hasPrefix("v") else { return nil }
            body = String(body.dropFirst())
        } else if body.hasPrefix("v") {
            body = String(body.dropFirst())
        }
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let major = Int(parts[0]),
              let minor = Int(parts[1]),
              let patch = Int(parts[2]),
              major >= 0, minor >= 0, patch >= 0 else {
            return nil
        }
        return (major, minor, patch)
    }

    static func isNewer(tag: String, than current: String) -> Bool {
        guard let cand = parseSemVer(tag, requireVPrefix: true),
              let curr = parseSemVer(current, requireVPrefix: false) else {
            return false
        }
        if cand.0 != curr.0 { return cand.0 > curr.0 }
        if cand.1 != curr.1 { return cand.1 > curr.1 }
        return cand.2 > curr.2
    }

    static func parseShortChangelog(_ markdown: String) -> ([String], [String], [String]) {
        var added: [String] = []
        var fixed: [String] = []
        var removed: [String] = []
        var section = ""
        for rawLine in markdown.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let lower = line.lowercased()
            if lower.hasPrefix("### ") || lower.hasPrefix("## ") {
                let heading = lower.drop(while: { $0 == "\u{23}" }).trimmingCharacters(in: .whitespaces)
                if heading.hasPrefix("added") {
                    section = "added"
                } else if heading.hasPrefix("fixed") {
                    section = "fixed"
                } else if heading.hasPrefix("removed") {
                    section = "removed"
                } else {
                    section = ""
                }
                continue
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                let text = String(line.dropFirst(2))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(90)
                if text.isEmpty { continue }
                switch section {
                case "added":
                    if added.count < 3 { added.append(String(text)) }
                case "fixed":
                    if fixed.count < 3 { fixed.append(String(text)) }
                case "removed":
                    if removed.count < 3 { removed.append(String(text)) }
                default:
                    break
                }
            }
        }
        return (added, fixed, removed)
    }

    func dismissCurrentNotice() {
        guard let version = latestNotice?.version else { return }
        UserDefaults.standard.set(version, forKey: Self.dismissedKey)
        latestNotice = nil
    }

    func checkForUpdate(completion: @escaping (IOSUpdateNotice?) -> Void) {
        var request = URLRequest(url: Self.latestReleaseAPIURL)
        request.timeoutInterval = 12
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("CineJoy-iOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20

        let delegate = BoundedJSONFetchDelegate(maxBytes: Self.maxMetadataBytes) { [weak self] data in
            guard let self = self,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return
            }
            if (json["draft"] as? Bool) == true || (json["prerelease"] as? Bool) == true {
                return
            }
            guard let tag = json["tag_name"] as? String,
                  Self.isNewer(tag: tag, than: self.currentVersion) else {
                return
            }
            let version = String(tag.dropFirst())
            if UserDefaults.standard.string(forKey: Self.dismissedKey) == version {
                return
            }
            let pinnedTagURL = URL(string: "https://github.com/jewguard/cinejoy/releases/tag/\(tag)")
                ?? Self.fallbackReleasesPageURL
            let body = (json["body"] as? String) ?? ""
            let (added, fixed, removed) = Self.parseShortChangelog(body)
            let notice = IOSUpdateNotice(
                version: version,
                releaseURL: pinnedTagURL,
                added: added,
                fixed: fixed,
                removed: removed
            )
            DispatchQueue.main.async {
                self.latestNotice = notice
                completion(notice)
            }
        }
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        session.dataTask(with: request).resume()
    }
}
