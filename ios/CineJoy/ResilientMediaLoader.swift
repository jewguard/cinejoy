import AVFoundation
import Foundation
import UniformTypeIdentifiers

private final class WeakLoaderBox {
    weak var value: ResilientMediaLoader?

    init(_ value: ResilientMediaLoader) {
        self.value = value
    }
}

private final class SharedSessionRouter: NSObject, URLSessionDataDelegate {
    private let lock = NSLock()
    private var tasks: [Int: WeakLoaderBox] = [:]

    func register(taskIdentifier: Int, loader: ResilientMediaLoader) {
        lock.lock()
        tasks[taskIdentifier] = WeakLoaderBox(loader)
        lock.unlock()
    }

    func unregister(taskIdentifiers: [Int]) {
        guard !taskIdentifiers.isEmpty else { return }
        lock.lock()
        for tid in taskIdentifiers {
            tasks.removeValue(forKey: tid)
        }
        lock.unlock()
    }

    private func loader(for taskIdentifier: Int, removeIfCompleted: Bool = false) -> ResilientMediaLoader? {
        lock.lock()
        guard let box = tasks[taskIdentifier] else {
            lock.unlock()
            return nil
        }
        let resolved = box.value
        if removeIfCompleted || resolved == nil {
            tasks.removeValue(forKey: taskIdentifier)
        }
        lock.unlock()
        return resolved
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let loader = loader(for: task.taskIdentifier) else {
            task.cancel()
            completionHandler(nil)
            return
        }
        loader.dispatchRedirect(
            session,
            task: task,
            willPerformHTTPRedirection: response,
            newRequest: request,
            completionHandler: completionHandler
        )
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let loader = loader(for: dataTask.taskIdentifier) else {
            completionHandler(.cancel)
            return
        }
        loader.dispatchResponse(
            session,
            dataTask: dataTask,
            didReceive: response,
            completionHandler: completionHandler
        )
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let loader = loader(for: dataTask.taskIdentifier) else {
            dataTask.cancel()
            return
        }
        loader.dispatchData(session, dataTask: dataTask, didReceive: data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let loader = loader(for: task.taskIdentifier, removeIfCompleted: true) else {
            return
        }
        loader.dispatchComplete(session, task: task, didCompleteWithError: error)
    }
}

private final class SharedMediaSessionPool {
    static let shared = SharedMediaSessionPool()

    private let lock = NSLock()
    private var entries: [(key: String, session: URLSession, router: SharedSessionRouter)] = []

    func acquire(headers: [String: String]) -> (URLSession, SharedSessionRouter) {
        let key = headers.keys.sorted().map { "\($0)=\(headers[$0] ?? "")" }.joined(separator: "\n")
        lock.lock()
        defer { lock.unlock() }
        if let idx = entries.firstIndex(where: { $0.key == key }) {
            let existing = entries.remove(at: idx)
            entries.append(existing)
            return (existing.session, existing.router)
        }
        let opQueue = OperationQueue()
        opQueue.maxConcurrentOperationCount = 1
        let router = SharedSessionRouter()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 15.0
        config.timeoutIntervalForResource = 14400.0
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config, delegate: router, delegateQueue: opQueue)
        entries.append((key: key, session: session, router: router))
        while entries.count > 4 {
            let evicted = entries.removeFirst()
            evicted.session.finishTasksAndInvalidate()
        }
        return (session, router)
    }
}

final class ResilientMediaLoader: NSObject, AVAssetResourceLoaderDelegate {

    static let resilientHTTPS = "cinejoy-resilient-https"
    static let resilientPiece = "cinejoy-resilient-piece"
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
        var isContentInfoProbe = false
        var isContentInfoPopulated = false
        var hasDeliveredBytes = false
        var requestedOffset: Int64 = 0
        var requestedLength = 0
        var requestsToEnd = true
        var remainingToSkip: Int64 = 0
        var remainingToDeliver: Int64?
        var sniffBuffer = Data()
        var manifestBuffer: Data?
        var sentRangeHeader = false
        var forceFullManifest = false
        var shouldRefetchFullManifest = false
        var shouldRetryInComplete = false
        var completedByRangeLimit = false
        var blocked = false
        var redirectCount = 0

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

    private struct PendingRetryEntry {
        let loadingRequest: AVAssetResourceLoadingRequest
        let workItem: DispatchWorkItem
    }

    private let maxRetries = 4
    static let maxRedirectHops = 5
    typealias HostResolver = (String) -> [String]
    private let workQueue = DispatchQueue(label: "pk.cinejoy.ios.resilient-media", qos: .userInitiated)
    private let session: URLSession
    private let sessionRouter: SharedSessionRouter
    private var activeLoads: [Int: ActiveLoadState] = [:]
    private var loadByRequest: [ObjectIdentifier: Int] = [:]
    private var pendingRetries: [ObjectIdentifier: PendingRetryEntry] = [:]
    private var isInvalidated = false
    private let customHeaders: [String: String]
    private let hostResolver: HostResolver?

    internal var underlyingSessionForTesting: URLSession {
        return session
    }

    static func resilientURL(from originalURL: URL, isPiece: Bool = false) -> URL {
        guard var components = URLComponents(url: originalURL, resolvingAgainstBaseURL: false) else {
            return originalURL
        }
        if components.scheme?.lowercased() == "https" {
            components.scheme = isPiece ? resilientPiece : resilientHTTPS
            return components.url ?? originalURL
        }
        return originalURL
    }

    static func originalURL(from customURL: URL) -> URL? {
        guard var components = URLComponents(url: customURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        if let scheme = components.scheme?.lowercased(), scheme == resilientHTTPS || scheme == resilientPiece {
            components.scheme = "https"
            return components.url
        }
        return customURL
    }

    static func loaderHeaders(_ raw: [String: String]) -> [String: String] {
        return AdBlockerRules.sanitizeMediaHeaders(raw).filter { $0.key.lowercased() != "range" }
    }

    init(customHeaders: [String: String] = [:], hostResolver: HostResolver? = nil) {
        let sanitized = Self.loaderHeaders(customHeaders)
        self.customHeaders = sanitized
        self.hostResolver = hostResolver
        let pooled = SharedMediaSessionPool.shared.acquire(headers: sanitized)
        self.session = pooled.0
        self.sessionRouter = pooled.1
        super.init()
    }

    func asset(for originalURL: URL, queue: DispatchQueue) -> AVURLAsset {
        let options = customHeaders.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": customHeaders]
        let asset = AVURLAsset(url: Self.resilientURL(from: originalURL), options: options)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    static func validateHostForMediaURL(_ url: URL, resolver: HostResolver? = nil) -> Bool {
        guard AdBlockerRules.isAllowedMediaURL(url.absoluteString),
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        return AdBlockerRules.resolveAndValidatePublicHost(host, resolver: resolver)
    }

    deinit {
        performInvalidationCleanup()
    }

    func invalidate() {
        workQueue.async { [weak self] in
            self?.performInvalidationCleanup()
        }
    }

    private func performInvalidationCleanup() {
        guard !isInvalidated else { return }
        isInvalidated = true
        for entry in pendingRetries.values {
            entry.workItem.cancel()
            if !entry.loadingRequest.isFinished {
                entry.loadingRequest.finishLoading(with: URLError(.cancelled))
            }
        }
        pendingRetries.removeAll()
        let taskIds = Array(activeLoads.keys)
        for state in activeLoads.values {
            state.task?.cancel()
            if !state.loadingRequest.isFinished {
                state.loadingRequest.finishLoading(with: URLError(.cancelled))
            }
        }
        activeLoads.removeAll()
        loadByRequest.removeAll()
        sessionRouter.unregister(taskIdentifiers: taskIds)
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
        let isPiece = reqURL.scheme?.lowercased() == Self.resilientPiece
        workQueue.async { [weak self] in
            if isPiece {
                self?.sendToSource(loadingRequest, targetURL: targetURL)
            } else {
                self?.performRequest(for: loadingRequest, targetURL: targetURL, attempt: 0)
            }
        }
        return true
    }

    private func sendToSource(_ loadingRequest: AVAssetResourceLoadingRequest, targetURL: URL) {
        if isInvalidated || loadingRequest.isFinished {
            return
        }
        if loadingRequest.isCancelled {
            loadingRequest.finishLoading(with: URLError(.cancelled))
            return
        }
        guard Self.validateHostForMediaURL(targetURL, resolver: hostResolver),
              let response = HTTPURLResponse(url: targetURL, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": targetURL.absoluteString]) else {
            loadingRequest.finishLoading(with: URLError(.cannotFindHost))
            return
        }
        loadingRequest.redirect = URLRequest(url: targetURL)
        loadingRequest.response = response
        loadingRequest.finishLoading()
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let reqKey = ObjectIdentifier(loadingRequest)
        workQueue.async { [weak self] in
            guard let self = self else { return }
            if let entry = self.pendingRetries.removeValue(forKey: reqKey) {
                entry.workItem.cancel()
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

        if !Self.validateHostForMediaURL(targetURL, resolver: hostResolver) {
            loadingRequest.finishLoading(with: URLError(.cannotFindHost))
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
        } else if loadingRequest.contentInformationRequest != nil {
            state.isContentInfoProbe = true
            urlRequest.setValue("bytes=0-1", forHTTPHeaderField: "Range")
            state.sentRangeHeader = true
        }

        let task = session.dataTask(with: urlRequest)
        state.task = task
        activeLoads[task.taskIdentifier] = state
        loadByRequest[reqKey] = task.taskIdentifier
        sessionRouter.register(taskIdentifier: task.taskIdentifier, loader: self)
        task.resume()
    }

    fileprivate func dispatchRedirect(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        workQueue.async { [weak self] in
            guard let self = self else {
                task.cancel()
                completionHandler(nil)
                return
            }
            self.handleHTTPRedirection(
                session,
                task: task,
                willPerformHTTPRedirection: response,
                newRequest: request,
                completionHandler: completionHandler
            )
        }
    }

    fileprivate func dispatchResponse(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        workQueue.async { [weak self] in
            guard let self = self else {
                completionHandler(.cancel)
                return
            }
            self.handleReceiveResponse(
                session,
                dataTask: dataTask,
                didReceive: response,
                completionHandler: completionHandler
            )
        }
    }

    fileprivate func dispatchData(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        workQueue.async { [weak self] in
            self?.handleReceiveData(session, dataTask: dataTask, didReceive: data)
        }
    }

    fileprivate func dispatchComplete(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        workQueue.async { [weak self] in
            self?.handleTaskComplete(session, task: task, didCompleteWithError: error)
        }
    }

    static func sanitizedRedirectRequest(
        from originalURL: URL?,
        to newRequest: URLRequest,
        customHeaderKeys: [String],
        redirectCount: Int = 0,
        resolver: HostResolver? = nil
    ) -> URLRequest? {
        guard redirectCount < maxRedirectHops,
              let newURL = newRequest.url,
              AdBlockerRules.isAllowedMediaURL(newURL.absoluteString) else {
            return nil
        }
        if let customResolver = resolver {
            guard validateHostForMediaURL(newURL, resolver: customResolver) else {
                return nil
            }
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
        let lowerBlocked = Set(
            customHeaderKeys.map { $0.lowercased() }.filter { $0 != "range" && $0 != "accept" && $0 != "accept-language" } +
                ["authorization", "cookie"]
        )
        if let fields = stripped.allHTTPHeaderFields {
            for fieldKey in fields.keys {
                if lowerBlocked.contains(fieldKey.lowercased()) {
                    stripped.setValue(nil, forHTTPHeaderField: fieldKey)
                }
            }
        }
        return stripped
    }

    private func handleHTTPRedirection(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let currentRedirectCount = activeLoads[task.taskIdentifier]?.redirectCount ?? 0
        let activeResolver = hostResolver ?? AdBlockerRules.resolveHostIPs
        guard !isInvalidated,
              let sanitized = Self.sanitizedRedirectRequest(
                  from: response.url ?? task.originalRequest?.url,
                  to: request,
                  customHeaderKeys: Array(customHeaders.keys),
                  redirectCount: currentRedirectCount,
                  resolver: activeResolver
              ) else {
            if let state = activeLoads[task.taskIdentifier] {
                state.blocked = true
            }
            task.cancel()
            completionHandler(nil)
            return
        }
        if let state = activeLoads[task.taskIdentifier] {
            state.redirectCount += 1
        }
        completionHandler(sanitized)
    }

    private func handleReceiveResponse(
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
            state.blocked = true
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
        if !(200...299).contains(http.statusCode) {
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

        let isPlaylistByHeader = state.resolvedURL.pathExtension.lowercased() == "m3u8" || state.mimeType.contains("mpegurl")
        if isPlaylistByHeader {
            state.isManifest = true
            if state.manifestBuffer == nil {
                state.manifestBuffer = Data()
            }
            if state.expectedContentLength > Int64(Self.maxManifestBytes) {
                completionHandler(.cancel)
                return
            }
        } else if state.isContentInfoProbe {
            populateContentInfo(for: state)
            state.completedByRangeLimit = true
            completionHandler(.cancel)
            return
        } else if !state.isManifest && http.statusCode == 200 {
            state.remainingToSkip = state.requestedOffset
            if !state.requestsToEnd && state.requestedLength > 0 {
                state.remainingToDeliver = Int64(state.requestedLength)
            }
        }

        completionHandler(.allow)
    }

    private func deliverMediaChunk(_ data: Data, state: ActiveLoadState, dataTask: URLSessionDataTask?) {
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
            dataTask?.cancel()
        }
    }

    private func handleReceiveData(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !isInvalidated, let state = activeLoads[dataTask.taskIdentifier] else {
            dataTask.cancel()
            return
        }
        if state.loadingRequest.isFinished || state.loadingRequest.isCancelled {
            dataTask.cancel()
            return
        }

        if !state.isManifest && !state.hasDeliveredBytes && !state.isContentInfoPopulated {
            state.sniffBuffer.append(data)
            if Self.looksLikeM3U8Playlist(state.sniffBuffer) {
                if state.statusCode == 206 && state.sentRangeHeader && !state.forceFullManifest {
                    state.shouldRefetchFullManifest = true
                    dataTask.cancel()
                    return
                }
                state.isManifest = true
                state.manifestBuffer = state.sniffBuffer
                state.sniffBuffer.removeAll(keepingCapacity: false)
                return
            }
            if state.sniffBuffer.count < 10 {
                return
            }
            let pending = state.sniffBuffer
            state.sniffBuffer.removeAll(keepingCapacity: false)
            populateContentInfo(for: state)
            deliverMediaChunk(pending, state: state, dataTask: dataTask)
            return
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

        deliverMediaChunk(data, state: state, dataTask: dataTask)
    }

    private func handleTaskComplete(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let state = activeLoads.removeValue(forKey: task.taskIdentifier) else {
            return
        }
        let reqKey = ObjectIdentifier(state.loadingRequest)
        loadByRequest.removeValue(forKey: reqKey)

        if isInvalidated || state.loadingRequest.isFinished {
            return
        }
        if state.blocked {
            state.loadingRequest.finishLoading(with: URLError(.cancelled))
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
        let isClientOrHardHttpError = state.statusCode >= 400 && !isRetryableHTTP
        let nsError = error as NSError?
        let isCanceledErr = nsError?.domain == NSURLErrorDomain && nsError?.code == NSURLErrorCancelled
        let canRetryTransport = !isClientOrHardHttpError && ((error != nil && !isCanceledErr) || state.shouldRetryInComplete || (error == nil && isRetryableHTTP))

        if canRetryTransport && !state.hasDeliveredBytes && state.attempt < maxRetries {
            let baseDelay = min(0.15 * pow(2.0, Double(state.attempt)), 1.2)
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
            pendingRetries[reqKey] = PendingRetryEntry(loadingRequest: state.loadingRequest, workItem: item)
            workQueue.asyncAfter(deadline: .now() + baseDelay + jitter, execute: item)
            return
        }

        if state.statusCode >= 400 {
            state.loadingRequest.finishLoading(with: URLError(PlaybackRetryRule.isTemporaryStatus(state.statusCode) ? .resourceUnavailable : .badServerResponse))
            return
        }
        if let err = error, !state.shouldRetryInComplete {
            state.loadingRequest.finishLoading(with: err)
            return
        }
        if state.statusCode == 0 {
            state.loadingRequest.finishLoading(with: URLError(.badServerResponse))
            return
        }

        if !state.isManifest && !state.sniffBuffer.isEmpty {
            let pending = state.sniffBuffer
            state.sniffBuffer.removeAll(keepingCapacity: false)
            if Self.looksLikeM3U8Playlist(pending) {
                state.isManifest = true
                state.manifestBuffer = pending
            } else {
                deliverMediaChunk(pending, state: state, dataTask: nil)
            }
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
                let outSlice = Self.sliceManifestPayload(
                    payload,
                    requestedOffset: dataRequest.requestedOffset,
                    requestedLength: dataRequest.requestedLength,
                    requestsToEnd: dataRequest.requestsAllDataToEndOfResource
                )
                if !outSlice.isEmpty {
                    dataRequest.respond(with: outSlice)
                }
            }
            state.loadingRequest.finishLoading()
            return
        }

        state.loadingRequest.finishLoading()
    }

    static func sliceManifestPayload(
        _ payload: Data,
        requestedOffset: Int64,
        requestedLength: Int,
        requestsToEnd: Bool
    ) -> Data {
        let total = payload.count
        let start = Int(min(max(0, requestedOffset), Int64(total)))
        if requestsToEnd || requestedLength <= 0 {
            return start == 0 ? payload : payload.subdata(in: start..<total)
        }
        let end = min(total, start.saturatingAdd(requestedLength))
        if start >= end {
            return Data()
        }
        return payload.subdata(in: start..<end)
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
        var bytes = [UInt8](data.prefix(16))
        if bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
            bytes.removeFirst(3)
        }
        let signature: [UInt8] = [0x23, 0x45, 0x58, 0x54, 0x4D, 0x33, 0x55]
        guard bytes.count >= signature.count else {
            return false
        }
        for idx in 0..<signature.count {
            if bytes[idx] != signature[idx] {
                return false
            }
        }
        return true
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

    static func resolveUTI(mimeType: String, url: URL, isManifest: Bool) -> String {
        if isManifest {
            return "com.apple.m3u-playlist"
        }
        if mimeType.contains("mp2t") || url.pathExtension.lowercased() == "ts" {
            return "public.mpeg-2-transport-stream"
        }
        let known = [UTType(mimeType: mimeType), UTType(filenameExtension: url.pathExtension)].compactMap { $0 }
        return (known.first { $0.conforms(to: .audiovisualContent) } ?? known.first ?? .mpeg4Movie).identifier
    }

    static func extractTotalLength(
        contentRange: String?,
        expectedContentLength: Int64,
        fallbackCount: Int
    ) -> Int64? {
        if let contentRange = contentRange,
           let slashIdx = contentRange.lastIndex(of: "/") {
            let totalPart = contentRange[contentRange.index(after: slashIdx)...].trimmingCharacters(in: .whitespaces)
            if totalPart == "*" {
                return nil
            }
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
        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let listsPlaylists = normalized.contains("\u{23}EXT-X-STREAM-INF")
        var rewrittenLines: [String] = []
        rewrittenLines.reserveCapacity(lines.count)

        for rawLine in lines {
            var line = rawLine
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                rewrittenLines.append(line)
                continue
            }
            if trimmed.hasPrefix("\u{23}") {
                if let regex = Self.uriRegex {
                    let matches = regex.matches(in: line, options: [], range: NSRange(line.startIndex..., in: line))
                    var dropTagLine = false
                    for match in matches.reversed() {
                        guard match.numberOfRanges >= 2,
                              let uriRange = Range(match.range(at: 1), in: line) else {
                            continue
                        }
                        let rawUri = String(line[uriRange])
                        guard let resolved = URL(string: rawUri, relativeTo: baseURL)?.absoluteURL,
                              AdBlockerRules.isAllowedMediaURL(resolved.absoluteString) else {
                            dropTagLine = true
                            break
                        }
                        let custom = resilientURL(from: resolved, isPiece: isPieceTag(trimmed)).absoluteString
                        line.replaceSubrange(uriRange, with: custom)
                    }
                    if dropTagLine {
                        continue
                    }
                }
                rewrittenLines.append(line)
                continue
            }
            if let resolved = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL,
               AdBlockerRules.isAllowedMediaURL(resolved.absoluteString) {
                rewrittenLines.append(resilientURL(from: resolved, isPiece: !listsPlaylists).absoluteString)
            }
        }
        return rewrittenLines.joined(separator: "\n")
    }

    private static func isPieceTag(_ line: String) -> Bool {
        return ["MAP", "PART", "PRELOAD-HINT"].contains { line.hasPrefix("\u{23}EXT-X-\($0):") }
    }
}

private extension Int {
    func saturatingAdd(_ other: Int) -> Int {
        let (result, overflow) = self.addingReportingOverflow(other)
        return overflow ? Int.max : result
    }
}
