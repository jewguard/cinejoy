import Foundation

enum StartupPolicy {
    static let splashSeconds: TimeInterval = 3.5
    static let slowLoadSeconds: TimeInterval = 20.0
    static let networkReturnDelaySeconds: TimeInterval = 0.6
    static let slowMessage = "Still connecting. Your connection looks slow."

    static func keepSplash(pageCommitted: Bool, errorVisible: Bool) -> Bool {
        return !pageCommitted && !errorVisible
    }

    static func retryOnNetworkReturn(wasLost: Bool, errorVisible: Bool, errorFromNetwork: Bool) -> Bool {
        return wasLost && errorVisible && errorFromNetwork
    }

    static func offersHome(failedURL: URL?) -> Bool {
        return (failedURL?.path ?? "").contains { $0 != "/" }
    }

    static let smallWindowOpenJS = "Array.prototype.some.call(document.querySelectorAll('video'), function(v) { return v.webkitPresentationMode === 'picture-in-picture'; })"

    static func allowSmallWindow(in preferences: NSObject) {
        if preferences.responds(to: Selector(("_setAllowsPictureInPictureMediaPlayback:"))) {
            preferences.setValue(true, forKey: "allowsPictureInPictureMediaPlayback")
        }
    }

    static func maySuspendMedia(isIdle: Bool, smallWindowOpen: Bool?, fullScreen: Bool) -> Bool {
        return isIdle && smallWindowOpen != true && !fullScreen
    }
}

enum PlaybackRetryRule {
    static let progressSeconds = 20.0
    static let maxQuickRetries = 3
    static let maxNetworkRetries = 40
    static let stallNoticeSeconds = 4.0
    static let stallRebuildSeconds = 25.0
    private static let networkCodes: Set<Int> = [
        NSURLErrorTimedOut,
        NSURLErrorCannotFindHost,
        NSURLErrorCannotConnectToHost,
        NSURLErrorNetworkConnectionLost,
        NSURLErrorDNSLookupFailed,
        NSURLErrorResourceUnavailable,
        NSURLErrorNotConnectedToInternet,
        -1018,
        -1019,
        -1020,
        NSURLErrorSecureConnectionFailed
    ]
    private static let refusedCodes: Set<Int> = [
        NSURLErrorFileDoesNotExist,
        NSURLErrorNoPermissionsToReadFile,
        NSURLErrorBadServerResponse
    ]

    private static func webCodes(_ error: Error?) -> [Int] {
        var codes: [Int] = []
        var current = error as NSError?
        var depth = 0
        while let item = current, depth < 6 {
            if item.domain == NSURLErrorDomain { codes.append(item.code) }
            current = item.userInfo[NSUnderlyingErrorKey] as? NSError
            depth += 1
        }
        return codes
    }

    static func isNetworkError(_ error: Error?) -> Bool {
        return webCodes(error).contains { networkCodes.contains($0) }
    }

    static func isRefused(_ error: Error?) -> Bool {
        return webCodes(error).contains { refusedCodes.contains($0) }
    }

    static func resumesAfterCall(pausedSeconds: TimeInterval?) -> Bool {
        return (pausedSeconds ?? 0) < 1
    }

    static func isTemporaryStatus(_ status: Int) -> Bool {
        return status == 408 || status == 425 || status == 429 || (500...599).contains(status)
    }

    static func delaySeconds(attempt: Int, network: Bool) -> Double? {
        guard attempt >= 0, attempt < (network ? maxNetworkRetries : maxQuickRetries) else { return nil }
        return min((network ? 1.0 : 0.5) * pow(2.0, Double(min(attempt, 3))), 8.0)
    }

    static func madeProgress(position: Double, from base: Double) -> Bool {
        guard position.isFinite, base.isFinite else { return false }
        return position > max(0, base) + progressSeconds
    }
}

struct PauseMemory {
    private(set) var since: TimeInterval?
    private var failedAt: TimeInterval?

    mutating func playerChanged(paused: Bool, itemReady: Bool, at now: TimeInterval) {
        since = paused ? (since ?? (itemReady ? now : nil)) : nil
    }

    mutating func failed(at now: TimeInterval) {
        failedAt = now
    }

    mutating func stopped(at now: TimeInterval) {
        since = since ?? now
        failedAt = nil
    }

    mutating func reconnect() -> Bool {
        guard let since = since else {
            return false
        }
        if let failedAt = failedAt, abs(since - failedAt) < 1 {
            self.since = nil
            return false
        }
        return true
    }

    func resumesAfterCall(at now: TimeInterval) -> Bool {
        return PlaybackRetryRule.resumesAfterCall(pausedSeconds: since.map { now - $0 })
    }
}
