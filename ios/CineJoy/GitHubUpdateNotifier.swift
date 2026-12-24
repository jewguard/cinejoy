import CryptoKit
import Foundation

enum IOSUpdateSource: String {
    case github = "github"
    case gitea = "gitea"
    case offline = "offline"
    case none = ""

    var displayLabel: String {
        switch self {
        case .github: return "GitHub"
        case .gitea: return "Mirror (git.jewguard.dev)"
        case .offline: return "Offline"
        case .none: return "Not checked yet"
        }
    }
}

enum IOSUpdateCheckStatus: String {
    case available
    case downloading
    case upToDate = "up_to_date"
    case rateLimited = "rate_limited"
    case offline
    case error
}

struct IOSUpdateCheckResult {
    let status: IOSUpdateCheckStatus
    let notice: IOSUpdateNotice?
    let message: String
    let retryAfterSeconds: TimeInterval?
    let source: IOSUpdateSource
    let currentVersion: String
    let latestVersion: String?
    let lastCheckedAtMs: Int64

    init(
        status: IOSUpdateCheckStatus,
        notice: IOSUpdateNotice?,
        message: String,
        retryAfterSeconds: TimeInterval? = nil,
        source: IOSUpdateSource = .none,
        currentVersion: String = "",
        latestVersion: String? = nil,
        lastCheckedAtMs: Int64 = 0
    ) {
        self.status = status
        self.notice = notice
        self.message = message
        self.retryAfterSeconds = retryAfterSeconds
        self.source = source
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.lastCheckedAtMs = lastCheckedAtMs
    }

    func toResultJSON() -> String? {
        var obj: [String: Any] = [
            "status": status.rawValue,
            "message": message,
            "source": source.rawValue,
            "sourceLabel": source.displayLabel
        ]
        if !currentVersion.isEmpty {
            obj["currentVersion"] = currentVersion
        }
        if let latest = latestVersion, !latest.isEmpty {
            obj["latestVersion"] = latest
        }
        if lastCheckedAtMs > 0 {
            obj["lastCheckedAtMs"] = lastCheckedAtMs
        }
        if let retry = retryAfterSeconds, retry > 0 {
            obj["retryAfterSeconds"] = Int(ceil(retry))
        }
        if let notice = notice {
            obj["banner"] = [
                "version": notice.version,
                "mode": "download",
                "source": notice.source.rawValue,
                "sourceLabel": notice.source.displayLabel,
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
    let source: IOSUpdateSource

    init(
        version: String,
        releaseURL: URL,
        added: [String],
        fixed: [String],
        removed: [String],
        source: IOSUpdateSource = .github
    ) {
        self.version = version
        self.releaseURL = releaseURL
        self.added = added
        self.fixed = fixed
        self.removed = removed
        self.source = source
    }

    func toBannerJSON() -> String? {
        let obj: [String: Any] = [
            "version": version,
            "mode": "download",
            "source": source.rawValue,
            "sourceLabel": source.displayLabel,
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
    private let isAllowedURL: (URL) -> Bool

    init(maxBytes: Int, isAllowedURL: @escaping (URL) -> Bool = { GitHubUpdateNotifier.isAllowedAPIURL($0) }, onComplete: @escaping (Int, Data?, String?) -> Void) {
        self.maxBytes = maxBytes
        self.isAllowedURL = isAllowedURL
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
        if let url = request.url, isAllowedURL(url) {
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
              isAllowedURL(url) else {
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
        if http.statusCode == 304 || http.statusCode == 403 || http.statusCode == 429 ||
            http.statusCode == 404 || http.statusCode == 410 || http.statusCode == 451 ||
            http.statusCode >= 500 {
            if http.statusCode != 304 {
                completionHandler(.cancel)
                return
            }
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
        let isRecordedHttpError = code == 403 || code == 429 || code == 404 || code == 410 || code == 451 || code >= 500
        if isRecordedHttpError {
            finishOnce(session: session, status: code, data: nil, etag: etag)
        } else if error != nil || isFailed {
            finishOnce(session: session, status: 0, data: nil, etag: nil)
        } else if code == 304 {
            finishOnce(session: session, status: 304, data: nil, etag: etag)
        } else if code == 200 && !payload.isEmpty {
            finishOnce(session: session, status: 200, data: payload, etag: etag)
        } else {
            finishOnce(session: session, status: 0, data: nil, etag: nil)
        }
    }
}

final class GitHubUpdateNotifier {
    typealias MetadataFetcher = (URLRequest, @escaping (Int, Data?, String?) -> Void) -> Void

    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/jewguard/cinejoy/releases/latest")!
    static let latestGiteaReleaseAPIURL = URL(string: "https://git.jewguard.dev/api/v1/repos/admin/cinejoy/releases/latest")!
    static let fallbackReleasesPageURL = URL(string: "https://github.com/jewguard/cinejoy/releases/latest")!
    static let betaSiteURL = URL(string: "https://beta.jewguard.dev")!
    static let fallbackGiteaReleasesPageURL = URL(string: "https://git.jewguard.dev/admin/cinejoy/releases/latest")!
    static let giteaHost = "git.jewguard.dev"
    static let expectedAssetName = "cinejoy-ios.ipa"
    static let checksumsAssetName = "SHA256SUMS.txt"
    static let checksumsSignatureAssetName = "SHA256SUMS.txt.sig"
    static let sumsPublicKeyBase64 = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE0qnnxw5BjhhHWoI4cPifM263s4VB90dzl+vx8mPC84igyhXqxt6mdsMmOyrTMW9aJbl94kwhZo2PE2bHusyLRw=="

    static func verifySumsSignature(sumsData: Data, signatureText: String, publicKeyBase64: String) -> Bool {
        let trimmed = signatureText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4096,
              let keyData = Data(base64Encoded: publicKeyBase64),
              let sigData = Data(base64Encoded: trimmed),
              sigData.count >= 8, sigData.count <= 72, sigData.first == 0x30,
              let key = try? P256.Signing.PublicKey(derRepresentation: keyData),
              let signature = try? P256.Signing.ECDSASignature(derRepresentation: sigData) else {
            return false
        }
        return key.isValidSignature(signature, for: sumsData)
    }
    static let maxMetadataBytes = 1024 * 1024
    static let initialCheckDelaySeconds: TimeInterval = 4.5
    static let periodicCheckIntervalSeconds: TimeInterval = 20.0 * 60.0
    static let manualCheckCooldownSeconds: TimeInterval = 12.0
    static let allowedDownloadHosts: Set<String> = [
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com"
    ]
    private static let dismissedKey = "cinejoy_ios_dismissed_update_version"
    private static let etagVersionKey = "cinejoy_ios_release_etag_version"
    private static let etagValueKey = "cinejoy_ios_release_etag_value"

    private let currentVersion: String
    private let defaults: UserDefaults
    private let metadataFetcher: MetadataFetcher?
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
    var sumsPublicKeyOverride: String?
    private var _lastSource: IOSUpdateSource = .none
    private var _lastLatestVersion: String?
    private var _lastCheckedAtMs: Int64 = 0

    init(
        currentVersion: String = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0",
        defaults: UserDefaults = .standard,
        metadataFetcher: MetadataFetcher? = nil
    ) {
        self.currentVersion = currentVersion
        self.defaults = defaults
        self.metadataFetcher = metadataFetcher
    }

    var lastSource: IOSUpdateSource {
        lock.lock()
        defer { lock.unlock() }
        return _lastSource
    }

    var lastLatestVersion: String? {
        lock.lock()
        defer { lock.unlock() }
        return _lastLatestVersion
    }

    var lastCheckedAtMs: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return _lastCheckedAtMs
    }

    var installedVersion: String {
        return currentVersion
    }

    func buildSyncStateJSON(autoUpdateEnabled: Bool) -> String? {
        lock.lock()
        let src = _lastSource
        let latest = _lastLatestVersion
        let checkedMs = _lastCheckedAtMs
        lock.unlock()
        var obj: [String: Any] = [
            "autoUpdateEnabled": autoUpdateEnabled,
            "currentVersion": currentVersion,
            "source": src.rawValue,
            "sourceLabel": src.displayLabel,
            "lastCheckedAtMs": checkedMs
        ]
        if let latest = latest, !latest.isEmpty {
            obj["latestVersion"] = latest
        } else {
            obj["latestVersion"] = NSNull()
        }
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let raw = String(data: data, encoding: .utf8) else {
            return nil
        }
        return Self.escapeJSONForJS(raw)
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
        let hostLower = url.host?.lowercased() ?? ""
        let expectedPrefix: String
        let expectedPathPrefix: String
        if hostLower == giteaHost {
            expectedPrefix = "https://git.jewguard.dev/admin/cinejoy/releases/"
            expectedPathPrefix = "/admin/cinejoy/releases/"
        } else {
            expectedPrefix = "https://github.com/jewguard/cinejoy/releases/"
            expectedPathPrefix = "/jewguard/cinejoy/releases/"
        }
        guard abs.hasPrefix(expectedPrefix),
              !abs.contains(".."),
              !lowerAbs.contains("%2e%2e"),
              !lowerAbs.contains("%2e."),
              !lowerAbs.contains(".%2e"),
              !containsDisallowedPercentEncoding(abs),
              !AdBlockerRules.hasRawUserInfo(url),
              url.user == nil,
              url.password == nil,
              url.scheme?.lowercased() == "https",
              (hostLower == "github.com" || hostLower == giteaHost) else {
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
            lowerPath.hasPrefix(expectedPathPrefix) &&
            stdPath.hasPrefix(expectedPathPrefix)
    }

    static func isAllowedDownloadURL(_ url: URL, source: IOSUpdateSource? = nil) -> Bool {
        let abs = url.absoluteString
        let lowerAbs = abs.lowercased()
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
        let isGiteaURL: Bool
        if host == giteaHost {
            let lowerPath = url.path.lowercased()
            let cleanChars = !abs.contains("..") &&
                !lowerAbs.contains("%2e%2e") &&
                !lowerAbs.contains("%2e.") &&
                !lowerAbs.contains(".%2e") &&
                !containsDisallowedPercentEncoding(abs) &&
                abs.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value != 0x7F && $0 != "\\" })
            isGiteaURL = cleanChars &&
                (lowerPath.hasPrefix("/admin/cinejoy/releases/download/") || lowerPath.hasPrefix("/attachments/"))
        } else {
            isGiteaURL = false
        }
        if let src = source {
            if src == .gitea {
                return isGiteaURL
            }
            return allowedDownloadHosts.contains(host)
        }
        return allowedDownloadHosts.contains(host) || isGiteaURL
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
        if host == "api.github.com" || host == "github.com" {
            return true
        }
        if host == giteaHost {
            return url.path.lowercased().hasPrefix("/api/v1/repos/admin/cinejoy/releases")
        }
        return false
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
            let bare = lower.hasSuffix(":") ? String(lower.dropLast()).trimmingCharacters(in: .whitespaces) : lower
            if bare == "added" || bare == "fixed" || bare == "removed" {
                section = bare
                continue
            }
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

    func dismissCurrentNotice() {
        lock.lock()
        let version = latestNotice?.version
        latestNotice = nil
        lock.unlock()
        if let version = version {
            defaults.set(version, forKey: Self.dismissedKey)
        }
    }

    func nothingIsReady(_ result: IOSUpdateCheckResult) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return result.status == .upToDate && lastAvailableReleaseURL == nil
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
        let memEtag = (sessionEtag?.isEmpty == false) ? sessionEtag : nil
        let sentEtag: String? = (!manual) ? (memEtag ?? storedEtagIfValid()) : nil
        activeCheckUsedEtag = (sentEtag != nil)
        pendingCompletions.append((manual, completion))
        lock.unlock()

        startMetadataCheck(source: .github, sentEtag: sentEtag, retryAttempt: 0)
    }

    private func performMetadataRequest(
        _ request: URLRequest,
        downloadSource: IOSUpdateSource? = nil,
        completion: @escaping (Int, Data?, String?) -> Void
    ) {
        if let customFetcher = metadataFetcher {
            customFetcher(request, completion)
            return
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20

        let allowURL: (URL) -> Bool
        if let src = downloadSource {
            allowURL = { GitHubUpdateNotifier.isAllowedDownloadURL($0, source: src) }
        } else {
            allowURL = { GitHubUpdateNotifier.isAllowedAPIURL($0) }
        }
        let delegate = BoundedJSONFetchDelegate(maxBytes: Self.maxMetadataBytes, isAllowedURL: allowURL, onComplete: completion)
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)
        lock.lock()
        if isCancelled {
            let queued = pendingCompletions
            pendingCompletions = []
            isChecking = false
            activeCheckUsedEtag = false
            lock.unlock()
            session.invalidateAndCancel()
            let res = IOSUpdateCheckResult(
                status: .error,
                notice: nil,
                message: "Update check cancelled.",
                source: _lastSource,
                currentVersion: currentVersion,
                latestVersion: _lastLatestVersion,
                lastCheckedAtMs: _lastCheckedAtMs
            )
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

    private func fetchSmallAsset(_ url: URL, source: IOSUpdateSource, completion: @escaping (Data?) -> Void) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("CineJoy-iOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        performMetadataRequest(request, downloadSource: source) { statusCode, data, _ in
            if statusCode == 200, let body = data, !body.isEmpty, body.count <= Self.maxMetadataBytes {
                completion(body)
            } else {
                completion(nil)
            }
        }
    }

    private func verifySignedSums(
        sumsURL: URL,
        sigURL: URL,
        source: IOSUpdateSource,
        completion: @escaping (Bool?) -> Void
    ) {
        fetchSmallAsset(sumsURL, source: source) { [weak self] sumsData in
            guard let self = self else { return }
            guard let sums = sumsData else {
                completion(nil)
                return
            }
            self.fetchSmallAsset(sigURL, source: source) { [weak self] sigData in
                guard let self = self else { return }
                guard let sigBody = sigData, let sigText = String(data: sigBody, encoding: .utf8) else {
                    completion(nil)
                    return
                }
                let key = self.sumsPublicKeyOverride ?? Self.sumsPublicKeyBase64
                guard Self.verifySumsSignature(sumsData: sums, signatureText: sigText, publicKeyBase64: key) else {
                    completion(false)
                    return
                }
                guard let sumsText = String(data: sums, encoding: .utf8),
                      Self.sumsListsAsset(sumsText) else {
                    completion(nil)
                    return
                }
                completion(true)
            }
        }
    }

    static func sumsListsAsset(_ text: String) -> Bool {
        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let parts = rawLine.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2 else { continue }
            let hash = parts[0]
            var name = String(parts[1])
            if name.hasPrefix("*") {
                name.removeFirst()
            }
            if name == expectedAssetName && hash.count == 64 && hash.allSatisfy({ $0.isHexDigit }) {
                return true
            }
        }
        return false
    }

    private func finishVerificationFailed(source: IOSUpdateSource) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        lock.lock()
        let completions = pendingCompletions
        activeCheckUsedEtag = false
        isChecking = false
        activeTask = nil
        activeSession = nil
        pendingCompletions = []
        _lastSource = source
        _lastCheckedAtMs = nowMs
        let latest = _lastLatestVersion
        lock.unlock()

        let res = IOSUpdateCheckResult(
            status: .error,
            notice: nil,
            message: "Update verification failed.",
            source: source,
            currentVersion: currentVersion,
            latestVersion: latest,
            lastCheckedAtMs: nowMs
        )
        DispatchQueue.main.async {
            for (_, cb) in completions {
                cb(res)
            }
        }
    }

    private func startMetadataCheck(source: IOSUpdateSource, sentEtag: String?, retryAttempt: Int, priorVerificationFailed: Bool = false) {
        let isGithub = (source == .github)
        var request = URLRequest(url: isGithub ? Self.latestReleaseAPIURL : Self.latestGiteaReleaseAPIURL)
        request.timeoutInterval = 12
        request.setValue(isGithub ? "application/vnd.github+json" : "application/json", forHTTPHeaderField: "Accept")
        request.setValue("CineJoy-iOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        if isGithub, let etag = sentEtag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        performMetadataRequest(request) { [weak self] statusCode, data, responseEtag in
            guard let self = self else { return }

            self.lock.lock()
            let cancelled = self.isCancelled
            if cancelled {
                let queued = self.pendingCompletions
                self.pendingCompletions = []
                self.isChecking = false
                self.activeCheckUsedEtag = false
                self.activeTask = nil
                self.activeSession = nil
                let prevSrc = self._lastSource
                let prevLatest = self._lastLatestVersion
                let prevChecked = self._lastCheckedAtMs
                self.lock.unlock()
                let res = IOSUpdateCheckResult(
                    status: .error,
                    notice: nil,
                    message: "Update check cancelled.",
                    source: prevSrc,
                    currentVersion: self.currentVersion,
                    latestVersion: prevLatest,
                    lastCheckedAtMs: prevChecked
                )
                DispatchQueue.main.async {
                    for (_, cb) in queued {
                        cb(res)
                    }
                }
                return
            }
            self.lock.unlock()

            if isGithub && retryAttempt == 0 && (statusCode == 0 || statusCode >= 500) {
                self.startMetadataCheck(source: .github, sentEtag: sentEtag, retryAttempt: 1)
                return
            }

            let moveOn: (Bool) -> Void = { failedHere in
                if isGithub {
                    self.startMetadataCheck(source: .gitea, sentEtag: nil, retryAttempt: 0, priorVerificationFailed: failedHere)
                } else if failedHere {
                    self.finishVerificationFailed(source: .gitea)
                } else if priorVerificationFailed {
                    self.finishVerificationFailed(source: .github)
                } else {
                    self.finishOffline()
                }
            }

            if isGithub && statusCode == 304 {
                self.finishWithNotModified(responseEtag: responseEtag)
                return
            }

            if statusCode == 200,
               let payload = data,
               !payload.isEmpty,
               let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
               (json["draft"] as? Bool) != true,
               (json["prerelease"] as? Bool) != true,
               let rawTag = json["tag_name"] as? String {
                let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
                if Self.parseSemVer(tag, requireVPrefix: true) != nil {
                    let cleanVer = String(tag.dropFirst())
                    self.lock.lock()
                    let shownNotice = self.latestNotice
                    self.lock.unlock()
                    if !isGithub,
                       let kept = shownNotice,
                       Self.isNewer(tag: "v" + kept.version, than: self.currentVersion),
                       Self.isNewer(tag: "v" + kept.version, than: cleanVer) {
                        self.finishWithAvailableNotice(kept, source: .gitea, responseEtag: nil)
                        return
                    }
                    if !Self.isNewer(tag: tag, than: self.currentVersion) {
                        if priorVerificationFailed {
                            self.finishVerificationFailed(source: .github)
                            return
                        }
                        self.finishUpToDate(source: source, latestVersion: cleanVer, responseEtag: isGithub ? responseEtag : nil)
                        return
                    }
                    var assetsValid = false
                    var sumsURL: URL?
                    var sigURL: URL?
                    if let assets = json["assets"] as? [[String: Any]] {
                        var hasBinary = false
                        var hasSums = false
                        for asset in assets {
                            guard let name = asset["name"] as? String,
                                  let rawUrl = asset["browser_download_url"] as? String,
                                  let url = URL(string: rawUrl),
                                  Self.isAllowedDownloadURL(url, source: source) else {
                                continue
                            }
                            if name == Self.expectedAssetName {
                                hasBinary = true
                            } else if name == Self.checksumsAssetName {
                                hasSums = true
                                sumsURL = url
                            } else if name == Self.checksumsSignatureAssetName {
                                sigURL = url
                            }
                        }
                        assetsValid = hasBinary && hasSums
                    }
                    if assetsValid, let sums = sumsURL {
                        guard let sig = sigURL else {
                            moveOn(true)
                            return
                        }
                        self.verifySignedSums(sumsURL: sums, sigURL: sig, source: source) { verdict in
                            switch verdict {
                            case .some(true):
                                self.finishWithAvailableRelease(
                                    source: source,
                                    tag: tag,
                                    cleanVersion: cleanVer,
                                    json: json,
                                    responseEtag: isGithub ? responseEtag : nil
                                )
                            case .some(false):
                                moveOn(true)
                            case .none:
                                moveOn(false)
                            }
                        }
                        return
                    }
                }
            }

            moveOn(false)
        }
    }

    private func finishWithNotModified(responseEtag: String?) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        lock.lock()
        let existingNotice = latestNotice
        let completions = pendingCompletions
        let usedEtag = activeCheckUsedEtag
        activeCheckUsedEtag = false
        isChecking = false
        activeTask = nil
        activeSession = nil
        pendingCompletions = []
        _lastSource = .github
        _lastCheckedAtMs = nowMs
        if let n = existingNotice {
            _lastLatestVersion = n.version
        }
        let latest = _lastLatestVersion
        lock.unlock()

        if let etag = responseEtag {
            setSessionEtag(etag)
        }

        let dispatchAll: ([(IOSUpdateCheckResult) -> Void], IOSUpdateCheckResult) -> Void = { list, result in
            DispatchQueue.main.async {
                for cb in list {
                    cb(result)
                }
            }
        }
        let manualWaiters = completions.filter { $0.0 }.map { $0.1 }
        let autoWaiters = completions.filter { !$0.0 }.map { $0.1 }
        let dismissedVersion = defaults.string(forKey: Self.dismissedKey)
        let autoNotice = (existingNotice?.version == dismissedVersion) ? nil : existingNotice
        if !autoWaiters.isEmpty {
            if let cached = autoNotice {
                dispatchAll(autoWaiters, IOSUpdateCheckResult(status: .available, notice: cached, message: "Update available.", source: .github, currentVersion: currentVersion, latestVersion: cached.version, lastCheckedAtMs: nowMs))
            } else {
                dispatchAll(autoWaiters, IOSUpdateCheckResult(status: .upToDate, notice: nil, message: "You're up to date.", source: .github, currentVersion: currentVersion, latestVersion: latest, lastCheckedAtMs: nowMs))
            }
        }
        if !manualWaiters.isEmpty {
            if usedEtag {
                checkForUpdateDetailed(manual: true) { result in
                    dispatchAll(manualWaiters, result)
                }
            } else if let cached = existingNotice {
                dispatchAll(manualWaiters, IOSUpdateCheckResult(status: .available, notice: cached, message: "Update available.", source: .github, currentVersion: currentVersion, latestVersion: cached.version, lastCheckedAtMs: nowMs))
            } else {
                dispatchAll(manualWaiters, IOSUpdateCheckResult(status: .upToDate, notice: nil, message: "You're up to date.", source: .github, currentVersion: currentVersion, latestVersion: latest, lastCheckedAtMs: nowMs))
            }
        }
    }

    private func finishUpToDate(source: IOSUpdateSource, latestVersion: String, responseEtag: String?) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        if source == .github {
            saveEtag(responseEtag)
            setSessionEtag(responseEtag)
        }
        lock.lock()
        let completions = pendingCompletions
        activeCheckUsedEtag = false
        isChecking = false
        activeTask = nil
        activeSession = nil
        pendingCompletions = []
        _lastSource = source
        _lastLatestVersion = latestVersion
        _lastCheckedAtMs = nowMs
        if source == .github {
            latestNotice = nil
            lastAvailableReleaseURL = nil
        }
        lock.unlock()

        let res = IOSUpdateCheckResult(
            status: .upToDate,
            notice: nil,
            message: "You're up to date.",
            source: source,
            currentVersion: currentVersion,
            latestVersion: latestVersion,
            lastCheckedAtMs: nowMs
        )
        DispatchQueue.main.async {
            for (_, cb) in completions {
                cb(res)
            }
        }
    }

    private func finishWithAvailableRelease(
        source: IOSUpdateSource,
        tag: String,
        cleanVersion: String,
        json: [String: Any],
        responseEtag: String?
    ) {
        let baseReleasePage = (source == .gitea)
            ? "https://git.jewguard.dev/admin/cinejoy/releases/tag/\(tag)"
            : "https://github.com/jewguard/cinejoy/releases/tag/\(tag)"
        let fallbackPage = (source == .gitea) ? Self.fallbackGiteaReleasesPageURL : Self.fallbackReleasesPageURL
        let candidateURL = URL(string: baseReleasePage)
        let pinnedTagURL = (candidateURL.flatMap { Self.isAllowedReleasePageURL($0) ? $0 : nil }) ?? fallbackPage
        let body = (json["body"] as? String) ?? ""
        let (added, fixed, removed) = Self.parseShortChangelog(body)
        let notice = IOSUpdateNotice(
            version: cleanVersion,
            releaseURL: pinnedTagURL,
            added: added,
            fixed: fixed,
            removed: removed,
            source: source
        )
        finishWithAvailableNotice(notice, source: source, responseEtag: responseEtag)
    }

    private func finishWithAvailableNotice(_ notice: IOSUpdateNotice, source: IOSUpdateSource, responseEtag: String?) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let cleanVersion = notice.version
        let wasDismissed = (defaults.string(forKey: Self.dismissedKey) == cleanVersion)
        if source == .github {
            setSessionEtag(responseEtag)
        }
        lock.lock()
        let completions = pendingCompletions
        activeCheckUsedEtag = false
        isChecking = false
        activeTask = nil
        activeSession = nil
        pendingCompletions = []
        _lastSource = source
        _lastLatestVersion = cleanVersion
        _lastCheckedAtMs = nowMs
        latestNotice = notice
        lastAvailableReleaseURL = notice.releaseURL
        lock.unlock()

        let anyManual = completions.contains(where: { $0.0 })
        if wasDismissed && !anyManual && source == .github {
            saveEtag(responseEtag)
        }
        if anyManual && wasDismissed {
            defaults.removeObject(forKey: Self.dismissedKey)
        }
        DispatchQueue.main.async {
            for (reqManual, cb) in completions {
                if wasDismissed && !reqManual {
                    cb(IOSUpdateCheckResult(
                        status: .upToDate,
                        notice: nil,
                        message: "You're up to date.",
                        source: source,
                        currentVersion: self.currentVersion,
                        latestVersion: cleanVersion,
                        lastCheckedAtMs: nowMs
                    ))
                } else {
                    cb(IOSUpdateCheckResult(
                        status: .available,
                        notice: notice,
                        message: "Update available.",
                        source: source,
                        currentVersion: self.currentVersion,
                        latestVersion: cleanVersion,
                        lastCheckedAtMs: nowMs
                    ))
                }
            }
        }
    }

    private func finishOffline() {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        lock.lock()
        let completions = pendingCompletions
        activeCheckUsedEtag = false
        isChecking = false
        activeTask = nil
        activeSession = nil
        pendingCompletions = []
        _lastSource = .offline
        _lastCheckedAtMs = nowMs
        let latest = _lastLatestVersion
        lock.unlock()

        let res = IOSUpdateCheckResult(
            status: .offline,
            notice: nil,
            message: "Unable to reach update servers right now.",
            source: .offline,
            currentVersion: currentVersion,
            latestVersion: latest,
            lastCheckedAtMs: nowMs
        )
        DispatchQueue.main.async {
            for (_, cb) in completions {
                cb(res)
            }
        }
    }
}
