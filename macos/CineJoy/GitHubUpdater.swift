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
    let changelog: MacChangelogSummary

    func toBannerJSON() -> String? {
        let obj: [String: Any] = [
            "version": version,
            "mode": canApplyInPlace ? "apply" : "download",
            "added": changelog.added,
            "fixed": changelog.fixed,
            "removed": changelog.removed
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}

private final class BoundedDataSessionDelegate: NSObject, URLSessionDataDelegate {
    private let maxBytes: Int
    private let allowAPIHost: Bool
    private var buffer = Data()
    private var failed = false
    private let sem = DispatchSemaphore(value: 0)

    init(maxBytes: Int, allowAPIHost: Bool) {
        self.maxBytes = maxBytes
        self.allowAPIHost = allowAPIHost
        super.init()
    }

    func fetchSync(request: URLRequest) -> Data? {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        let session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)
        task.resume()
        sem.wait()
        session.finishTasksAndInvalidate()
        return failed || buffer.isEmpty ? nil : buffer
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if let url = request.url, GitHubUpdater.isAllowedDownloadURL(url) {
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
              http.statusCode == 200,
              response.expectedContentLength <= Int64(maxBytes) else {
            failed = true
            completionHandler(.cancel)
            return
        }
        if let url = http.url {
            let validHost = GitHubUpdater.isAllowedDownloadURL(url) ||
                (allowAPIHost && url.scheme?.lowercased() == "https" && url.host?.lowercased() == "api.github.com")
            if !validHost {
                failed = true
                completionHandler(.cancel)
                return
            }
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
        if error != nil {
            failed = true
        }
        sem.signal()
    }
}

private final class BoundedFileDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let maxBytes: Int64
    private let destination: URL
    private var succeeded = false
    private let sem = DispatchSemaphore(value: 0)

    init(maxBytes: Int64, destination: URL) {
        self.maxBytes = maxBytes
        self.destination = destination
        super.init()
    }

    func downloadSync(request: URLRequest) -> Bool {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 180
        let session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        let task = session.downloadTask(with: request)
        task.resume()
        sem.wait()
        session.finishTasksAndInvalidate()
        return succeeded
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if let url = request.url, GitHubUpdater.isAllowedDownloadURL(url) {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesWritten > maxBytes || (totalBytesExpectedToWrite > 0 && totalBytesExpectedToWrite > maxBytes) {
            downloadTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let http = downloadTask.response as? HTTPURLResponse,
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
                succeeded = true
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if error != nil {
            succeeded = false
        }
        sem.signal()
    }
}

final class GitHubUpdater {
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/jewguard/cinejoy/releases/latest")!
    static let fallbackReleasesPageURL = URL(string: "https://github.com/jewguard/cinejoy/releases/latest")!
    static let expectedBundleIdentifier = "pk.cinejoy.macos"
    static let expectedAppName = "CineJoy.app"
    static let assetName = "cinejoy-macos-arm64.zip"
    static let checksumsAssetName = "SHA256SUMS.txt"
    static let initialCheckDelaySeconds: TimeInterval = 1.5
    static let periodicCheckIntervalSeconds: TimeInterval = 45.0 * 60.0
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
    private let checkLock = NSLock()
    private var isChecking = false
    private(set) var stagedUpdate: MacStagedUpdate?
    private(set) var isDeferredApplyArmed = false

    init(
        currentVersion: String = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.3",
        updatesRootOverride: URL? = nil,
        targetBundleOverride: URL? = nil
    ) {
        self.currentVersion = currentVersion
        self.updatesRootOverride = updatesRootOverride
        self.targetBundleOverride = targetBundleOverride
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
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else {
            return false
        }
        for case let itemURL as URL in enumerator {
            if isSymbolicLink(at: itemURL) {
                let resolved = itemURL.resolvingSymlinksInPath().standardizedFileURL
                if !isPathStrictlyInside(resolved, rootURL: rootURL) &&
                    resolved.path != rootURL.resolvingSymlinksInPath().standardizedFileURL.path {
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
        return FileManager.default.isWritableFile(atPath: parent.path)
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
              verifyNoEscapingSymlinks(inside: sourceStd) else {
            return false
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: targetStd.path) {
            let infoPlistURL = targetStd
                .appendingPathComponent("Contents", isDirectory: true)
                .appendingPathComponent("Info.plist")
            guard !isSymbolicLink(at: infoPlistURL),
                  let data = try? Data(contentsOf: infoPlistURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let bundleId = plist["CFBundleIdentifier"] as? String,
                  bundleId == expectedBundleIdentifier else {
                return false
            }
        }
        let targetParent = targetStd.deletingLastPathComponent()
        if isSymbolicLink(at: targetParent) || !fm.isWritableFile(atPath: targetParent.path) {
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

    static func isAllowedDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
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
        while true {
            let chunk = handle.readData(ofLength: 32 * 1024)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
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
        if let staged = stagedUpdate, staged.canApplyInPlace {
            isDeferredApplyArmed = true
        }
    }

    func checkForUpdate(completion: @escaping (MacStagedUpdate?) -> Void) {
        checkLock.lock()
        if isChecking {
            checkLock.unlock()
            return
        }
        isChecking = true
        let alreadyStagedVersion = stagedUpdate?.version
        checkLock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let result = self.fetchAndStageLatest(alreadyStagedVersion: alreadyStagedVersion)
            self.checkLock.lock()
            self.isChecking = false
            self.checkLock.unlock()
            DispatchQueue.main.async {
                if let newStaged = result {
                    self.stagedUpdate = newStaged
                    if !newStaged.canApplyInPlace {
                        self.isDeferredApplyArmed = false
                    }
                    completion(newStaged)
                } else {
                    completion(nil)
                }
            }
        }
    }

    func launchStagedUpdater(relaunch: Bool) -> Bool {
        guard let staged = stagedUpdate,
              staged.canApplyInPlace,
              let stagedApp = staged.stagedAppURL,
              let stagedBinary = staged.stagedBinaryURL,
              let root = Self.updatesRootURL() else {
            return false
        }
        let targetBundle = Bundle.main.bundleURL.standardizedFileURL
        guard Self.validateApplyUpdatePaths(sourceURL: stagedApp, targetURL: targetBundle, updatesRootURL: root),
              !Self.isSymbolicLink(at: stagedBinary),
              FileManager.default.isExecutableFile(atPath: stagedBinary.path) else {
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
        let proc = Process()
        proc.executableURL = stagedBinary
        proc.arguments = args
        do {
            try proc.run()
            return true
        } catch {
            return false
        }
    }

    private func fetchAndStageLatest(alreadyStagedVersion: String?) -> MacStagedUpdate? {
        var req = URLRequest(url: Self.latestReleaseAPIURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("CineJoy-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let metaDelegate = BoundedDataSessionDelegate(maxBytes: Self.maxMetadataBytes, allowAPIHost: true)
        guard let data = metaDelegate.fetchSync(request: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if (json["draft"] as? Bool) == true || (json["prerelease"] as? Bool) == true {
            return nil
        }
        guard let tagName = json["tag_name"] as? String,
              Self.shouldStageUpdate(tag: tagName, currentVersion: currentVersion, alreadyStagedVersion: alreadyStagedVersion),
              let assets = json["assets"] as? [[String: Any]] else {
            return nil
        }
        let cleanVersion = String(tagName.dropFirst())
        let releaseURL = URL(string: "https://github.com/jewguard/cinejoy/releases/tag/\(tagName)")
            ?? Self.fallbackReleasesPageURL
        let changelog = Self.parseShortChangelog((json["body"] as? String) ?? "")

        let currentBundle = (targetBundleOverride ?? Bundle.main.bundleURL).standardizedFileURL
        if !Self.isTargetBundleWritable(currentBundle) {
            return MacStagedUpdate(
                version: cleanVersion,
                canApplyInPlace: false,
                releaseURL: releaseURL,
                stagedAppURL: nil,
                stagedBinaryURL: nil,
                sha256: nil,
                changelog: changelog
            )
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
            return nil
        }

        var sumsReq = URLRequest(url: checksumsDownloadURL)
        sumsReq.setValue("CineJoy-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let sumsDelegate = BoundedDataSessionDelegate(maxBytes: Self.maxMetadataBytes, allowAPIHost: false)
        guard let sumsData = sumsDelegate.fetchSync(request: sumsReq),
              let sumsText = String(data: sumsData, encoding: .utf8),
              let expectedSha = Self.parseSha256Sums(sumsText)[Self.assetName] else {
            return nil
        }

        guard let updatesRoot = updatesRootOverride ?? Self.updatesRootURL() else {
            return nil
        }
        let stageRoot = updatesRoot.appendingPathComponent(cleanVersion, isDirectory: true)
        let zipDest = stageRoot.appendingPathComponent(Self.assetName)
        let extractDir = stageRoot.appendingPathComponent("extracted", isDirectory: true)
        let fm = FileManager.default

        try? fm.createDirectory(at: stageRoot, withIntermediateDirectories: true)

        var needDownload = true
        if fm.fileExists(atPath: zipDest.path),
           !Self.isSymbolicLink(at: zipDest),
           let existingSha = Self.sha256Hex(fileURL: zipDest),
           Self.constantTimeEquals(existingSha, expectedSha) {
            needDownload = false
        }

        if needDownload {
            try? fm.removeItem(at: zipDest)
            var dlReq = URLRequest(url: assetDownloadURL)
            dlReq.setValue("CineJoy-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let dlDelegate = BoundedFileDownloadDelegate(maxBytes: Self.maxDownloadBytes, destination: zipDest)
            guard dlDelegate.downloadSync(request: dlReq) else {
                try? fm.removeItem(at: zipDest)
                return nil
            }
            guard let actualSha = Self.sha256Hex(fileURL: zipDest),
                  Self.constantTimeEquals(actualSha, expectedSha) else {
                try? fm.removeItem(at: zipDest)
                return nil
            }
        }

        try? fm.removeItem(at: extractDir)
        try? fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zipDest.path, extractDir.path]
        do {
            try ditto.run()
            ditto.waitUntilExit()
            guard ditto.terminationStatus == 0 else {
                return nil
            }
        } catch {
            return nil
        }

        let stagedApp = extractDir.appendingPathComponent(Self.expectedAppName, isDirectory: true)
        let stagedBinary = stagedApp
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)
            .appendingPathComponent("CineJoy")
        guard Self.verifyNoEscapingSymlinks(inside: extractDir),
              Self.isPathStrictlyInside(stagedApp, rootURL: extractDir),
              Self.isPathStrictlyInside(stagedBinary, rootURL: stagedApp),
              !Self.isSymbolicLink(at: stagedApp),
              !Self.isSymbolicLink(at: stagedBinary),
              fm.isExecutableFile(atPath: stagedBinary.path) else {
            try? fm.removeItem(at: extractDir)
            return nil
        }

        return MacStagedUpdate(
            version: cleanVersion,
            canApplyInPlace: true,
            releaseURL: releaseURL,
            stagedAppURL: stagedApp,
            stagedBinaryURL: stagedBinary,
            sha256: expectedSha,
            changelog: changelog
        )
    }

    private static func relaunchBundleViaOpen(_ targetURL: URL) {
        let openProc = Process()
        openProc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        openProc.arguments = ["-n", targetURL.path]
        try? openProc.run()
    }

    static func runApplyHelper(arguments: [String]) -> Int32 {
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
        let targetURL = URL(fileURLWithPath: rawTarget).standardizedFileURL
        let sourceURL = Bundle.main.bundleURL.standardizedFileURL
        guard validateApplyUpdatePaths(sourceURL: sourceURL, targetURL: targetURL, updatesRootURL: updatesRoot) else {
            return 1
        }

        if waitPid > 0 {
            for _ in 0..<300 {
                if kill(waitPid, 0) != 0 && errno == ESRCH {
                    break
                }
                usleep(100_000)
            }
        }

        let fm = FileManager.default
        let backupURL = targetURL.deletingLastPathComponent()
            .appendingPathComponent(".CineJoy-backup-\(getpid()).app", isDirectory: true)
        var exitCode: Int32 = 0
        do {
            try? fm.removeItem(at: backupURL)
            if fm.fileExists(atPath: targetURL.path) {
                try fm.moveItem(at: targetURL, to: backupURL)
            }
            do {
                try fm.copyItem(at: sourceURL, to: targetURL)
            } catch {
                if fm.fileExists(atPath: backupURL.path) {
                    try? fm.moveItem(at: backupURL, to: targetURL)
                }
                exitCode = 2
            }
            if exitCode == 0 {
                try? fm.removeItem(at: backupURL)
                clearQuarantineRecursively(at: targetURL)
            }
        } catch {
            exitCode = 2
        }

        if relaunch && fm.fileExists(atPath: targetURL.path) {
            relaunchBundleViaOpen(targetURL)
        }
        return exitCode
    }

    private static func clearQuarantineRecursively(at root: URL) {
        let attrName = "com.apple.quarantine"
        _ = removexattr(root.path, attrName, 0)
        if let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let fileURL as URL in enumerator {
                _ = removexattr(fileURL.path, attrName, 0)
            }
        }
    }
}
