import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class TransferMeter: RedirectPolicy, URLSessionDownloadDelegate, @unchecked Sendable {
    private let report: (OperationProgress) -> Void
    private let lock = NSLock()
    private weak var currentTask: URLSessionTask?
    private var paused = false
    private var reported = false
    private var last = ProcessInfo.processInfo.systemUptime
    private var bytes: Int64 = 0

    init(report: @escaping (OperationProgress) -> Void) { self.report = report }

    func pause() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !paused, let task = currentTask, task.state == .running else { return false }
        paused = true
        task.suspend()
        return true
    }

    func resume() {
        lock.lock()
        defer { lock.unlock() }
        guard paused else { return }
        paused = false
        last = ProcessInfo.processInfo.systemUptime
        currentTask?.resume()
    }

    private func sample(_ task: URLSessionTask, _ current: Int64, _ total: Int64) {
        lock.lock()
        currentTask = task
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - last
        guard !paused, !reported || (elapsed >= 0.75 && current > bytes) || (current == total && total > 0) else {
            lock.unlock()
            return
        }
        let progress = OperationProgress(completed: current, total: total, delta: current - bytes, seconds: elapsed)
        reported = true
        last = now
        bytes = current
        lock.unlock()
        report(progress)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        sample(task, totalBytesSent, totalBytesExpectedToSend)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        sample(downloadTask, totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
