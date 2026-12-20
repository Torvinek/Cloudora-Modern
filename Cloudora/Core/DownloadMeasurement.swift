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

    static func run(_ request: URLRequest, revision: StrongETag?, size: Int64) async throws -> Self {
        let range = try MediaRange(first: 0, length: Int(min(Int64(sampleLimit), size)), toEnd: false)
        var sample = request
        sample.cachePolicy = .reloadIgnoringLocalCacheData
        range.apply(to: &sample, revision: revision)
        let stream = AsyncThrowingStream<Self, Error> { continuation in
            let configuration = HTTP.configuration()
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 30
            let delegate = DownloadSampleReader(range: range, completion: continuation)
            let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            continuation.onTermination = { _ in session.invalidateAndCancel() }
            session.dataTask(with: sample).resume()
        }
        var result = stream.makeAsyncIterator()
        guard let measurement = try await result.next() else { throw CancellationError() }
        return measurement
    }
}

private final class DownloadSampleReader: RedirectPolicy, URLSessionDataDelegate, @unchecked Sendable {
    private let range: MediaRange
    private let completion: AsyncThrowingStream<DownloadMeasurement, Error>.Continuation
    private let started = ProcessInfo.processInfo.systemUptime
    private var responseTime = 0.0
    private var expected: Int64 = 0
    private var received: Int64 = 0
    private var failure: Error?

    init(range: MediaRange, completion: AsyncThrowingStream<DownloadMeasurement, Error>.Continuation) {
        self.range = range
        self.completion = completion
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            expected = try range.validate(response).bytes
            responseTime = ProcessInfo.processInfo.systemUptime
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        received += Int64(data.count)
        if received > expected {
            failure = MediaProblem.invalidRange
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = failure ?? error {
            completion.finish(throwing: error)
        } else if expected > 0, received == expected {
            completion.yield(DownloadMeasurement(bytes: received, responseSeconds: responseTime - started,
                                                 transferSeconds: ProcessInfo.processInfo.systemUptime - responseTime))
            completion.finish()
        } else {
            completion.finish(throwing: MediaProblem.invalidRange)
        }
    }
}
