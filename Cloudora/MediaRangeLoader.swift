import AVFoundation
import UniformTypeIdentifiers

final class MediaRangeLoader: RedirectPolicy, AVAssetResourceLoaderDelegate, URLSessionDataDelegate, @unchecked Sendable {
    private final class Read {
        let loading: AVAssetResourceLoadingRequest
        let range: MediaRange
        let task: URLSessionDataTask
        var left: Int64?

        init(loading: AVAssetResourceLoadingRequest, range: MediaRange, task: URLSessionDataTask) {
            self.loading = loading
            self.range = range
            self.task = task
        }
    }

    private let queue = DispatchQueue(label: "pl.torvin.cloudora.player")
    private var session: URLSession?
    private let original: URLRequest
    private let virtualURL: URL
    private let hint: UTType?
    private let onError: (Error) -> Void
    private var requests = [Int: Read]()
    private var known: MediaResponse?
    let asset: AVURLAsset

    init(request: URLRequest, name: String, onError: @escaping (Error) -> Void) throws {
        var components = URLComponents()
        components.scheme = "cloudora-media"
        components.host = "asset"
        components.path = "/" + name
        guard let virtualURL = components.url else { throw CloudError.address }
        original = request
        self.virtualURL = virtualURL
        hint = UTType(filenameExtension: (name as NSString).pathExtension)
        self.onError = onError
        asset = AVURLAsset(url: virtualURL)
        super.init()
        let delegate = OperationQueue()
        delegate.maxConcurrentOperationCount = 1
        delegate.underlyingQueue = queue
        session = URLSession(configuration: HTTP.configuration(), delegate: self, delegateQueue: delegate)
        asset.resourceLoader.setDelegate(self, queue: queue)
    }

    func close() {
        queue.async {
            let finishing = Array(self.requests.values)
            self.requests.removeAll()
            for item in finishing {
                if !item.loading.isFinished && !item.loading.isCancelled {
                    item.loading.finishLoading(with: CancellationError())
                }
            }
            self.session?.invalidateAndCancel()
            self.session = nil
        }
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard loadingRequest.request.url == virtualURL, let session = session else { return false }
        do {
            let range: MediaRange
            if let data = loadingRequest.dataRequest {
                let first = max(data.requestedOffset, data.currentOffset)
                guard data.requestedOffset >= 0, data.requestedLength >= 0 else { throw MediaProblem.invalidRange }
                let requested = Int64(data.requestedLength)
                let alreadyRead = min(requested, first - data.requestedOffset)
                let remaining = requested - alreadyRead
                if remaining <= 0 && !data.requestsAllDataToEndOfResource {
                    loadingRequest.finishLoading()
                    return true
                }
                range = try MediaRange(first: first, length: Int(remaining), toEnd: data.requestsAllDataToEndOfResource)
            } else if let known = known {
                fill(loadingRequest.contentInformationRequest, known)
                loadingRequest.finishLoading()
                return true
            } else {
                range = try MediaRange(first: 0, length: 1, toEnd: false)
            }
            var request = original
            range.apply(to: &request, revision: known?.revision)
            let task = session.dataTask(with: request)
            requests[task.taskIdentifier] = Read(loading: loadingRequest, range: range, task: task)
            task.resume()
        } catch {
            loadingRequest.finishLoading(with: error)
            onError(error)
        }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        guard let key = requests.first(where: { $0.value.loading === loadingRequest })?.key else { return }
        requests.removeValue(forKey: key)?.task.cancel()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let read = requests[dataTask.taskIdentifier] else { completionHandler(.cancel); return }
        do {
            let info = try read.range.validate(response)
            if let known = known {
                guard known.length == info.length, known.revision == nil || known.revision == info.revision else {
                    throw MediaProblem.changed
                }
            }
            if known?.revision == nil { known = info }
            fill(read.loading.contentInformationRequest, info)
            read.left = info.bytes
            completionHandler(.allow)
        } catch CloudError.http(412) {
            fail(read, error: MediaProblem.changed)
            completionHandler(.cancel)
        } catch {
            fail(read, error: error)
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let read = requests[dataTask.taskIdentifier] else { return }
        guard let left = read.left, Int64(data.count) <= left else {
            fail(read, error: MediaProblem.invalidRange)
            dataTask.cancel()
            return
        }
        read.loading.dataRequest?.respond(with: data)
        read.left = left - Int64(data.count)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let read = requests.removeValue(forKey: task.taskIdentifier), !read.loading.isCancelled else { return }
        if let error = error {
            read.loading.finishLoading(with: error)
            if (error as? URLError)?.code != .cancelled { onError(error) }
        } else if read.left == 0 {
            read.loading.finishLoading()
        } else {
            read.loading.finishLoading(with: MediaProblem.invalidRange)
            onError(MediaProblem.invalidRange)
        }
    }

    private func fill(_ request: AVAssetResourceLoadingContentInformationRequest?, _ information: MediaResponse) {
        let mime = information.mime.flatMap { UTType(mimeType: $0) }
        let type = mime == .data || mime == nil ? hint : mime
        request?.contentType = type?.identifier ?? UTType.data.identifier
        request?.contentLength = information.length
        request?.isByteRangeAccessSupported = true
    }

    private func fail(_ read: Read, error: Error) {
        requests.removeValue(forKey: read.task.taskIdentifier)
        if !read.loading.isCancelled {
            read.loading.finishLoading(with: error)
            onError(error)
        }
    }
}
