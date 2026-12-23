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
}

enum PlaybackRetryRule {
    static let progressSeconds = 20.0

    static func madeProgress(position: Double, from base: Double) -> Bool {
        guard position.isFinite, base.isFinite else { return false }
        return position > max(0, base) + progressSeconds
    }
}
