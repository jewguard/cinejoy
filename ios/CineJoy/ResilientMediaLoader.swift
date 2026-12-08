import AVFoundation
import Foundation
import UniformTypeIdentifiers

final class ResilientMediaLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate {

    static let resilientHTTPS = "cinejoy-resilient-https"
    static let maxManifestBytes = 4 * 1024 * 1024

    private static let uriRegex = try? NSRegularExpression(pattern: "URI=\"([^\"]+)\"", options: [])

    private final class ActiveLoadState {
        let loadingRequest: AVAssetResourceLoadingRequest
        let targetURL: URL
        let attempt: Int
        var task: URLSessionDataTask?
        var statusCode = 0
        var resolvedURL: URL
        var mimeType = ""
        var expectedContentLength: Int64 = -1
        var acceptRanges = ""
        var contentRangeHeader: String?
        var isManifest = false
        var isContentInfoPopulated = false
        var hasDeliveredBytes = false
        var requestedOffset: Int64 = 0
        var requestedLength = 0
        var requestsToEnd = true
        var remainingToSkip: Int64 = 0
        var remainingToDeliver: Int64?
        var manifestBuffer: Data?
        var sentRangeHeader = false
        var forceFullManifest = false
        var shouldRefetchFullManifest = false
        var shouldRetryInComplete = false
        var completedByRangeLimit = false

        init(
            loadingRequest: AVAssetResourceLoadingRequest,
            targetURL: URL,
            attempt: Int
        ) {
            self.loadingRequest = loadingRequest
            self.targetURL = targetURL
            self.attempt = attempt
            self.resolvedURL = targetURL
            self.requestedOffset = loadingRequest.dataRequest?.requestedOffset ?? 0
            self.requestedLength = loadingRequest.dataRequest?.requestedLength ?? 0
            self.requestsToEnd = loadingRequest.dataRequest?.requestsAllDataToEndOfResource ?? true
        }
    }

    private let maxRetries = 4
    private let workQueue = DispatchQueue(label: "pk.cinejoy.ios.resilient-media", qos: .userInitiated)
    private let delegateOpQueue: OperationQueue
    private var session: URLSession!
    private var activeLoads: [Int: ActiveLoadState] = [:]
    private var loadByRequest: [ObjectIdentifier: Int] = [:]
    private var pendingRetries: [ObjectIdentifier: DispatchWorkItem] = [:]
    private var isInvalidated = false
    private let customHeaders: [String: String]

    static func resilientURL(from originalURL: URL) -> URL {
        guard var components = URLComponents(url: originalURL, resolvingAgainstBaseURL: false) else {
            return originalURL
        }
        if components.scheme?.lowercased() == "https" {
            components.scheme = resilientHTTPS
            return components.url ?? originalURL
        }
        return originalURL
    }

    static func originalURL(from customURL: URL) -> URL? {
        guard var components = URLComponents(url: customURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        if components.scheme?.lowercased() == resilientHTTPS {
            components.scheme = "https"
            return components.url
        }
        return customURL
    }

    init(customHeaders: [String: String] = [:]) {
        self.customHeaders = AdBlockerRules.sanitizeMediaHeaders(customHeaders)
        let opQueue = OperationQueue()
        opQueue.maxConcurrentOperationCount = 1
        opQueue.underlyingQueue = workQueue
        self.delegateOpQueue = opQueue
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 15.0
        config.timeoutIntervalForResource = 45.0
        config.waitsForConnectivity = true
        config.httpMaximumConnectionsPerHost = 4
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: opQueue)
    }

    deinit {
        invalidate()
    }

    func invalidate() {
        workQueue.async { [weak self] in
            guard let self = self, !self.isInvalidated else { return }
            self.isInvalidated = true
            for retryItem in self.pendingRetries.values {
                retryItem.cancel()
            }
            self.pendingRetries.removeAll()
            for state in self.activeLoads.values {
                state.task?.cancel()
                if !state.loadingRequest.isFinished {
                    state.loadingRequest.finishLoading(with: URLError(.cancelled))
                }
            }
            self.activeLoads.removeAll()
            self.loadByRequest.removeAll()
            self.session.invalidateAndCancel()
        }
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let reqURL = loadingRequest.request.url,
              let targetURL = Self.originalURL(from: reqURL) else {
            return false
        }
        if !AdBlockerRules.isAllowedMediaURL(targetURL.absoluteString) {
            loadingRequest.finishLoading(with: URLError(.cancelled))
            return true
        }
        workQueue.async { [weak self] in
            self?.performRequest(for: loadingRequest, targetURL: targetURL, attempt: 0)
        }
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let reqKey = ObjectIdentifier(loadingRequest)
        workQueue.async { [weak self] in
            guard let self = self else { return }
            if let retryItem = self.pendingRetries.removeValue(forKey: reqKey) {
                retryItem.cancel()
            }
            if let taskId = self.loadByRequest.removeValue(forKey: reqKey),
               let state = self.activeLoads.removeValue(forKey: taskId) {
                state.task?.cancel()
            }
            if !loadingRequest.isFinished {
                loadingRequest.finishLoading(with: URLError(.cancelled))
            }
        }
    }

    private func performRequest(
        for loadingRequest: AVAssetResourceLoadingRequest,
        targetURL: URL,
        attempt: Int,
        forceFullManifest: Bool = false
    ) {
        let reqKey = ObjectIdentifier(loadingRequest)
        pendingRetries.removeValue(forKey: reqKey)
        if isInvalidated || loadingRequest.isFinished {
            return
        }
        if loadingRequest.isCancelled {
            loadingRequest.finishLoading(with: URLError(.cancelled))
            return
        }

        var urlRequest = URLRequest(url: targetURL)
        urlRequest.timeoutInterval = 15.0
        for (headerKey, headerVal) in customHeaders {
            urlRequest.setValue(headerVal, forHTTPHeaderField: headerKey)
        }

        let state = ActiveLoadState(loadingRequest: loadingRequest, targetURL: targetURL, attempt: attempt)
        state.forceFullManifest = forceFullManifest
        let isLikelyPlaylist = forceFullManifest || targetURL.pathExtension.lowercased() == "m3u8"
        if isLikelyPlaylist {
            state.isManifest = true
            state.manifestBuffer = Data()
        } else if loadingRequest.dataRequest != nil {
            if !state.requestsToEnd && state.requestedLength > 0 {
                let end = state.requestedOffset + Int64(state.requestedLength) - 1
                urlRequest.setValue("bytes=\(state.requestedOffset)-\(end)", forHTTPHeaderField: "Range")
                state.sentRangeHeader = true
            } else if state.requestedOffset > 0 {
                urlRequest.setValue("bytes=\(state.requestedOffset)-", forHTTPHeaderField: "Range")
                state.sentRangeHeader = true
            }
        }

        let task = session.dataTask(with: urlRequest)
        state.task = task
        activeLoads[task.taskIdentifier] = state
        loadByRequest[reqKey] = task.taskIdentifier
        task.resume()
    }

    static func sanitizedRedirectRequest(
        from originalURL: URL?,
        to newRequest: URLRequest,
        customHeaderKeys: [String]
    ) -> URLRequest? {
        guard let newURL = newRequest.url,
              AdBlockerRules.isAllowedMediaURL(newURL.absoluteString) else {
            return nil
        }
        let sameOrigin: Bool
        if let orig = originalURL,
           orig.scheme?.lowercased() == newURL.scheme?.lowercased(),
           orig.host?.lowercased() == newURL.host?.lowercased(),
           (orig.port ?? 443) == (newURL.port ?? 443) {
            sameOrigin = true
        } else {
            sameOrigin = false
        }
        if sameOrigin {
            return newRequest
        }
        var stripped = newRequest
        let lowerBlocked = Set(customHeaderKeys.map { $0.lowercased() } + ["authorization", "cookie"])
        if let fields = stripped.allHTTPHeaderFields {
            for fieldKey in fields.keys {
                if lowerBlocked.contains(fieldKey.lowercased()) {
                    stripped.setValue(nil, forHTTPHeaderField: fieldKey)
                }
            }
        }
        return stripped
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard !isInvalidated,
              let sanitized = Self.sanitizedRedirectRequest(
                  from: response.url ?? task.originalRequest?.url,
                  to: request,
                  customHeaderKeys: Array(customHeaders.keys)
              ) else {
            completionHandler(nil)
            return
        }
        completionHandler(sanitized)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard !isInvalidated, let state = activeLoads[dataTask.taskIdentifier] else {
            completionHandler(.cancel)
            return
        }
        if state.loadingRequest.isFinished || state.loadingRequest.isCancelled {
            completionHandler(.cancel)
            return
        }
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }
        if let url = http.url, !AdBlockerRules.isAllowedMediaURL(url.absoluteString) {
            completionHandler(.cancel)
            return
        }

        state.statusCode = http.statusCode
        state.resolvedURL = http.url ?? state.targetURL
        state.mimeType = (http.mimeType ?? "").lowercased()
        state.expectedContentLength = http.expectedContentLength
        state.acceptRanges = (http.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased()
        state.contentRangeHeader = http.value(forHTTPHeaderField: "Content-Range")

        let isRetryable = http.statusCode == 408 || http.statusCode == 429 || (http.statusCode >= 500 && http.statusCode <= 599)
        if isRetryable && state.attempt < maxRetries && !state.hasDeliveredBytes {
            state.shouldRetryInComplete = true
            completionHandler(.cancel)
            return
        }
        if http.statusCode >= 400 {
            completionHandler(.cancel)
            return
        }
        if Self.shouldRefetchManifestWithoutRange(
            statusCode: http.statusCode,
            mimeType: state.mimeType,
            resolvedURL: state.resolvedURL,
            sentRangeHeader: state.sentRangeHeader,
            forceFullManifest: state.forceFullManifest
        ) {
            state.shouldRefetchFullManifest = true
            completionHandler(.cancel)
            return
        }

        if state.resolvedURL.pathExtension.lowercased() == "m3u8" || state.mimeType.contains("mpegurl") {
            state.isManifest = true
            if state.manifestBuffer == nil {
                state.manifestBuffer = Data()
            }
            if state.expectedContentLength > Int64(Self.maxManifestBytes) {
                completionHandler(.cancel)
                return
            }
        } else if !state.isManifest && http.statusCode == 200 {
            state.remainingToSkip = state.requestedOffset
            if !state.requestsToEnd && state.requestedLength > 0 {
                state.remainingToDeliver = Int64(state.requestedLength)
            }
        }

        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !isInvalidated, let state = activeLoads[dataTask.taskIdentifier] else {
            dataTask.cancel()
            return
        }
        if state.loadingRequest.isFinished || state.loadingRequest.isCancelled {
            dataTask.cancel()
            return
        }

        if !state.isManifest && !state.hasDeliveredBytes && !state.isContentInfoPopulated {
            if Self.looksLikeM3U8Playlist(data) {
                if state.statusCode == 206 && state.sentRangeHeader && !state.forceFullManifest {
                    state.shouldRefetchFullManifest = true
                    dataTask.cancel()
                    return
                }
                state.isManifest = true
                state.manifestBuffer = Data()
            } else {
                populateContentInfo(for: state)
            }
        }

        if state.isManifest {
            let currentCount = state.manifestBuffer?.count ?? 0
            if currentCount + data.count > Self.maxManifestBytes {
                state.manifestBuffer = nil
                dataTask.cancel()
                return
            }
            state.manifestBuffer?.append(data)
            return
        }

        if !state.isContentInfoPopulated {
            populateContentInfo(for: state)
        }

        let slice = Self.sliceForRangeDelivery(
            chunkCount: data.count,
            remainingToSkip: state.remainingToSkip,
            remainingToDeliver: state.remainingToDeliver
        )
        state.remainingToSkip = slice.nextSkip
        state.remainingToDeliver = slice.nextDeliver

        if slice.sliceEnd > slice.sliceStart, let dataRequest = state.loadingRequest.dataRequest {
            let outChunk: Data
            if slice.sliceStart == 0 && slice.sliceEnd == data.count {
                outChunk = data
            } else {
                outChunk = data.subdata(in: slice.sliceStart..<slice.sliceEnd)
            }
            state.hasDeliveredBytes = true
            dataRequest.respond(with: outChunk)
        }

        if slice.reachedLimit {
            state.completedByRangeLimit = true
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let state = activeLoads.removeValue(forKey: task.taskIdentifier) else {
            return
        }
        let reqKey = ObjectIdentifier(state.loadingRequest)
        loadByRequest.removeValue(forKey: reqKey)

        if isInvalidated || state.loadingRequest.isFinished {
            return
        }
        if state.loadingRequest.isCancelled {
            state.loadingRequest.finishLoading(with: URLError(.cancelled))
            return
        }
        if state.shouldRefetchFullManifest {
            performRequest(
                for: state.loadingRequest,
                targetURL: state.targetURL,
                attempt: state.attempt,
                forceFullManifest: true
            )
            return
        }
        if Self.isRangeLimitCompletion(
            completedByRangeLimit: state.completedByRangeLimit,
            requestCancelled: state.loadingRequest.isCancelled
        ) {
            state.loadingRequest.finishLoading()
            return
        }

        let isRetryableHTTP = state.shouldRetryInComplete ||
            state.statusCode == 408 || state.statusCode == 429 || (state.statusCode >= 500 && state.statusCode <= 599)
        let nsError = error as NSError?
        let isCanceledErr = nsError?.domain == NSURLErrorDomain && nsError?.code == NSURLErrorCancelled
        let canRetryTransport = (error != nil && !isCanceledErr) || state.shouldRetryInComplete || (error == nil && isRetryableHTTP)

        if canRetryTransport && !state.hasDeliveredBytes && state.attempt < maxRetries {
            let baseDelay = min(0.35 * pow(2.0, Double(state.attempt)), 3.2)
            let jitter = Double.random(in: 0.0...0.12)
            let item = DispatchWorkItem { [weak self] in
                guard let self = self, !self.isInvalidated else { return }
                self.performRequest(
                    for: state.loadingRequest,
                    targetURL: state.targetURL,
                    attempt: state.attempt + 1,
                    forceFullManifest: state.forceFullManifest
                )
            }
            pendingRetries[reqKey] = item
            workQueue.asyncAfter(deadline: .now() + baseDelay + jitter, execute: item)
            return
        }

        if let err = error, !state.shouldRetryInComplete {
            state.loadingRequest.finishLoading(with: err)
            return
        }
        if state.statusCode >= 400 || state.statusCode == 0 {
            state.loadingRequest.finishLoading(with: URLError(.badServerResponse))
            return
        }

        if state.isManifest {
            var payload = state.manifestBuffer ?? Data()
            if let text = String(data: payload, encoding: .utf8) {
                let rewritten = Self.rewritePlaylist(text, baseURL: state.resolvedURL)
                if let rewrittenData = rewritten.data(using: .utf8) {
                    payload = rewrittenData
                }
            }
            if let infoRequest = state.loadingRequest.contentInformationRequest {
                infoRequest.contentType = "com.apple.m3u-playlist"
                infoRequest.isByteRangeAccessSupported = false
                infoRequest.contentLength = Int64(payload.count)
            }
            if let dataRequest = state.loadingRequest.dataRequest {
                dataRequest.respond(with: payload)
            }
            state.loadingRequest.finishLoading()
            return
        }

        state.loadingRequest.finishLoading()
    }

    private func populateContentInfo(for state: ActiveLoadState) {
        state.isContentInfoPopulated = true
        guard let infoRequest = state.loadingRequest.contentInformationRequest else {
            return
        }
        infoRequest.contentType = Self.resolveUTI(
            mimeType: state.mimeType,
            url: state.resolvedURL,
            isManifest: false
        )
        infoRequest.isByteRangeAccessSupported = state.acceptRanges.contains("bytes") || state.statusCode == 206
        if let totalLength = Self.extractTotalLength(
            contentRange: state.contentRangeHeader,
            expectedContentLength: state.expectedContentLength,
            fallbackCount: 0
        ), totalLength > 0 {
            infoRequest.contentLength = totalLength
        }
    }

    static func shouldRefetchManifestWithoutRange(
        statusCode: Int,
        mimeType: String,
        resolvedURL: URL,
        sentRangeHeader: Bool,
        forceFullManifest: Bool
    ) -> Bool {
        guard statusCode == 206, sentRangeHeader, !forceFullManifest else {
            return false
        }
        let lowerMime = mimeType.lowercased()
        return lowerMime.contains("mpegurl") || resolvedURL.pathExtension.lowercased() == "m3u8"
    }

    static func looksLikeM3U8Playlist(_ data: Data) -> Bool {
        guard data.count >= 7,
              let prefix = String(data: data.prefix(16), encoding: .utf8) else {
            return false
        }
        return prefix.hasPrefix("\u{23}EXTM3U")
    }

    static func sliceForRangeDelivery(
        chunkCount: Int,
        remainingToSkip: Int64,
        remainingToDeliver: Int64?
    ) -> (sliceStart: Int, sliceEnd: Int, nextSkip: Int64, nextDeliver: Int64?, reachedLimit: Bool) {
        if let remDeliver = remainingToDeliver, remDeliver <= 0 {
            return (0, 0, remainingToSkip, 0, true)
        }
        var sliceStart = 0
        var nextSkip = remainingToSkip
        if nextSkip > 0 {
            if nextSkip >= Int64(chunkCount) {
                return (0, 0, nextSkip - Int64(chunkCount), remainingToDeliver, false)
            }
            sliceStart = Int(nextSkip)
            nextSkip = 0
        }
        var sliceEnd = chunkCount
        var nextDeliver = remainingToDeliver
        var reachedLimit = false
        if let remDeliver = remainingToDeliver {
            let available = Int64(sliceEnd - sliceStart)
            if available >= remDeliver {
                sliceEnd = sliceStart + Int(remDeliver)
                nextDeliver = 0
                reachedLimit = true
            } else {
                nextDeliver = remDeliver - available
            }
        }
        return (sliceStart, sliceEnd, nextSkip, nextDeliver, reachedLimit)
    }

    static func isRangeLimitCompletion(completedByRangeLimit: Bool, requestCancelled: Bool) -> Bool {
        return completedByRangeLimit && !requestCancelled
    }

    private static func resolveUTI(mimeType: String, url: URL, isManifest: Bool) -> String {
        if isManifest {
            return "com.apple.m3u-playlist"
        }
        if mimeType.contains("mp2t") || url.pathExtension.lowercased() == "ts" {
            return "public.mpeg-2-transport-stream"
        }
        if let utType = UTType(mimeType: mimeType) {
            return utType.identifier
        }
        if let extType = UTType(filenameExtension: url.pathExtension) {
            return extType.identifier
        }
        return UTType.mpeg4Movie.identifier
    }

    static func extractTotalLength(
        contentRange: String?,
        expectedContentLength: Int64,
        fallbackCount: Int
    ) -> Int64? {
        if let contentRange = contentRange,
           let slashIdx = contentRange.lastIndex(of: "/") {
            let totalPart = contentRange[contentRange.index(after: slashIdx)...].trimmingCharacters(in: .whitespaces)
            if let total = Int64(totalPart) {
                return total
            }
        }
        if expectedContentLength > 0 {
            return expectedContentLength
        }
        return fallbackCount > 0 ? Int64(fallbackCount) : nil
    }

    static func rewritePlaylist(_ content: String, baseURL: URL) -> String {
        let lines = content.components(separatedBy: .newlines)
        var rewrittenLines: [String] = []
        rewrittenLines.reserveCapacity(lines.count)

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                rewrittenLines.append(line)
                continue
            }
            if trimmed.hasPrefix("\u{23}") {
                if let regex = Self.uriRegex,
                   let match = regex.firstMatch(in: line, options: [], range: NSRange(line.startIndex..., in: line)),
                   match.numberOfRanges >= 2,
                   let uriRange = Range(match.range(at: 1), in: line) {
                    let rawUri = String(line[uriRange])
                    if let resolved = URL(string: rawUri, relativeTo: baseURL)?.absoluteURL {
                        let custom = resilientURL(from: resolved).absoluteString
                        var updatedLine = line
                        updatedLine.replaceSubrange(uriRange, with: custom)
                        rewrittenLines.append(updatedLine)
                        continue
                    }
                }
                rewrittenLines.append(line)
                continue
            }
            if let resolved = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL {
                rewrittenLines.append(resilientURL(from: resolved).absoluteString)
            } else {
                rewrittenLines.append(line)
            }
        }
        return rewrittenLines.joined(separator: "\n")
    }
}
