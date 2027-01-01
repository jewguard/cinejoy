import AppKit

/// Checks GitHub Releases for a newer Apple Silicon DMG and offers the download link.
/// Nothing is installed automatically; the user always confirms first.
enum UpdateChecker {

    // Repository that publishes the GuruStream releases.
    static let repo = "Antisocialdude/GuruStreamm"
    static let assetName = "gurustreams-macos-arm64.dmg"

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    static func checkInBackground() {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else { return }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("GuruStream-macOS", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { data, response, _ in
            guard let data = data,
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String,
                  let assets = json["assets"] as? [[String: Any]],
                  let download = assets.first(where: { ($0["name"] as? String) == assetName })?["browser_download_url"] as? String,
                  download.hasPrefix("https://github.com/"),
                  isNewer(tag, than: currentVersion) else {
                return
            }
            DispatchQueue.main.async { present(tag: tag, downloadURL: download) }
        }.resume()
    }

    static func isNewer(_ tag: String, than current: String) -> Bool {
        func parts(_ version: String) -> [Int]? {
            let trimmed = version.hasPrefix("v") ? String(version.dropFirst()) : version
            let numbers = trimmed.split(separator: ".").compactMap { Int($0) }
            return numbers.count == 3 ? numbers : nil
        }
        guard let candidate = parts(tag), let installed = parts(current) else { return false }
        return installed.lexicographicallyPrecedes(candidate)
    }

    private static func present(tag: String, downloadURL: String) {
        let alert = NSAlert()
        alert.messageText = "GuruStream \(tag) is available"
        alert.informativeText = "Download the new version and replace the app in Applications."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn, let link = URL(string: downloadURL) {
            NSWorkspace.shared.open(link)
        }
    }
}
