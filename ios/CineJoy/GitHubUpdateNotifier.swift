import Foundation

enum IOSUpdateCheckStatus: String {
    case available
    case downloading
    case upToDate = "up_to_date"
    case rateLimited = "rate_limited"
    case error
}

struct IOSUpdateCheckResult {
    let status: IOSUpdateCheckStatus
    let notice: IOSUpdateNotice?
    let message: String
    let retryAfterSeconds: TimeInterval?

    func toResultJSON() -> String? {
        var obj: [String: Any] = [
            "status": status.rawValue,
            "message": message
        ]
        if let retry = retryAfterSeconds, retry > 0 {
            obj["retryAfterSeconds"] = Int(ceil(retry))
        }
        if let notice = notice {
            obj["banner"] = [
                "version": notice.version,
                "mode": "download",
                "added": notice.added,
                "fixed": notice.fixed,
                "removed": notice.removed
            ] as [String: Any]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let raw = String(data: data, encoding: .utf8) else {
            return nil
        }
        return GitHubUpdateNotifier.escapeJSONForJS(raw)
    }
}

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
    private let stateLock = NSLock()
    private var buffer = Data()
    private var statusCode = 0
    private var responseEtag: String?
    private var failed = false
    private var completed = false
    private let onComplete: (Int, Data?, String?) -> Void

    init(maxBytes: Int, onComplete: @escaping (Int, Data?, String?) -> Void) {
        self.maxBytes = maxBytes
        self.onComplete = onComplete
        super.init()
    }

    private func finishOnce(session: URLSession, status: Int, data: Data?, etag: String?) {
        stateLock.lock()
        if completed {
            stateLock.unlock()
            return
        }
        completed = true
        stateLock.unlock()
        session.finishTasksAndInvalidate()
        onComplete(status, data, etag)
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
            stateLock.lock()
            failed = true
            stateLock.unlock()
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
            stateLock.lock()
            failed = true
            stateLock.unlock()
            completionHandler(.cancel)
            return
        }
        let etag = http.value(forHTTPHeaderField: "ETag")?.trimmingCharacters(in: .whitespacesAndNewlines)
        stateLock.lock()
        statusCode = http.statusCode
        responseEtag = etag
        stateLock.unlock()
        if http.statusCode == 304 || http.statusCode == 403 || http.statusCode == 429 {
            completionHandler(.allow)
            return
        }
        guard http.statusCode == 200,
              response.expectedContentLength <= Int64(maxBytes) else {
            stateLock.lock()
            failed = true
            stateLock.unlock()
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        stateLock.lock()
        if buffer.count + data.count > maxBytes {
            failed = true
            stateLock.unlock()
            dataTask.cancel()
            return
        }
        buffer.append(data)
        stateLock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        stateLock.lock()
        let isFailed = failed
        let code = statusCode
        let etag = responseEtag
        let payload = buffer
        stateLock.unlock()
        if error != nil || isFailed {
            finishOnce(session: session, status: code == 403 || code == 429 ? code : 0, data: nil, etag: nil)
        } else if code == 304 || code == 403 || code == 429 {
            finishOnce(session: session, status: code, data: nil, etag: etag)
        } else if code == 200 && !payload.isEmpty {
            finishOnce(session: session, status: 200, data: payload, etag: etag)
        } else {
            finishOnce(session: session, status: 0, data: nil, etag: nil)
        }
    }
}

final class GitHubUpdateNotifier {
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/jewguard/cinejoy/releases/latest")!
    static let fallbackReleasesPageURL = URL(string: "https://github.com/jewguard/cinejoy/releases/latest")!
    static let maxMetadataBytes = 1024 * 1024
    static let initialCheckDelaySeconds: TimeInterval = 4.5
    static let periodicCheckIntervalSeconds: TimeInterval = 20.0 * 60.0
    static let manualCheckCooldownSeconds: TimeInterval = 12.0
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
    private var lastManualCheckAt: TimeInterval?
    private var activeCheckUsedEtag = false
    private var pendingCompletions: [(Bool, (IOSUpdateCheckResult) -> Void)] = []
    private(set) var latestNotice: IOSUpdateNotice?
    private(set) var lastAvailableReleaseURL: URL?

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

    private static func containsDisallowedPercentEncoding(_ raw: String) -> Bool {
        let utf8 = Array(raw.utf8)
        var i = 0
        while i + 2 < utf8.count {
            if utf8[i] == 0x25 {
                let h1 = utf8[i + 1]
                let h2 = utf8[i + 2]
                if let b1 = hexDigitValue(h1), let b2 = hexDigitValue(h2) {
                    let byte = (b1 << 4) | b2
                    if byte <= 0x20 || byte == 0x7F || byte == 0x5C {
                        return true
                    }
                }
            }
            i += 1
        }
        return false
    }

    private static func hexDigitValue(_ ch: UInt8) -> UInt8? {
        if ch >= 0x30 && ch <= 0x39 { return ch - 0x30 }
        if ch >= 0x41 && ch <= 0x46 { return ch - 0x41 + 10 }
        if ch >= 0x61 && ch <= 0x66 { return ch - 0x61 + 10 }
        return nil
    }

    static func isAllowedReleasePageURL(_ url: URL) -> Bool {
        let abs = url.absoluteString
        let lowerAbs = abs.lowercased()
        guard abs.hasPrefix("https://github.com/jewguard/cinejoy/releases/"),
              !abs.contains(".."),
              !lowerAbs.contains("%2e%2e"),
              !lowerAbs.contains("%2e."),
              !lowerAbs.contains(".%2e"),
              !containsDisallowedPercentEncoding(abs),
              !AdBlockerRules.hasRawUserInfo(url),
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
            !containsDisallowedPercentEncoding(url.path) &&
            lowerPath.hasPrefix("/jewguard/cinejoy/releases/") &&
            stdPath.hasPrefix("/jewguard/cinejoy/releases/")
    }

    static func isAllowedAPIURL(_ url: URL) -> Bool {
        guard !AdBlockerRules.hasRawUserInfo(url),
              url.user == nil,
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
        let queued = pendingCompletions
        activeTask = nil
        activeSession = nil
        pendingCompletions = []
        lock.unlock()
        task?.cancel()
        sess?.invalidateAndCancel()
        if !queued.isEmpty {
            let res = IOSUpdateCheckResult(status: .error, notice: nil, message: "Update check cancelled.", retryAfterSeconds: nil)
            DispatchQueue.main.async {
                for (_, cb) in queued {
                    cb(res)
                }
            }
        }
    }

    func checkForUpdate(completion: @escaping (IOSUpdateNotice?) -> Void) {
        checkForUpdateDetailed(manual: false) { result in
            if result.status == .available, let notice = result.notice {
                completion(notice)
            }
        }
    }

    func checkForUpdateDetailed(manual: Bool, completion: @escaping (IOSUpdateCheckResult) -> Void) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if isCancelled {
            lock.unlock()
            let cancelledRes = IOSUpdateCheckResult(status: .error, notice: nil, message: "Update check unavailable.", retryAfterSeconds: nil)
            DispatchQueue.main.async { completion(cancelledRes) }
            return
        }
        if isChecking {
            pendingCompletions.append((manual, completion))
            lock.unlock()
            return
        }
        if manual, let prevCheck = lastManualCheckAt, (now - prevCheck) < Self.manualCheckCooldownSeconds {
            let remaining = Self.manualCheckCooldownSeconds - (now - prevCheck)
            lock.unlock()
            let limitedRes = IOSUpdateCheckResult(
                status: .rateLimited,
                notice: nil,
                message: "Please wait before checking again.",
                retryAfterSeconds: remaining
            )
            DispatchQueue.main.async { completion(limitedRes) }
            return
        }
        isChecking = true
        if manual {
            lastManualCheckAt = now
        }
        let sentEtag: String? = (!manual) ? activeEtagForRequest() : nil
        activeCheckUsedEtag = (sentEtag != nil)
        pendingCompletions.append((manual, completion))
        lock.unlock()

        var request = URLRequest(url: Self.latestReleaseAPIURL)
        request.timeoutInterval = 12
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("CineJoy-iOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        if let etag = sentEtag {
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
            let existingNotice = self.latestNotice
            let completions = self.pendingCompletions
            let usedEtag = self.activeCheckUsedEtag
            self.activeCheckUsedEtag = false
            self.isChecking = false
            self.activeTask = nil
            self.activeSession = nil
            self.pendingCompletions = []
            self.lock.unlock()

            let dispatchAll: ([(IOSUpdateCheckResult) -> Void], IOSUpdateCheckResult) -> Void = { list, result in
                DispatchQueue.main.async {
                    for cb in list {
                        cb(result)
                    }
                }
            }

            if cancelled {
                dispatchAll(completions.map { $0.1 }, IOSUpdateCheckResult(status: .error, notice: nil, message: "Update check cancelled.", retryAfterSeconds: nil))
                return
            }
            if statusCode == 304 {
                let manualWaiters = completions.filter { $0.0 }.map { $0.1 }
                let autoWaiters = completions.filter { !$0.0 }.map { $0.1 }
                if !autoWaiters.isEmpty {
                    if let cached = existingNotice {
                        dispatchAll(autoWaiters, IOSUpdateCheckResult(status: .available, notice: cached, message: "Update available.", retryAfterSeconds: nil))
                    } else {
                        dispatchAll(autoWaiters, IOSUpdateCheckResult(status: .upToDate, notice: nil, message: "You're up to date.", retryAfterSeconds: nil))
                    }
                }
                if !manualWaiters.isEmpty {
                    if usedEtag {
                        for idx in manualWaiters.indices {
                            self.checkForUpdateDetailed(manual: true, completion: manualWaiters[idx])
                        }
                    } else if let cached = existingNotice {
                        dispatchAll(manualWaiters, IOSUpdateCheckResult(status: .available, notice: cached, message: "Update available.", retryAfterSeconds: nil))
                    } else {
                        dispatchAll(manualWaiters, IOSUpdateCheckResult(status: .upToDate, notice: nil, message: "You're up to date.", retryAfterSeconds: nil))
                    }
                }
                return
            }
            if statusCode == 403 || statusCode == 429 {
                dispatchAll(completions.map { $0.1 }, IOSUpdateCheckResult(status: .rateLimited, notice: nil, message: "Update server rate limit reached. Try again later.", retryAfterSeconds: nil))
                return
            }
            guard statusCode == 200,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                dispatchAll(completions.map { $0.1 }, IOSUpdateCheckResult(status: .error, notice: nil, message: "Unable to check for updates right now.", retryAfterSeconds: nil))
                return
            }
            if (json["draft"] as? Bool) == true || (json["prerelease"] as? Bool) == true {
                dispatchAll(completions.map { $0.1 }, IOSUpdateCheckResult(status: .upToDate, notice: nil, message: "You're up to date.", retryAfterSeconds: nil))
                return
            }
            guard let rawTag = json["tag_name"] as? String else {
                dispatchAll(completions.map { $0.1 }, IOSUpdateCheckResult(status: .error, notice: nil, message: "Unable to read update information.", retryAfterSeconds: nil))
                return
            }
            let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
            if !Self.isNewer(tag: tag, than: self.currentVersion) {
                self.saveEtag(responseEtag)
                self.setSessionEtag(responseEtag)
                dispatchAll(completions.map { $0.1 }, IOSUpdateCheckResult(status: .upToDate, notice: nil, message: "You're up to date.", retryAfterSeconds: nil))
                return
            }
            let version = String(tag.dropFirst())
            let wasDismissed = (self.defaults.string(forKey: Self.dismissedKey) == version)
            let anyManual = completions.contains(where: { $0.0 })
            if wasDismissed && !anyManual {
                self.saveEtag(responseEtag)
                self.setSessionEtag(responseEtag)
                dispatchAll(completions.map { $0.1 }, IOSUpdateCheckResult(status: .upToDate, notice: nil, message: "You're up to date.", retryAfterSeconds: nil))
                return
            }
            self.setSessionEtag(responseEtag)
            let candidateURL = URL(string: "https://github.com/jewguard/cinejoy/releases/tag/\(tag)")
            let pinnedTagURL = (candidateURL.flatMap { Self.isAllowedReleasePageURL($0) ? $0 : nil }) ?? Self.fallbackReleasesPageURL
            let body = (json["body"] as? String) ?? ""
            let (added, fixed, removed) = Self.parseShortChangelog(body)
            let notice = IOSUpdateNotice(
                version: version,
                releaseURL: pinnedTagURL,
                added: added,
                fixed: fixed,
                removed: removed
            )
            if anyManual && wasDismissed {
                self.defaults.removeObject(forKey: Self.dismissedKey)
            }
            DispatchQueue.main.async {
                self.lock.lock()
                let isNowCancelled = self.isCancelled
                if !isNowCancelled {
                    self.latestNotice = notice
                    self.lastAvailableReleaseURL = pinnedTagURL
                }
                self.lock.unlock()
                if isNowCancelled {
                    let cRes = IOSUpdateCheckResult(status: .error, notice: nil, message: "Update check cancelled.", retryAfterSeconds: nil)
                    for (_, cb) in completions {
                        cb(cRes)
                    }
                    return
                }
                for (reqManual, cb) in completions {
                    if wasDismissed && !reqManual {
                        cb(IOSUpdateCheckResult(status: .upToDate, notice: nil, message: "You're up to date.", retryAfterSeconds: nil))
                    } else {
                        cb(IOSUpdateCheckResult(status: .available, notice: notice, message: "Update available.", retryAfterSeconds: nil))
                    }
                }
            }
        }
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)
        lock.lock()
        if isCancelled {
            let queued = pendingCompletions
            pendingCompletions = []
            isChecking = false
            lock.unlock()
            session.invalidateAndCancel()
            let res = IOSUpdateCheckResult(status: .error, notice: nil, message: "Update check cancelled.", retryAfterSeconds: nil)
            DispatchQueue.main.async {
                for (_, cb) in queued {
                    cb(res)
                }
            }
            return
        }
        activeSession = session
        activeTask = task
        lock.unlock()
        task.resume()
    }
}
