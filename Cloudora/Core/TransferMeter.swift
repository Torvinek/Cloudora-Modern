import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class TransferMeter: RedirectPolicy, URLSessionDownloadDelegate, @unchecked Sendable {
    private let report: (Double, Double?) -> Void
    private var last = ProcessInfo.processInfo.systemUptime
    private var bytes: Int64 = 0

    init(report: @escaping (Double, Double?) -> Void) { self.report = report }

    private func sample(_ current: Int64, _ total: Int64) {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - last
        guard elapsed >= 0.75, current > bytes else { return }
        let rate = Double(current - bytes) / elapsed
        report(rate, total > 0 ? max(0, Double(total - current) / rate) : nil)
        last = now
        bytes = current
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        sample(totalBytesSent, totalBytesExpectedToSend)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        sample(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
