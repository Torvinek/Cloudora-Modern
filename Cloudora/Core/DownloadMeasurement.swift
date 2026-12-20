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
    let responseSeconds: Double?
    let transferSeconds: Double

    var megabitsPerSecond: Double { Double(bytes) * 8 / 1_000_000 / max(transferSeconds, 0.001) }

    static func run(_ request: URLRequest, revision: StrongETag?, size: Int64) async throws -> Self {
        guard size > 1 else { throw MediaProblem.invalidRange }
        // Some WebDAV servers reply with HTTP 200 when a range covers the entire file.
        let limit = min(Int64(sampleLimit), size - 1)
        let range = try MediaRange(first: 1, length: Int(limit), toEnd: false)
        var sample = request
        sample.cachePolicy = .reloadIgnoringLocalCacheData
        range.apply(to: &sample, revision: revision)
        sample.timeoutInterval = 20
        let meter = DownloadSampleReader(limit: limit)
        let start = ProcessInfo.processInfo.systemUptime
        let (file, response): (URL, URLResponse)
        do {
            (file, response) = try await HTTP.session.download(for: sample, delegate: meter)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            if meter.rejected { throw MediaProblem.invalidRange }
            throw error
        }
        defer { try? FileManager.default.removeItem(at: file) }
        let info = try range.validate(response)
        let bytes = Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        guard bytes == info.bytes else { throw MediaProblem.invalidRange }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        return DownloadMeasurement(bytes: bytes, responseSeconds: meter.responseSeconds,
                                   transferSeconds: meter.transferSeconds ?? elapsed)
    }
}

private final class DownloadSampleReader: RedirectPolicy, URLSessionDownloadDelegate, @unchecked Sendable {
    private let limit: Int64
    private let lock = NSLock()
    private var invalid = false
    private var timing: URLSessionTaskTransactionMetrics?

    init(limit: Int64) { self.limit = limit }

    var rejected: Bool {
        lock.lock()
        defer { lock.unlock() }
        return invalid
    }

    var responseSeconds: Double? {
        lock.lock()
        defer { lock.unlock() }
        guard let start = timing?.fetchStartDate, let end = timing?.responseStartDate else { return nil }
        return max(0, end.timeIntervalSince(start))
    }

    var transferSeconds: Double? {
        lock.lock()
        defer { lock.unlock() }
        guard let start = timing?.responseStartDate, let end = timing?.responseEndDate else { return nil }
        return max(0, end.timeIntervalSince(start))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let wrongStatus = (downloadTask.response as? HTTPURLResponse).map { $0.statusCode != 206 } ?? false
        if wrongStatus || totalBytesWritten > limit || totalBytesExpectedToWrite > limit {
            lock.lock()
            invalid = true
            lock.unlock()
            downloadTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        lock.lock()
        timing = metrics.transactionMetrics.last
        lock.unlock()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
