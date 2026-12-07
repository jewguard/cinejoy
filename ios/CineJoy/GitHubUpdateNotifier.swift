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
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let raw = String(data: data, encoding: .utf8) else {
            return nil
        }
        return GitHubUpdateNotifier.escapeJSONForJS(raw)
    }
}

private final class BoundedJSONFetchDelegate: NSObject, URLSessionDataDelegate {
    private let maxBytes: Int
    private var buffer = Data()
    private var statusCode = 0
    private var responseEtag: String?
    private var failed = false
    private let onComplete: (Int, Data?, String?) -> Void

    init(maxBytes: Int, onComplete: @escaping (Int, Data?, String?) -> Void) {
        self.maxBytes = maxBytes
        self.onComplete = onComplete
        super.init()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if let url = request.url, GitHubUpdateNotifier.isAllowedAPIURL(url) {
            completionHandler(request)
        } else {
            failed = true
            completionHandler(nil)
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse,
              let url = http.url,
              GitHubUpdateNotifier.isAllowedAPIURL(url) else {
            failed = true
            completionHandler(.cancel)
            return
        }
        statusCode = http.statusCode
        responseEtag = http.value(forHTTPHeaderField: "ETag")?.trimmingCharacters(in: .whitespacesAndNewlines)
        if http.statusCode == 304 {
            completionHandler(.allow)
            return
        }
        guard http.statusCode == 200,
              response.expectedContentLength <= Int64(maxBytes) else {
            failed = true
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if buffer.count + data.count > maxBytes {
            failed = true
            dataTask.cancel()
            return
        }
        buffer.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate() }
        if error != nil || failed {
            onComplete(0, nil, nil)
        } else if statusCode == 304 {
            onComplete(304, nil, responseEtag)
        } else if statusCode == 200 && !buffer.isEmpty {
            onComplete(200, buffer, responseEtag)
        } else {
            onComplete(0, nil, nil)
        }
    }
}

final class GitHubUpdateNotifier {
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/jewguard/cinejoy/releases/latest")!
    static let fallbackReleasesPageURL = URL(string: "https://github.com/jewguard/cinejoy/releases/latest")!
    static let maxMetadataBytes = 1024 * 1024
    static let initialCheckDelaySeconds: TimeInterval = 4.5
    static let periodicCheckIntervalSeconds: TimeInterval = 20.0 * 60.0
    private static let dismissedKey = "cinejoy_ios_dismissed_update_version"
    private static let etagVersionKey = "cinejoy_ios_release_etag_version"
    private static let etagValueKey = "cinejoy_ios_release_etag_value"

    private let currentVersion: String
    private let defaults: UserDefaults
    private let lock = NSLock()
    private var isChecking = false
    private var isCancelled = false
    private var activeTask: URLSessionDataTask?
    private var activeSession: URLSession?
    private var sessionEtag: String?
    private(set) var latestNotice: IOSUpdateNotice?

    init(
        currentVersion: String = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.9",
        defaults: UserDefaults = .standard
    ) {
        self.currentVersion = currentVersion
        self.defaults = defaults
    }

    static func escapeJSONForJS(_ raw: String) -> String {
        return raw
            .replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: ">", with: "\\u003e")
            .replacingOccurrences(of: "&", with: "\\u0026")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    static func isAllowedReleasePageURL(_ url: URL) -> Bool {
        let abs = url.absoluteString
        guard abs.hasPrefix("https://github.com/jewguard/cinejoy/releases/"),
              !abs.contains(".."),
              url.user == nil,
              url.password == nil,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com" else {
            return false
        }
        if let port = url.port, port != 443 {
            return false
        }
        for scalar in abs.unicodeScalars {
            if scalar.value <= 0x20 || scalar.value == 0x7F || scalar == "\\" {
                return false
            }
        }
        for scalar in url.path.unicodeScalars {
            if scalar.value <= 0x20 || scalar.value == 0x7F || scalar == "\\" {
                return false
            }
        }
        let lowerPath = url.path.lowercased()
        let stdPath = url.standardized.path.lowercased()
        return !lowerPath.contains("..") &&
            lowerPath.hasPrefix("/jewguard/cinejoy/releases/") &&
            stdPath.hasPrefix("/jewguard/cinejoy/releases/")
    }

    static func isAllowedAPIURL(_ url: URL) -> Bool {
        guard url.user == nil,
              url.password == nil,
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        if let port = url.port, port != 443 {
            return false
        }
        return host == "api.github.com" || host == "github.com"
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

    static func parseShortChangelog(_ markdown: String) -> (added: [String], fixed: [String], removed: [String]) {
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

    func storedEtagIfValid() -> String? {
        guard defaults.string(forKey: Self.etagVersionKey) == currentVersion else {
            return nil
        }
        let val = defaults.string(forKey: Self.etagValueKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (val?.isEmpty == false) ? val : nil
    }

    func saveEtag(_ etag: String?) {
        guard let etag = etag?.trimmingCharacters(in: .whitespacesAndNewlines), !etag.isEmpty else {
            return
        }
        defaults.set(currentVersion, forKey: Self.etagVersionKey)
        defaults.set(etag, forKey: Self.etagValueKey)
    }

    func setSessionEtag(_ etag: String?) {
        guard let trimmed = etag?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return
        }
        lock.lock()
        sessionEtag = trimmed
        lock.unlock()
    }

    func activeEtagForRequest() -> String? {
        lock.lock()
        let memEtag = sessionEtag
        lock.unlock()
        if let memEtag = memEtag, !memEtag.isEmpty {
            return memEtag
        }
        return storedEtagIfValid()
    }

    func dismissCurrentNotice() {
        lock.lock()
        let version = latestNotice?.version
        latestNotice = nil
        lock.unlock()
        if let version = version {
            defaults.set(version, forKey: Self.dismissedKey)
        }
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        isChecking = false
        let task = activeTask
        let sess = activeSession
        activeTask = nil
        activeSession = nil
        lock.unlock()
        task?.cancel()
        sess?.invalidateAndCancel()
    }

    func checkForUpdate(completion: @escaping (IOSUpdateNotice?) -> Void) {
        lock.lock()
        if isCancelled || isChecking {
            lock.unlock()
            return
        }
        isChecking = true
        lock.unlock()

        var request = URLRequest(url: Self.latestReleaseAPIURL)
        request.timeoutInterval = 12
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("CineJoy-iOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        if let etag = activeEtagForRequest() {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20

        let delegate = BoundedJSONFetchDelegate(maxBytes: Self.maxMetadataBytes) { [weak self] statusCode, data, responseEtag in
            guard let self = self else { return }
            self.lock.lock()
            let cancelled = self.isCancelled
            self.isChecking = false
            self.activeTask = nil
            self.activeSession = nil
            self.lock.unlock()
            if cancelled || statusCode == 304 {
                return
            }
            guard statusCode == 200,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return
            }
            if (json["draft"] as? Bool) == true || (json["prerelease"] as? Bool) == true {
                return
            }
            guard let tag = json["tag_name"] as? String else {
                return
            }
            if !Self.isNewer(tag: tag, than: self.currentVersion) {
                self.saveEtag(responseEtag)
                self.setSessionEtag(responseEtag)
                return
            }
            let version = String(tag.dropFirst())
            if self.defaults.string(forKey: Self.dismissedKey) == version {
                self.saveEtag(responseEtag)
                self.setSessionEtag(responseEtag)
                return
            }
            self.setSessionEtag(responseEtag)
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
                self.lock.lock()
                let isNowCancelled = self.isCancelled
                if !isNowCancelled {
                    self.latestNotice = notice
                }
                self.lock.unlock()
                if !isNowCancelled {
                    completion(notice)
                }
            }
        }
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)
        lock.lock()
        if isCancelled {
            lock.unlock()
            session.invalidateAndCancel()
            return
        }
        activeSession = session
        activeTask = task
        lock.unlock()
        task.resume()
    }
}
