import AppKit
import CryptoKit
import Darwin
import Foundation

struct MacChangelogSummary {
    let added: [String]
    let fixed: [String]
    let removed: [String]
}

struct MacStagedUpdate {
    let version: String
    let canApplyInPlace: Bool
    let releaseURL: URL
    let stagedAppURL: URL?
    let stagedBinaryURL: URL?
    let sha256: String?
    let stagedBinarySha256: String?
    let changelog: MacChangelogSummary

    func toBannerJSON() -> String? {
        let obj: [String: Any] = [
            "version": version,
            "mode": canApplyInPlace ? "apply" : "download",
            "added": changelog.added,
            "fixed": changelog.fixed,
            "removed": changelog.removed
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let raw = String(data: data, encoding: .utf8) else {
            return nil
        }
        return GitHubUpdater.escapeJSONForJS(raw)
    }
}

enum MacUpdateCheckStatus: String {
    case available = "available"
    case downloading = "downloading"
    case upToDate = "up_to_date"
    case rateLimited = "rate_limited"
    case error = "error"
}

struct MacUpdateCheckResult {
    let status: MacUpdateCheckStatus
    let currentVersion: String
    let staged: MacStagedUpdate?
    let message: String?
    let retryAfterSeconds: TimeInterval?

    init(
        status: MacUpdateCheckStatus,
        currentVersion: String,
        staged: MacStagedUpdate?,
        message: String?,
        retryAfterSeconds: TimeInterval? = nil
    ) {
        self.status = status
        self.currentVersion = currentVersion
        self.staged = staged
        self.message = message
        self.retryAfterSeconds = retryAfterSeconds
    }

    func toResultJSON() -> String? {
        var obj: [String: Any] = [
            "status": status.rawValue,
            "currentVersion": currentVersion
        ]
        if let message = message, !message.isEmpty {
            obj["message"] = message
        }
        if let retry = retryAfterSeconds, retry > 0 {
            obj["retryAfterSeconds"] = Int(ceil(retry))
        }
        if let staged = staged {
            obj["payload"] = [
                "version": staged.version,
                "mode": staged.canApplyInPlace ? "apply" : "download",
                "added": staged.changelog.added,
                "fixed": staged.changelog.fixed,
                "removed": staged.changelog.removed
            ] as [String: Any]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let raw = String(data: data, encoding: .utf8) else {
            return nil
        }
        return GitHubUpdater.escapeJSONForJS(raw)
    }
}

private struct MacFetchResult {
    let statusCode: Int
    let data: Data?
    let etag: String?
}

private protocol UpdaterTaskHandler: AnyObject {
    func handleRedirect(newRequest: URLRequest, completion: @escaping (URLRequest?) -> Void)
    func handleResponse(_ response: URLResponse, completion: @escaping (URLSession.ResponseDisposition) -> Void)
    func handleData(_ data: Data, task: URLSessionDataTask)
    func handleDownloadWrite(totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64, task: URLSessionDownloadTask)
    func handleDownloadFinish(location: URL, response: URLResponse?)
    func handleComplete(error: Error?)
}

private final class MacDataTaskHandler: UpdaterTaskHandler {
    private let maxBytes: Int
    private let allowAPIHost: Bool
    private let stateLock = NSLock()
    private var buffer = Data()
    private var statusCode = 0
    private var responseEtag: String?
    private var failed = false
    private var cancelledForTerminalStatus = false
    private var completed = false
    private let sem = DispatchSemaphore(value: 0)

    init(maxBytes: Int, allowAPIHost: Bool) {
        self.maxBytes = maxBytes
        self.allowAPIHost = allowAPIHost
    }

    func waitForResult() -> MacFetchResult? {
        sem.wait()
        stateLock.lock()
        defer { stateLock.unlock() }
        if failed {
            return nil
        }
        if statusCode == 304 || statusCode == 403 || statusCode == 429 {
            return MacFetchResult(statusCode: statusCode, data: nil, etag: responseEtag)
        }
        if statusCode != 200 || buffer.isEmpty {
            return nil
        }
        return MacFetchResult(statusCode: 200, data: buffer, etag: responseEtag)
    }

    func handleRedirect(newRequest: URLRequest, completion: @escaping (URLRequest?) -> Void) {
        if let url = newRequest.url, GitHubUpdater.isAllowedDownloadURL(url) {
            completion(newRequest)
        } else {
            stateLock.lock()
            failed = true
            stateLock.unlock()
            completion(nil)
        }
    }

    func handleResponse(_ response: URLResponse, completion: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            stateLock.lock()
            failed = true
            stateLock.unlock()
            completion(.cancel)
            return
        }
        if let url = http.url {
            let portOk = (url.port == nil || url.port == 443)
            let validHost = GitHubUpdater.isAllowedDownloadURL(url) ||
                (allowAPIHost && !AdBlockerRules.hasRawUserInfo(url) && url.user == nil && url.password == nil && portOk &&
                 url.scheme?.lowercased() == "https" && url.host?.lowercased() == "api.github.com")
            if !validHost {
                stateLock.lock()
                failed = true
                stateLock.unlock()
                completion(.cancel)
                return
            }
        }
        let code = http.statusCode
        let etag = http.value(forHTTPHeaderField: "ETag")?.trimmingCharacters(in: .whitespacesAndNewlines)
        if code == 304 {
            stateLock.lock()
            statusCode = code
            responseEtag = etag
            stateLock.unlock()
            completion(.allow)
            return
        }
        if code == 403 || code == 429 {
            stateLock.lock()
            statusCode = code
            responseEtag = etag
            cancelledForTerminalStatus = true
            stateLock.unlock()
            completion(.cancel)
            return
        }
        guard code == 200,
              response.expectedContentLength <= Int64(maxBytes) else {
            stateLock.lock()
            statusCode = code
            failed = true
            stateLock.unlock()
            completion(.cancel)
            return
        }
        stateLock.lock()
        statusCode = code
        responseEtag = etag
        stateLock.unlock()
        completion(.allow)
    }

    func handleData(_ data: Data, task: URLSessionDataTask) {
        stateLock.lock()
        if buffer.count + data.count > maxBytes {
            failed = true
            stateLock.unlock()
            task.cancel()
            return
        }
        buffer.append(data)
        stateLock.unlock()
    }

    func handleDownloadWrite(totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64, task: URLSessionDownloadTask) {}
    func handleDownloadFinish(location: URL, response: URLResponse?) {}

    func handleComplete(error: Error?) {
        stateLock.lock()
        if completed {
            stateLock.unlock()
            return
        }
        completed = true
        if error != nil && !cancelledForTerminalStatus {
            failed = true
        }
        stateLock.unlock()
        sem.signal()
    }
}

private final class MacDownloadTaskHandler: UpdaterTaskHandler {
    private let maxBytes: Int64
    private let destination: URL
    private let stateLock = NSLock()
    private var succeeded = false
    private var completed = false
    private let sem = DispatchSemaphore(value: 0)

    init(maxBytes: Int64, destination: URL) {
        self.maxBytes = maxBytes
        self.destination = destination
    }

    func waitForSuccess() -> Bool {
        sem.wait()
        stateLock.lock()
        defer { stateLock.unlock() }
        return succeeded
    }

    func handleRedirect(newRequest: URLRequest, completion: @escaping (URLRequest?) -> Void) {
        if let url = newRequest.url, GitHubUpdater.isAllowedDownloadURL(url) {
            completion(newRequest)
        } else {
            completion(nil)
        }
    }

    func handleResponse(_ response: URLResponse, completion: @escaping (URLSession.ResponseDisposition) -> Void) {
        completion(.allow)
    }

    func handleData(_ data: Data, task: URLSessionDataTask) {}

    func handleDownloadWrite(totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64, task: URLSessionDownloadTask) {
        if totalBytesWritten > maxBytes || (totalBytesExpectedToWrite > 0 && totalBytesExpectedToWrite > maxBytes) {
            task.cancel()
        }
    }

    func handleDownloadFinish(location: URL, response: URLResponse?) {
        guard let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let finalUrl = http.url,
              GitHubUpdater.isAllowedDownloadURL(finalUrl) else {
            return
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: location.path),
           let sizeNum = attrs[.size] as? NSNumber,
           sizeNum.int64Value > 0,
           sizeNum.int64Value <= maxBytes {
            try? FileManager.default.removeItem(at: destination)
            if (try? FileManager.default.moveItem(at: location, to: destination)) != nil {
                stateLock.lock()
                succeeded = true
                stateLock.unlock()
            }
        }
    }

    func handleComplete(error: Error?) {
        stateLock.lock()
        if completed {
            stateLock.unlock()
            return
        }
        completed = true
        if error != nil {
            succeeded = false
        }
        stateLock.unlock()
        sem.signal()
    }
}

private final class UpdaterSessionCoordinator: NSObject, URLSessionDataDelegate, URLSessionDownloadDelegate {
    private let lock = NSLock()
    private var handlers: [Int: UpdaterTaskHandler] = [:]
    private var isInvalidated = false
    private var sessionInitialized = false
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 180
        cfg.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }()

    func invalidate() {
        lock.lock()
        isInvalidated = true
        let activeHandlers = Array(handlers.values)
        handlers.removeAll()
        let shouldInvalidateSession = sessionInitialized
        lock.unlock()
        if shouldInvalidateSession {
            session.invalidateAndCancel()
        }
        for handler in activeHandlers {
            handler.handleComplete(error: URLError(.cancelled))
        }
    }

    func fetchDataSync(request: URLRequest, maxBytes: Int, allowAPIHost: Bool) -> MacFetchResult? {
        lock.lock()
        if isInvalidated {
            lock.unlock()
            return nil
        }
        sessionInitialized = true
        let handler = MacDataTaskHandler(maxBytes: maxBytes, allowAPIHost: allowAPIHost)
        let task = session.dataTask(with: request)
        handlers[task.taskIdentifier] = handler
        lock.unlock()
        task.resume()
        return handler.waitForResult()
    }

    func downloadFileSync(request: URLRequest, maxBytes: Int64, destination: URL) -> Bool {
        lock.lock()
        if isInvalidated {
            lock.unlock()
            return false
        }
        sessionInitialized = true
        let handler = MacDownloadTaskHandler(maxBytes: maxBytes, destination: destination)
        let task = session.downloadTask(with: request)
        handlers[task.taskIdentifier] = handler
        lock.unlock()
        task.resume()
        return handler.waitForSuccess()
    }

    private func handlerFor(_ task: URLSessionTask) -> UpdaterTaskHandler? {
        lock.lock()
        let h = handlers[task.taskIdentifier]
        lock.unlock()
        return h
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let h = handlerFor(task) else {
            completionHandler(nil)
            return
        }
        h.handleRedirect(newRequest: request, completion: completionHandler)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let h = handlerFor(dataTask) else {
            completionHandler(.cancel)
            return
        }
        h.handleResponse(response, completion: completionHandler)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        handlerFor(dataTask)?.handleData(data, task: dataTask)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        handlerFor(downloadTask)?.handleDownloadWrite(
            totalBytesWritten: totalBytesWritten,
            totalBytesExpectedToWrite: totalBytesExpectedToWrite,
            task: downloadTask
        )
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        handlerFor(downloadTask)?.handleDownloadFinish(location: location, response: downloadTask.response)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let h = handlers.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        h?.handleComplete(error: error)
    }
}

final class GitHubUpdater {
    typealias ProcessLauncher = (URL, [String]) throws -> Void

    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/jewguard/cinejoy/releases/latest")!
    static let fallbackReleasesPageURL = URL(string: "https://github.com/jewguard/cinejoy/releases/latest")!
    static let expectedBundleIdentifier = "pk.cinejoy.macos"
    static let expectedAppName = "CineJoy.app"
    static let assetName = "cinejoy-macos-arm64.zip"
    static let checksumsAssetName = "SHA256SUMS.txt"
    static let initialCheckDelaySeconds: TimeInterval = 4.5
    static let periodicCheckIntervalSeconds: TimeInterval = 20.0 * 60.0
    static let manualCheckCooldownSeconds: TimeInterval = 12.0
    static let maxMetadataBytes = 1024 * 1024
    static let maxDownloadBytes: Int64 = 200 * 1024 * 1024
    static let allowedDownloadHosts: Set<String> = [
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com"
    ]

    private let currentVersion: String
    private let updatesRootOverride: URL?
    private let targetBundleOverride: URL?
    private let processLauncher: ProcessLauncher
    private let sessionCoordinator = UpdaterSessionCoordinator()
    private let checkLock = NSLock()
    private var isChecking = false
    private var lastLiveManualCheckTime: TimeInterval?
    private var pendingCompletions: [(Bool, (MacUpdateCheckResult) -> Void)] = []
    private var _stagedUpdate: MacStagedUpdate?
    private var sessionEtag: String?
    private var _isDeferredApplyArmed = false
    private var hasLaunchedUpdater = false

    deinit {
        sessionCoordinator.invalidate()
    }

    func shutdown() {
        sessionCoordinator.invalidate()
    }

    var stagedUpdate: MacStagedUpdate? {
        checkLock.lock()
        defer { checkLock.unlock() }
        return _stagedUpdate
    }

    var isDeferredApplyArmed: Bool {
        checkLock.lock()
        defer { checkLock.unlock() }
        return _isDeferredApplyArmed
    }

    init(
        currentVersion: String = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.9",
        updatesRootOverride: URL? = nil,
        targetBundleOverride: URL? = nil,
        processLauncher: ProcessLauncher? = nil
    ) {
        self.currentVersion = currentVersion
        self.updatesRootOverride = updatesRootOverride
        self.targetBundleOverride = targetBundleOverride
        self.processLauncher = processLauncher ?? { exeURL, args in
            let proc = Process()
            proc.executableURL = exeURL
            proc.arguments = args
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try proc.run()
        }
    }

    func seedStagedUpdateForTesting(_ staged: MacStagedUpdate) {
        checkLock.lock()
        _stagedUpdate = staged
        _isDeferredApplyArmed = false
        hasLaunchedUpdater = false
        checkLock.unlock()
    }

    static func shouldStageUpdate(tag: String, currentVersion: String, alreadyStagedVersion: String?) -> Bool {
        guard isNewerVersion(tag: tag, currentVersion: currentVersion) else {
            return false
        }
        if let staged = alreadyStagedVersion, !staged.isEmpty,
           !isNewerVersion(tag: tag, currentVersion: staged) {
            return false
        }
        return true
    }

    static func shouldShowBanner(stagedVersion: String, dismissedVersion: String?) -> Bool {
        return !stagedVersion.isEmpty && stagedVersion != dismissedVersion
    }

    static func updatesRootURL() -> URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return appSupport
            .appendingPathComponent("CineJoy", isDirectory: true)
            .appendingPathComponent("Updates", isDirectory: true)
    }

    static func isSymbolicLink(at url: URL) -> Bool {
        var st = stat()
        if lstat(url.path, &st) != 0 {
            return false
        }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    static func isPathStrictlyInside(_ childURL: URL, rootURL: URL) -> Bool {
        let canonicalRoot = rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let canonicalChild = childURL.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"
        return canonicalChild.hasPrefix(prefix)
    }

    static func verifyNoEscapingSymlinks(inside rootURL: URL) -> Bool {
        if isSymbolicLink(at: rootURL) {
            return false
        }
        let fm = FileManager.default
        let canonicalRoot = rootURL.resolvingSymlinksInPath().standardizedFileURL
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else {
            return false
        }
        for case let itemURL as URL in enumerator {
            if isSymbolicLink(at: itemURL) {
                guard let rawDest = try? fm.destinationOfSymbolicLink(atPath: itemURL.path),
                      !rawDest.isEmpty else {
                    return false
                }
                let rawTargetURL: URL
                if (rawDest as NSString).isAbsolutePath {
                    rawTargetURL = URL(fileURLWithPath: rawDest).standardizedFileURL
                } else {
                    let parentCanonical = itemURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
                    rawTargetURL = URL(fileURLWithPath: rawDest, relativeTo: parentCanonical).standardizedFileURL
                }
                if !isPathStrictlyInside(rawTargetURL, rootURL: canonicalRoot) &&
                    rawTargetURL.path != canonicalRoot.path {
                    return false
                }
                let resolved = itemURL.resolvingSymlinksInPath().standardizedFileURL
                if !isPathStrictlyInside(resolved, rootURL: canonicalRoot) &&
                    resolved.path != canonicalRoot.path {
                    return false
                }
            }
        }
        return true
    }

    static func isTargetBundleWritable(_ bundleURL: URL) -> Bool {
        let path = bundleURL.path
        if path.contains("/AppTranslocation/") || isSymbolicLink(at: bundleURL) {
            return false
        }
        let standardized = bundleURL.standardizedFileURL
        guard standardized.lastPathComponent == expectedAppName else {
            return false
        }
        let parent = standardized.deletingLastPathComponent()
        if isSymbolicLink(at: parent) {
            return false
        }
        let fm = FileManager.default
        return fm.isWritableFile(atPath: parent.path) && fm.isWritableFile(atPath: standardized.path)
    }

    static func validateBundleInfoPlist(_ bundleURL: URL) -> Bool {
        let contentsURL = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        let infoPlistURL = contentsURL.appendingPathComponent("Info.plist")
        guard !isSymbolicLink(at: contentsURL),
              !isSymbolicLink(at: infoPlistURL),
              let data = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundleId = plist["CFBundleIdentifier"] as? String else {
            return false
        }
        return bundleId == expectedBundleIdentifier
    }

    static func verifyCodesignStrict(_ bundleURL: URL) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        proc.arguments = ["--verify", "--deep", "--strict", bundleURL.path]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    static func validateApplyUpdatePaths(sourceURL: URL, targetURL: URL, updatesRootURL: URL) -> Bool {
        if isSymbolicLink(at: sourceURL) || isSymbolicLink(at: targetURL) || isSymbolicLink(at: updatesRootURL) {
            return false
        }
        let targetStd = targetURL.standardizedFileURL
        if targetStd.path.contains("/AppTranslocation/") || targetStd.lastPathComponent != expectedAppName {
            return false
        }
        let sourceStd = sourceURL.resolvingSymlinksInPath().standardizedFileURL
        guard sourceStd.lastPathComponent == expectedAppName,
              sourceStd.path != targetStd.resolvingSymlinksInPath().standardizedFileURL.path,
              isPathStrictlyInside(sourceStd, rootURL: updatesRootURL),
              verifyNoEscapingSymlinks(inside: sourceStd),
              validateBundleInfoPlist(sourceStd) else {
            return false
        }
        let fm = FileManager.default
        var isTargetDir: ObjCBool = false
        guard fm.fileExists(atPath: targetStd.path, isDirectory: &isTargetDir),
              isTargetDir.boolValue,
              validateBundleInfoPlist(targetStd) else {
            return false
        }
        let targetParent = targetStd.deletingLastPathComponent()
        if isSymbolicLink(at: targetParent) ||
            !fm.isWritableFile(atPath: targetParent.path) ||
            !fm.isWritableFile(atPath: targetStd.path) {
            return false
        }
        return true
    }

    static func parseSemVer(_ raw: String, requireVPrefix: Bool) -> (Int, Int, Int)? {
        var body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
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

    static func isNewerVersion(tag: String, currentVersion: String) -> Bool {
        guard let cand = parseSemVer(tag, requireVPrefix: true),
              let curr = parseSemVer(currentVersion, requireVPrefix: false) else {
            return false
        }
        if cand.0 != curr.0 { return cand.0 > curr.0 }
        if cand.1 != curr.1 { return cand.1 > curr.1 }
        return cand.2 > curr.2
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
        let lowerAbs = abs.lowercased()
        guard abs.hasPrefix("https://github.com/jewguard/cinejoy/releases/"),
              !abs.contains(".."),
              !lowerAbs.contains("%2e%2e"),
              !lowerAbs.contains("%2e."),
              !lowerAbs.contains(".%2e"),
              !lowerAbs.contains("%5c"),
              url.user == nil,
              url.password == nil,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com" else {
            return false
        }
        if let port = url.port, port != 443 {
            return false
        }
        let absBytes = Array(lowerAbs.utf8)
        var bi = 0
        while bi + 2 < absBytes.count {
            if absBytes[bi] == 0x25 {
                let h1 = absBytes[bi + 1]
                let h2 = absBytes[bi + 2]
                let val: Int?
                func hexVal(_ c: UInt8) -> Int? {
                    if c >= 48 && c <= 57 { return Int(c - 48) }
                    if c >= 97 && c <= 102 { return Int(c - 87) }
                    return nil
                }
                if let n1 = hexVal(h1), let n2 = hexVal(h2) {
                    val = (n1 << 4) | n2
                } else {
                    val = nil
                }
                if let byteVal = val, (byteVal <= 0x20 || byteVal == 0x7F) {
                    return false
                }
            }
            bi += 1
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

    static func isAllowedDownloadURL(_ url: URL) -> Bool {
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
        return allowedDownloadHosts.contains(host)
    }

    static func parseSha256Sums(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2 else { continue }
            let hex = String(parts[0]).lowercased()
            guard hex.count == 64, hex.allSatisfy({ ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") }) else {
                continue
            }
            var fileToken = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if fileToken.hasPrefix("*") {
                fileToken = String(fileToken.dropFirst())
            }
            let baseName = URL(fileURLWithPath: fileToken).lastPathComponent
            if !baseName.isEmpty {
                out[baseName] = hex
            }
        }
        return out
    }

    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count else {
            return false
        }
        var diff: UInt8 = 0
        for i in 0..<aBytes.count {
            diff |= (aBytes[i] ^ bBytes[i])
        }
        return diff == 0
    }

    static func sha256Hex(fileURL: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return nil
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        var done = false
        while !done {
            autoreleasepool {
                let chunk = handle.readData(ofLength: 128 * 1024)
                if chunk.isEmpty {
                    done = true
                } else {
                    hasher.update(data: chunk)
                }
            }
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func parseShortChangelog(_ markdown: String) -> MacChangelogSummary {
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
                let item = String(line.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines).prefix(90)
                if item.isEmpty { continue }
                switch section {
                case "added":
                    if added.count < 3 { added.append(String(item)) }
                case "fixed":
                    if fixed.count < 3 { fixed.append(String(item)) }
                case "removed":
                    if removed.count < 3 { removed.append(String(item)) }
                default:
                    break
                }
            }
        }
        return MacChangelogSummary(added: added, fixed: fixed, removed: removed)
    }

    func armDeferredApply() {
        checkLock.lock()
        if let staged = _stagedUpdate, staged.canApplyInPlace {
            _isDeferredApplyArmed = true
        }
        checkLock.unlock()
    }

    func disarmDeferredApply() {
        checkLock.lock()
        _isDeferredApplyArmed = false
        checkLock.unlock()
    }

    static func classifyHTTPMetadataStatus(_ statusCode: Int) -> MacUpdateCheckStatus? {
        switch statusCode {
        case 304:
            return .upToDate
        case 403, 429:
            return .rateLimited
        case 200:
            return nil
        default:
            return .error
        }
    }

    func checkForUpdate(completion: @escaping (MacStagedUpdate?) -> Void) {
        checkForUpdateDetailed(manual: false) { result in
            completion(result.status == .available ? result.staged : nil)
        }
    }

    func checkForUpdateDetailed(manual: Bool, completion: @escaping (MacUpdateCheckResult) -> Void) {
        checkLock.lock()
        if hasLaunchedUpdater {
            checkLock.unlock()
            let res = MacUpdateCheckResult(
                status: .error,
                currentVersion: currentVersion,
                staged: nil,
                message: "CineJoy is restarting to install an update."
            )
            DispatchQueue.main.async {
                completion(res)
            }
            return
        }
        if isChecking {
            pendingCompletions.append((manual, completion))
            checkLock.unlock()
            return
        }
        let now = Date().timeIntervalSinceReferenceDate
        if manual, let prev = lastLiveManualCheckTime, (now - prev) < Self.manualCheckCooldownSeconds {
            let remaining = Self.manualCheckCooldownSeconds - (now - prev)
            let cached = _stagedUpdate
            checkLock.unlock()
            let res: MacUpdateCheckResult
            if let cached = cached, Self.isNewerVersion(tag: "v" + cached.version, currentVersion: currentVersion) {
                res = MacUpdateCheckResult(
                    status: .available,
                    currentVersion: currentVersion,
                    staged: cached,
                    message: nil
                )
            } else {
                res = MacUpdateCheckResult(
                    status: .rateLimited,
                    currentVersion: currentVersion,
                    staged: nil,
                    message: "Please wait a moment before checking again.",
                    retryAfterSeconds: remaining
                )
            }
            DispatchQueue.main.async {
                completion(res)
            }
            return
        }
        if manual {
            lastLiveManualCheckTime = now
        }
        isChecking = true
        let alreadyStaged = _stagedUpdate
        pendingCompletions.append((manual, completion))
        checkLock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let fetchOutcome = self.fetchAndStageLatestDetailed(alreadyStaged: alreadyStaged, manual: manual)
            let detailed = fetchOutcome.result
            self.checkLock.lock()
            self.isChecking = false
            if fetchOutcome.clearStagedOnFailure {
                self._stagedUpdate = nil
                self._isDeferredApplyArmed = false
                self.sessionEtag = nil
            } else if detailed.status == .available, let newStaged = detailed.staged {
                self._stagedUpdate = newStaged
                if !newStaged.canApplyInPlace {
                    self._isDeferredApplyArmed = false
                }
            }
            let finalStaged = self._stagedUpdate
            let callbacks = self.pendingCompletions
            self.pendingCompletions.removeAll()
            self.checkLock.unlock()
            DispatchQueue.main.async {
                for (reqManual, cb) in callbacks {
                    if fetchOutcome.wasNotModified && reqManual,
                       let cached = finalStaged,
                       Self.isNewerVersion(tag: "v" + cached.version, currentVersion: self.currentVersion) {
                        cb(MacUpdateCheckResult(status: .available, currentVersion: self.currentVersion, staged: cached, message: nil))
                    } else if detailed.status == .available && detailed.staged == nil,
                              let cached = finalStaged {
                        cb(MacUpdateCheckResult(status: .available, currentVersion: self.currentVersion, staged: cached, message: detailed.message))
                    } else {
                        cb(detailed)
                    }
                }
            }
        }
    }

    func launchStagedUpdater(relaunch: Bool) -> Bool {
        checkLock.lock()
        guard !hasLaunchedUpdater,
              let staged = _stagedUpdate,
              staged.canApplyInPlace,
              let stagedApp = staged.stagedAppURL,
              let stagedBinary = staged.stagedBinaryURL,
              let expectedBinarySha = staged.stagedBinarySha256,
              !expectedBinarySha.isEmpty,
              let root = updatesRootOverride ?? Self.updatesRootURL() else {
            checkLock.unlock()
            return false
        }
        let targetBundle = (targetBundleOverride ?? Bundle.main.bundleURL).standardizedFileURL
        guard Self.validateApplyUpdatePaths(sourceURL: stagedApp, targetURL: targetBundle, updatesRootURL: root),
              !Self.isSymbolicLink(at: stagedBinary),
              FileManager.default.isExecutableFile(atPath: stagedBinary.path) else {
            checkLock.unlock()
            return false
        }
        hasLaunchedUpdater = true
        checkLock.unlock()

        guard let liveBinarySha = Self.sha256Hex(fileURL: stagedBinary),
              Self.constantTimeEquals(liveBinarySha, expectedBinarySha) else {
            checkLock.lock()
            hasLaunchedUpdater = false
            checkLock.unlock()
            return false
        }

        var args = [
            "--apply-update",
            "--wait-pid", String(getpid()),
            "--target", targetBundle.path
        ]
        if relaunch {
            args.append("--relaunch")
        }
        do {
            try processLauncher(stagedBinary, args)
            return true
        } catch {
            checkLock.lock()
            hasLaunchedUpdater = false
            checkLock.unlock()
            return false
        }
    }

    private static func readStoredEtag(updatesRoot: URL?, currentVersion: String) -> String? {
        guard let root = updatesRoot else { return nil }
        let etagURL = root.appendingPathComponent("release.etag")
        guard !isSymbolicLink(at: etagURL),
              let raw = try? String(contentsOf: etagURL, encoding: .utf8) else {
            return nil
        }
        let lines = raw.components(separatedBy: .newlines)
        guard lines.count >= 2,
              lines[0].trimmingCharacters(in: .whitespacesAndNewlines) == currentVersion else {
            return nil
        }
        let etag = lines[1].trimmingCharacters(in: .whitespacesAndNewlines)
        return etag.isEmpty ? nil : etag
    }

    private static func writeStoredEtag(updatesRoot: URL?, currentVersion: String, etag: String?) {
        guard let root = updatesRoot,
              let etag = etag?.trimmingCharacters(in: .whitespacesAndNewlines),
              !etag.isEmpty else {
            return
        }
        let fm = FileManager.default
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        let etagURL = root.appendingPathComponent("release.etag")
        if isSymbolicLink(at: etagURL) {
            try? fm.removeItem(at: etagURL)
        }
        try? "\(currentVersion)\n\(etag)\n".write(to: etagURL, atomically: true, encoding: .utf8)
    }

    private static func clearStoredEtag(updatesRoot: URL?) {
        guard let root = updatesRoot else { return }
        let etagURL = root.appendingPathComponent("release.etag")
        try? FileManager.default.removeItem(at: etagURL)
    }

    private static func pruneStaleVersions(in updatesRoot: URL, keepVersion: String) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: updatesRoot, includingPropertiesForKeys: nil) else {
            return
        }
        for item in entries {
            let name = item.lastPathComponent
            if name != keepVersion && name != "release.etag" && name != ".apply.lock" {
                try? fm.removeItem(at: item)
            }
        }
    }

    private func clearSessionEtag() {
        checkLock.lock()
        sessionEtag = nil
        checkLock.unlock()
    }

    private func notifyManualDownloading(version: String) {
        checkLock.lock()
        let manualWaiters = pendingCompletions.filter { $0.0 }.map { $0.1 }
        checkLock.unlock()
        guard !manualWaiters.isEmpty else { return }
        let prog = MacUpdateCheckResult(
            status: .downloading,
            currentVersion: currentVersion,
            staged: nil,
            message: "Downloading update v\(version)..."
        )
        DispatchQueue.main.async {
            for cb in manualWaiters {
                cb(prog)
            }
        }
    }

    private func setSessionEtag(_ etag: String?) {
        guard let trimmed = etag?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return
        }
        checkLock.lock()
        sessionEtag = trimmed
        checkLock.unlock()
    }

    private func fetchAndStageLatestDetailed(
        alreadyStaged: MacStagedUpdate?,
        manual: Bool
    ) -> (result: MacUpdateCheckResult, wasNotModified: Bool, clearStagedOnFailure: Bool) {
        let updatesRoot = updatesRootOverride ?? Self.updatesRootURL()
        var req = URLRequest(url: Self.latestReleaseAPIURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("CineJoy-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        checkLock.lock()
        let memEtag = sessionEtag
        checkLock.unlock()
        if !manual, let activeEtag = memEtag ?? Self.readStoredEtag(updatesRoot: updatesRoot, currentVersion: currentVersion) {
            req.setValue(activeEtag, forHTTPHeaderField: "If-None-Match")
        }

        guard let metaResult = sessionCoordinator.fetchDataSync(
            request: req,
            maxBytes: Self.maxMetadataBytes,
            allowAPIHost: true
        ) else {
            return (
                MacUpdateCheckResult(
                    status: .error,
                    currentVersion: currentVersion,
                    staged: nil,
                    message: "Could not reach GitHub releases. Check your connection."
                ),
                false,
                false
            )
        }
        if let classified = Self.classifyHTTPMetadataStatus(metaResult.statusCode) {
            if classified == .rateLimited {
                return (
                    MacUpdateCheckResult(
                        status: .rateLimited,
                        currentVersion: currentVersion,
                        staged: nil,
                        message: "Update server rate limit reached. Try again later."
                    ),
                    false,
                    false
                )
            }
            if classified == .upToDate {
                if manual, let cached = alreadyStaged, Self.isNewerVersion(tag: "v" + cached.version, currentVersion: currentVersion) {
                    return (MacUpdateCheckResult(status: .available, currentVersion: currentVersion, staged: cached, message: nil), true, false)
                }
                return (MacUpdateCheckResult(status: .upToDate, currentVersion: currentVersion, staged: nil, message: nil), true, false)
            }
            return (
                MacUpdateCheckResult(
                    status: .error,
                    currentVersion: currentVersion,
                    staged: nil,
                    message: "Could not reach GitHub releases. Check your connection."
                ),
                false,
                false
            )
        }
        guard let data = metaResult.data,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (
                MacUpdateCheckResult(
                    status: .error,
                    currentVersion: currentVersion,
                    staged: nil,
                    message: "Unable to read release information."
                ),
                false,
                false
            )
        }
        if (json["draft"] as? Bool) == true || (json["prerelease"] as? Bool) == true {
            return (MacUpdateCheckResult(status: .upToDate, currentVersion: currentVersion, staged: nil, message: nil), false, false)
        }
        guard let rawTagName = json["tag_name"] as? String else {
            return (
                MacUpdateCheckResult(
                    status: .error,
                    currentVersion: currentVersion,
                    staged: nil,
                    message: "Release version tag is missing."
                ),
                false,
                false
            )
        }
        let tagName = rawTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !Self.isNewerVersion(tag: tagName, currentVersion: currentVersion) {
            Self.writeStoredEtag(updatesRoot: updatesRoot, currentVersion: currentVersion, etag: metaResult.etag)
            setSessionEtag(metaResult.etag)
            return (MacUpdateCheckResult(status: .upToDate, currentVersion: currentVersion, staged: nil, message: nil), false, false)
        }
        let cleanVersion = String(tagName.dropFirst())
        if let existing = alreadyStaged, existing.version == cleanVersion {
            if !existing.canApplyInPlace {
                setSessionEtag(metaResult.etag)
                return (
                    MacUpdateCheckResult(
                        status: .available,
                        currentVersion: currentVersion,
                        staged: existing,
                        message: nil
                    ),
                    false,
                    false
                )
            }
            if let root = updatesRoot,
               let stagedApp = existing.stagedAppURL,
               let stagedBinary = existing.stagedBinaryURL,
               let expectedSha = existing.stagedBinarySha256,
               !Self.isSymbolicLink(at: stagedApp),
               !Self.isSymbolicLink(at: stagedBinary),
               Self.isPathStrictlyInside(stagedApp, rootURL: root),
               Self.validateBundleInfoPlist(stagedApp),
               Self.verifyCodesignStrict(stagedApp),
               let liveSha = Self.sha256Hex(fileURL: stagedBinary),
               Self.constantTimeEquals(liveSha, expectedSha) {
                setSessionEtag(metaResult.etag)
                return (
                    MacUpdateCheckResult(
                        status: .available,
                        currentVersion: currentVersion,
                        staged: existing,
                        message: nil
                    ),
                    false,
                    false
                )
            }
        }
        guard Self.shouldStageUpdate(tag: tagName, currentVersion: currentVersion, alreadyStagedVersion: manual ? nil : alreadyStaged?.version),
              let assets = json["assets"] as? [[String: Any]] else {
            setSessionEtag(metaResult.etag)
            return (MacUpdateCheckResult(status: .upToDate, currentVersion: currentVersion, staged: nil, message: nil), false, false)
        }
        let releaseURL = URL(string: "https://github.com/jewguard/cinejoy/releases/tag/\(tagName)")
            ?? Self.fallbackReleasesPageURL
        let changelog = Self.parseShortChangelog((json["body"] as? String) ?? "")

        let currentBundle = (targetBundleOverride ?? Bundle.main.bundleURL).standardizedFileURL
        if !Self.isTargetBundleWritable(currentBundle) {
            setSessionEtag(metaResult.etag)
            let dlStaged = MacStagedUpdate(
                version: cleanVersion,
                canApplyInPlace: false,
                releaseURL: releaseURL,
                stagedAppURL: nil,
                stagedBinaryURL: nil,
                sha256: nil,
                stagedBinarySha256: nil,
                changelog: changelog
            )
            return (MacUpdateCheckResult(status: .available, currentVersion: currentVersion, staged: dlStaged, message: nil), false, false)
        }

        var zipURL: URL?
        var sumsURL: URL?
        for asset in assets {
            guard let name = asset["name"] as? String,
                  let rawUrl = asset["browser_download_url"] as? String,
                  let parsedUrl = URL(string: rawUrl),
                  Self.isAllowedDownloadURL(parsedUrl) else {
                continue
            }
            if name == Self.assetName {
                zipURL = parsedUrl
            } else if name == Self.checksumsAssetName {
                sumsURL = parsedUrl
            }
        }
        guard let assetDownloadURL = zipURL, let checksumsDownloadURL = sumsURL else {
            return (
                MacUpdateCheckResult(
                    status: .error,
                    currentVersion: currentVersion,
                    staged: nil,
                    message: "Release assets are incomplete."
                ),
                false,
                false
            )
        }

        var sumsReq = URLRequest(url: checksumsDownloadURL)
        sumsReq.setValue("CineJoy-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        guard let sumsResult = sessionCoordinator.fetchDataSync(
            request: sumsReq,
            maxBytes: Self.maxMetadataBytes,
            allowAPIHost: false
        ),
              let sumsData = sumsResult.data,
              let sumsText = String(data: sumsData, encoding: .utf8),
              let expectedSha = Self.parseSha256Sums(sumsText)[Self.assetName] else {
            return (
                MacUpdateCheckResult(
                    status: .error,
                    currentVersion: currentVersion,
                    staged: nil,
                    message: "Unable to verify release checksums."
                ),
                false,
                false
            )
        }

        guard let resolvedUpdatesRoot = updatesRoot else {
            return (
                MacUpdateCheckResult(
                    status: .error,
                    currentVersion: currentVersion,
                    staged: nil,
                    message: "Updates directory unavailable."
                ),
                false,
                false
            )
        }
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .suddenTerminationDisabled],
            reason: "CineJoy update download and staging"
        )
        defer { ProcessInfo.processInfo.endActivity(activity) }

        let stageRoot = resolvedUpdatesRoot.appendingPathComponent(cleanVersion, isDirectory: true)
        let zipDest = stageRoot.appendingPathComponent(Self.assetName)
        let extractDir = stageRoot.appendingPathComponent("extracted", isDirectory: true)
        let tempExtractDir = stageRoot.appendingPathComponent(".extract-\(UUID().uuidString)", isDirectory: true)
        let fm = FileManager.default

        if Self.isSymbolicLink(at: resolvedUpdatesRoot) || Self.isSymbolicLink(at: stageRoot) || Self.isSymbolicLink(at: zipDest) {
            try? fm.removeItem(at: stageRoot)
            clearSessionEtag()
            Self.clearStoredEtag(updatesRoot: resolvedUpdatesRoot)
            return (
                MacUpdateCheckResult(
                    status: .error,
                    currentVersion: currentVersion,
                    staged: nil,
                    message: "Unsafe update staging path."
                ),
                false,
                true
            )
        }
        try? fm.createDirectory(at: stageRoot, withIntermediateDirectories: true)

        var needDownload = true
        if fm.fileExists(atPath: zipDest.path),
           !Self.isSymbolicLink(at: zipDest),
           let existingSha = Self.sha256Hex(fileURL: zipDest),
           Self.constantTimeEquals(existingSha, expectedSha) {
            needDownload = false
        }

        if needDownload {
            notifyManualDownloading(version: cleanVersion)
            try? fm.removeItem(at: zipDest)
            var dlReq = URLRequest(url: assetDownloadURL)
            dlReq.setValue("CineJoy-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            guard sessionCoordinator.downloadFileSync(
                request: dlReq,
                maxBytes: Self.maxDownloadBytes,
                destination: zipDest
            ) else {
                try? fm.removeItem(at: zipDest)
                clearSessionEtag()
                Self.clearStoredEtag(updatesRoot: resolvedUpdatesRoot)
                return (
                    MacUpdateCheckResult(
                        status: .error,
                        currentVersion: currentVersion,
                        staged: nil,
                        message: "Failed to download the update package."
                    ),
                    false,
                    true
                )
            }
            guard let actualSha = Self.sha256Hex(fileURL: zipDest),
                  Self.constantTimeEquals(actualSha, expectedSha) else {
                try? fm.removeItem(at: zipDest)
                clearSessionEtag()
                Self.clearStoredEtag(updatesRoot: resolvedUpdatesRoot)
                return (
                    MacUpdateCheckResult(
                        status: .error,
                        currentVersion: currentVersion,
                        staged: nil,
                        message: "Update package verification failed."
                    ),
                    false,
                    true
                )
            }
        }

        if Self.isSymbolicLink(at: stageRoot) || Self.isSymbolicLink(at: extractDir) {
            clearSessionEtag()
            Self.clearStoredEtag(updatesRoot: resolvedUpdatesRoot)
            return (
                MacUpdateCheckResult(
                    status: .error,
                    currentVersion: currentVersion,
                    staged: nil,
                    message: "Unsafe update staging path."
                ),
                false,
                true
            )
        }
        try? fm.removeItem(at: tempExtractDir)
        try? fm.createDirectory(at: tempExtractDir, withIntermediateDirectories: true)

        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zipDest.path, tempExtractDir.path]
        ditto.standardInput = FileHandle.nullDevice
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = FileHandle.nullDevice
        do {
            try ditto.run()
            ditto.waitUntilExit()
            guard ditto.terminationStatus == 0 else {
                try? fm.removeItem(at: tempExtractDir)
                return (
                    MacUpdateCheckResult(
                        status: .error,
                        currentVersion: currentVersion,
                        staged: nil,
                        message: "Failed to extract update package."
                    ),
                    false,
                    true
                )
            }
        } catch {
            try? fm.removeItem(at: tempExtractDir)
            return (
                MacUpdateCheckResult(
                    status: .error,
                    currentVersion: currentVersion,
                    staged: nil,
                    message: "Failed to extract update package."
                ),
                false,
                true
            )
        }

        let tempApp = tempExtractDir.appendingPathComponent(Self.expectedAppName, isDirectory: true)
        let tempBinary = tempApp
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)
            .appendingPathComponent("CineJoy")
        guard Self.verifyNoEscapingSymlinks(inside: tempExtractDir),
              Self.isPathStrictlyInside(tempApp, rootURL: tempExtractDir),
              Self.isPathStrictlyInside(tempBinary, rootURL: tempApp),
              !Self.isSymbolicLink(at: tempApp),
              !Self.isSymbolicLink(at: tempBinary),
              Self.validateBundleInfoPlist(tempApp),
              Self.verifyCodesignStrict(tempApp),
              fm.isExecutableFile(atPath: tempBinary.path) else {
            try? fm.removeItem(at: tempExtractDir)
            clearSessionEtag()
            Self.clearStoredEtag(updatesRoot: resolvedUpdatesRoot)
            return (
                MacUpdateCheckResult(
                    status: .error,
                    currentVersion: currentVersion,
                    staged: nil,
                    message: "Update bundle validation failed."
                ),
                false,
                true
            )
        }

        try? fm.removeItem(at: extractDir)
        do {
            try fm.moveItem(at: tempExtractDir, to: extractDir)
        } catch {
            try? fm.removeItem(at: tempExtractDir)
            return (
                MacUpdateCheckResult(
                    status: .error,
                    currentVersion: currentVersion,
                    staged: nil,
                    message: "Failed to promote staged update."
                ),
                false,
                true
            )
        }

        let stagedApp = extractDir.appendingPathComponent(Self.expectedAppName, isDirectory: true)
        let stagedBinary = stagedApp
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)
            .appendingPathComponent("CineJoy")
        guard let binarySha = Self.sha256Hex(fileURL: stagedBinary) else {
            try? fm.removeItem(at: extractDir)
            return (
                MacUpdateCheckResult(
                    status: .error,
                    currentVersion: currentVersion,
                    staged: nil,
                    message: "Update bundle validation failed."
                ),
                false,
                true
            )
        }

        Self.clearQuarantineRecursively(at: stagedApp)
        Self.pruneStaleVersions(in: resolvedUpdatesRoot, keepVersion: cleanVersion)
        setSessionEtag(metaResult.etag)

        let staged = MacStagedUpdate(
            version: cleanVersion,
            canApplyInPlace: true,
            releaseURL: releaseURL,
            stagedAppURL: stagedApp,
            stagedBinaryURL: stagedBinary,
            sha256: expectedSha,
            stagedBinarySha256: binarySha,
            changelog: changelog
        )
        return (MacUpdateCheckResult(status: .available, currentVersion: currentVersion, staged: staged, message: nil), false, false)
    }

    private static func relaunchBundleViaOpen(_ targetURL: URL) {
        let openProc = Process()
        openProc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        openProc.arguments = ["-n", targetURL.path]
        openProc.standardInput = FileHandle.nullDevice
        openProc.standardOutput = FileHandle.nullDevice
        openProc.standardError = FileHandle.nullDevice
        var opened = false
        do {
            try openProc.run()
            openProc.waitUntilExit()
            opened = (openProc.terminationStatus == 0)
        } catch {
            opened = false
        }
        if !opened {
            usleep(120_000)
            let retryProc = Process()
            retryProc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            retryProc.arguments = ["-n", targetURL.path]
            retryProc.standardInput = FileHandle.nullDevice
            retryProc.standardOutput = FileHandle.nullDevice
            retryProc.standardError = FileHandle.nullDevice
            do {
                try retryProc.run()
                retryProc.waitUntilExit()
                opened = (retryProc.terminationStatus == 0)
            } catch {
                opened = false
            }
        }
        if !opened {
            let directBin = targetURL
                .appendingPathComponent("Contents", isDirectory: true)
                .appendingPathComponent("MacOS", isDirectory: true)
                .appendingPathComponent("CineJoy")
            if !isSymbolicLink(at: directBin), FileManager.default.isExecutableFile(atPath: directBin.path) {
                let directProc = Process()
                directProc.executableURL = directBin
                directProc.standardInput = FileHandle.nullDevice
                directProc.standardOutput = FileHandle.nullDevice
                directProc.standardError = FileHandle.nullDevice
                try? directProc.run()
            }
        }
    }

    static func runApplyHelper(arguments: [String]) -> Int32 {
        _ = setsid()
        var waitPid: pid_t = 0
        var targetPath: String?
        var relaunch = false
        var idx = 0
        while idx < arguments.count {
            let arg = arguments[idx]
            if arg == "--wait-pid" && idx + 1 < arguments.count {
                waitPid = pid_t(Int32(arguments[idx + 1]) ?? 0)
                idx += 2
                continue
            }
            if arg == "--target" && idx + 1 < arguments.count {
                targetPath = arguments[idx + 1]
                idx += 2
                continue
            }
            if arg == "--relaunch" {
                relaunch = true
            }
            idx += 1
        }

        guard let rawTarget = targetPath,
              !rawTarget.isEmpty,
              let updatesRoot = updatesRootURL() else {
            return 1
        }
        let lockFileURL = updatesRoot.appendingPathComponent(".apply.lock")
        let lockFd = open(lockFileURL.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        if lockFd >= 0 {
            if flock(lockFd, LOCK_EX | LOCK_NB) != 0 {
                close(lockFd)
                return 1
            }
        }
        defer {
            if lockFd >= 0 {
                _ = flock(lockFd, LOCK_UN)
                close(lockFd)
            }
        }

        let targetURL = URL(fileURLWithPath: rawTarget).standardizedFileURL
        let sourceURL = Bundle.main.bundleURL.standardizedFileURL
        guard validateApplyUpdatePaths(sourceURL: sourceURL, targetURL: targetURL, updatesRootURL: updatesRoot),
              verifyCodesignStrict(sourceURL) else {
            return 1
        }

        if waitPid > 1 && getppid() == waitPid {
            for _ in 0..<1000 {
                if getppid() != waitPid {
                    break
                }
                usleep(10_000)
            }
            if getppid() == waitPid {
                _ = kill(waitPid, SIGTERM)
                for _ in 0..<300 {
                    if getppid() != waitPid {
                        break
                    }
                    usleep(10_000)
                }
                if getppid() == waitPid {
                    return 2
                }
            }
        }

        guard validateApplyUpdatePaths(sourceURL: sourceURL, targetURL: targetURL, updatesRootURL: updatesRoot) else {
            return 1
        }

        let fm = FileManager.default
        let targetParent = targetURL.deletingLastPathComponent()
        let stagingURL = targetParent
            .appendingPathComponent(".CineJoy-staging-\(getpid()).app", isDirectory: true)
        var exitCode: Int32 = 0

        do {
            guard !isSymbolicLink(at: stagingURL) else {
                return 2
            }
            try? fm.removeItem(at: stagingURL)
            try fm.copyItem(at: sourceURL, to: stagingURL)
            guard !isSymbolicLink(at: stagingURL),
                  validateBundleInfoPlist(stagingURL),
                  verifyCodesignStrict(stagingURL) else {
                try? fm.removeItem(at: stagingURL)
                return 2
            }
            clearQuarantineRecursively(at: stagingURL)

            if fm.fileExists(atPath: targetURL.path) {
                let swapRc = stagingURL.path.withCString { srcPtr in
                    targetURL.path.withCString { dstPtr in
                        renamex_np(srcPtr, dstPtr, UInt32(RENAME_SWAP))
                    }
                }
                if swapRc == 0 {
                    try? fm.removeItem(at: stagingURL)
                } else {
                    _ = try fm.replaceItemAt(
                        targetURL,
                        withItemAt: stagingURL,
                        backupItemName: ".CineJoy-backup-\(getpid()).app",
                        options: []
                    )
                }
            } else {
                try fm.moveItem(at: stagingURL, to: targetURL)
            }
        } catch {
            try? fm.removeItem(at: stagingURL)
            exitCode = 2
        }

        if relaunch && fm.fileExists(atPath: targetURL.path) {
            relaunchBundleViaOpen(targetURL)
        }
        return exitCode
    }

    private static func clearQuarantineRecursively(at root: URL) {
        let attrName = "com.apple.quarantine"
        _ = removexattr(root.path, attrName, XATTR_NOFOLLOW)
        if let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let fileURL as URL in enumerator {
                _ = removexattr(fileURL.path, attrName, XATTR_NOFOLLOW)
            }
        }
    }
}
