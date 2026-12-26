import AppKit
import WebKit

final class Probe: NSObject, WKNavigationDelegate {
    let useNew: Bool
    var saved: String?
    var asked: [String] = []
    lazy var files = PageDownloads { [weak self] file in
        self?.saved = file.lastPathComponent + " = " + ((try? String(contentsOf: file, encoding: .utf8)) ?? "unreadable")
        PageDownloads.discard(file)
    }
    init(useNew: Bool) { self.useNew = useNew }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        asked.append(String((action.request.url?.absoluteString ?? "").prefix(26)) + " download " + String(action.shouldPerformDownload))
        if useNew, PageDownloads.isFile(action.request.url, asksToDownload: action.shouldPerformDownload) {
            decisionHandler(.download)
            return
        }
        decisionHandler(AdBlockerRules.isAllowedNavigationURL(action.request.url, isMainFrame: action.targetFrame?.isMainFrame ?? true) ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        files.start(download)
    }
}
func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
NSApplication.shared.setActivationPolicy(.accessory)
for useNew in [false, true] {
    for way in ["detached", "attached"] {
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), configuration: WKWebViewConfiguration())
        let probe = Probe(useNew: useNew)
        web.navigationDelegate = probe
        web.loadHTMLString("<html><body>hello</body></html>", baseURL: URL(string: "https://cinejoy.pk/lists"))
        spin(2)
        web.evaluateJavaScript("(function(){var b=new Blob(['{\"lists\":1}'],{type:'application/json'});var u=URL.createObjectURL(b);var a=document.createElement('a');a.href=u;a.download='my lists.json';" + (way == "attached" ? "document.body.appendChild(a);" : "") + "a.click();setTimeout(function(){URL.revokeObjectURL(u)},0);return u})()")
        spin(3)
        print("RESULT", useNew ? "new" : "old", way, "asked:", probe.asked, "saved:", probe.saved ?? "nothing")
    }
}
