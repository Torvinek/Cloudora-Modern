import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum TransferProfile: String, CaseIterable {
    case custom, lan, wan

    var title: String {
        switch self {
        case .custom: return tr("networkCustom")
        case .lan: return "LAN"
        case .wan: return "WAN"
        }
    }

    func parallelTransfers(custom: Int) -> Int {
        switch self {
        case .custom: return min(3, max(1, custom))
        case .lan: return 2
        case .wan: return 1
        }
    }
}

struct DownloadMeasurement {
    static let minimumSize: Int64 = 1_048_576
    static let sampleLimit = 8_388_608

    let bytes: Int64
    let responseSeconds: Double
    let transferSeconds: Double

    var megabitsPerSecond: Double { Double(bytes) * 8 / 1_000_000 / max(transferSeconds, 0.001) }

    static func sampleRange(size: Int64) throws -> MediaRange {
        guard size > 1 else { throw MediaProblem.invalidRange }
        // Some WebDAV servers reply with HTTP 200 when a range covers the entire file.
        let limit = min(Int64(sampleLimit), size - 1)
        return try MediaRange(first: 1, length: Int(limit), toEnd: false)
    }

    static func run(_ request: URLRequest, revision: StrongETag?, size: Int64) async throws -> Self {
        let range = try sampleRange(size: size)
        var sample = request
        sample.cachePolicy = .reloadIgnoringLocalCacheData
        range.apply(to: &sample, revision: revision)
        return try await DownloadSampleReader(range: range).read(sample)
    }
}

private final class DownloadSampleReader: RedirectPolicy, URLSessionDataDelegate, @unchecked Sendable {
    private let range: MediaRange
    private let lock = NSLock()
    private var completion: CheckedContinuation<DownloadMeasurement, Error>?
    private var outcome: Result<DownloadMeasurement, Error>?
    private var session: URLSession?
    private let started = ProcessInfo.processInfo.systemUptime
    private var responseTime = 0.0
    private var expected: Int64 = 0
    private var received: Int64 = 0

    init(range: MediaRange) { self.range = range }

    func read(_ request: URLRequest) async throws -> DownloadMeasurement {
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                start(request, completion: continuation)
            }
        }, onCancel: { self.finish(.failure(CancellationError())) })
    }

    private func start(_ request: URLRequest, completion: CheckedContinuation<DownloadMeasurement, Error>) {
        lock.lock()
        if let outcome = outcome {
            lock.unlock()
            completion.resume(with: outcome)
            return
        }
        let configuration = HTTP.configuration()
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)
        self.session = session
        self.completion = completion
        lock.unlock()

        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 30) { [weak self] in
            self?.finish(.failure(URLError(.timedOut)))
        }
        task.resume()
    }

    private func finish(_ result: Result<DownloadMeasurement, Error>) {
        lock.lock()
        guard outcome == nil else { lock.unlock(); return }
        outcome = result
        let completion = completion
        let session = session
        self.completion = nil
        self.session = nil
        lock.unlock()

        completion?.resume(with: result)
        if let session = session {
            DispatchQueue.global(qos: .utility).async { session.invalidateAndCancel() }
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        do {
            expected = try range.validate(response).bytes
            responseTime = ProcessInfo.processInfo.systemUptime
            completionHandler(.allow)
        } catch {
            finish(.failure(error))
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        received += Int64(data.count)
        if received > expected { finish(.failure(MediaProblem.invalidRange)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            finish(.failure(error))
        } else if expected > 0, received == expected {
            finish(.success(DownloadMeasurement(bytes: received, responseSeconds: responseTime - started,
                                                transferSeconds: ProcessInfo.processInfo.systemUptime - responseTime)))
        } else {
            finish(.failure(MediaProblem.invalidRange))
        }
    }
}
