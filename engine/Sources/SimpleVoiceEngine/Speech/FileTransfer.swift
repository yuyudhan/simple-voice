// FilePath: engine/Sources/SimpleVoiceEngine/Speech/FileTransfer.swift
// Fetches a model's files one at a time. What has arrived stays in `<file>.part`, so a lost
// connection, a cancelled download or a phone that stopped the app goes on from there.

import EngineCore
import Foundation

/// Aggregates bytes across all files of one download and forwards throttled progress.
final class ByteCounter: @unchecked Sendable {
    private let total: Int64
    private let progress: ProgressSink
    private let lock = NSLock()
    private var finished: Int64 = 0
    private var lastReport: ContinuousClock.Instant?

    init(total: Int64, progress: ProgressSink) {
        self.total = total
        self.progress = progress
    }

    func finishFile(_ size: Int64) {
        let done = lock.withLock {
            finished += size
            return finished
        }
        report(done, force: true)
    }

    func currentFile(written: Int64) {
        let done = lock.withLock { finished + written }
        report(done, force: false)
    }

    private func report(_ done: Int64, force: Bool) {
        let now = ContinuousClock.now
        let due = lock.withLock {
            if !force, let lastReport, now - lastReport < .milliseconds(100) {
                return false
            }
            lastReport = now
            return true
        }
        guard due else { return }
        let fraction = total > 0 ? Double(done) / Double(total) : 0
        let message = "Downloading \(Self.megabytes(done)) of \(Self.megabytes(total)) MB"
        let progress = self.progress
        Task { await progress.report(min(fraction, 0.999), message) }
    }

    private static func megabytes(_ bytes: Int64) -> Int64 {
        bytes / 1_000_000
    }
}

/// One file at a time over a delegate-based session, which hands bytes over as they arrive.
final class FileTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// The file being fetched. Only the session's serial delegate queue touches it once started.
    private final class Current {
        let part: URL
        let what: String
        let continuation: CheckedContinuation<Void, any Error>
        var written: Int64
        var output: FileHandle?
        var failure: (any Error)?

        init(part: URL, what: String, written: Int64, continuation: CheckedContinuation<Void, any Error>) {
            self.part = part
            self.what = what
            self.written = written
            self.continuation = continuation
        }
    }

    private let counter: ByteCounter
    private let lock = NSLock()
    private var current: Current?

    init(counter: ByteCounter) {
        self.counter = counter
    }

    /// Fetches `url`, `bytes` long, into `destination`, going on after what an earlier attempt left.
    /// `what` names the file in failure messages.
    func fetch(
        _ url: URL, to destination: URL, bytes: Int64, using session: URLSession, what: String
    ) async throws {
        let manager = FileManager.default
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let part = destination.appendingPathExtension("part")
        var start = (try? manager.attributesOfItem(atPath: part.path)[.size] as? NSNumber)?.int64Value ?? 0
        if start > bytes {
            try manager.removeItem(at: part)
            start = 0
        }
        if start < bytes || bytes == 0 {
            var request = URLRequest(url: url)
            // Sizes and offsets count the file's own bytes.
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            if start > 0 { request.setValue("bytes=\(start)-", forHTTPHeaderField: "Range") }
            try await run(session.dataTask(with: request), into: part, from: start, what: what)
        }
        if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
        try manager.moveItem(at: part, to: destination)
    }

    /// A cancelled request (`cancel`) stops the transfer.
    private func run(_ task: URLSessionDataTask, into part: URL, from start: Int64, what: String) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                lock.withLock {
                    current = Current(part: part, what: what, written: start, continuation: continuation)
                }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        guard let current = lock.withLock({ current }) else { return completionHandler(.cancel) }
        do {
            current.output = try Self.open(current, for: response)
            completionHandler(.allow)
        } catch {
            current.failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let current = lock.withLock({ current }), let output = current.output else { return }
        do {
            try output.write(contentsOf: data)
            current.written += Int64(data.count)
            counter.currentFile(written: current.written)
        } catch {
            current.failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let ended = lock.withLock {
            defer { current = nil }
            return current
        }
        guard let ended else { return }
        try? ended.output?.close()
        if let problem = ended.failure ?? error {
            ended.continuation.resume(throwing: problem)
        } else {
            ended.continuation.resume()
        }
    }

    /// The part file, positioned where the reply's bytes belong. A bot check or error page is
    /// refused here, so it is never saved in place of a model file.
    private static func open(_ current: Current, for response: URLResponse) throws -> FileHandle {
        guard let response = response as? HTTPURLResponse else {
            throw DownloadFailure("\(current.what) came back without an HTTP reply", isTransient: true)
        }
        let manager = FileManager.default
        if response.statusCode == 206, current.written > 0 {
            let range = response.value(forHTTPHeaderField: "Content-Range") ?? ""
            if range.hasPrefix("bytes \(current.written)-") {
                let output = try FileHandle(forWritingTo: current.part)
                try output.seekToEnd()
                return output
            }
        }
        if current.written > 0, [206, 416].contains(response.statusCode) {
            try manager.removeItem(at: current.part)
            throw DownloadFailure("\(current.what) could not be continued", isTransient: true)
        }
        if let failure = HubReply.failure(for: response, what: current.what) { throw failure }
        // A host without ranges sends the whole file again.
        current.written = 0
        try Data().write(to: current.part)
        return try FileHandle(forWritingTo: current.part)
    }
}
