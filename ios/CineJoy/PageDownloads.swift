import Foundation
import WebKit

final class PageDownloads: NSObject, WKDownloadDelegate {
    private let onReady: (URL) -> Void
    private var files: [ObjectIdentifier: URL] = [:]

    init(onReady: @escaping (URL) -> Void) {
        self.onReady = onReady
        super.init()
    }

    static func isFile(_ url: URL?, asksToDownload: Bool) -> Bool {
        guard asksToDownload, let raw = url?.absoluteString, raw.hasPrefix("blob:") else { return false }
        return AdBlockerRules.isCineJoyHttpsURL(URL(string: String(raw.dropFirst(5))))
    }

    static func fileName(_ suggested: String) -> String {
        let kept = suggested.map { ("/\\:*?\"<>|".contains($0) || $0.isNewline) ? "_" : $0 }
        let name = String(kept.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return name.isEmpty ? "cinejoy" : name
    }

    static func discard(_ file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    func start(_ download: WKDownload) {
        download.delegate = self
    }

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cinejoy-" + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            completionHandler(nil)
            return
        }
        let file = folder.appendingPathComponent(Self.fileName(suggestedFilename))
        files[ObjectIdentifier(download)] = file
        completionHandler(file)
    }

    func downloadDidFinish(_ download: WKDownload) {
        if let file = files.removeValue(forKey: ObjectIdentifier(download)) {
            onReady(file)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        if let file = files.removeValue(forKey: ObjectIdentifier(download)) {
            Self.discard(file)
        }
    }
}
