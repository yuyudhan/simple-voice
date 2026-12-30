// FilePath: engine/Sources/SimpleVoiceEngine/Speech/ModelStore.swift
// Local model files on disk: status, downloads (Hugging Face files or one pinned archive) and
// deletion.
//
// Layout: `<models-dir>/<model-id>/` holds exactly the files the loader needs plus a completion
// marker. Downloads land in `<model-id>.partial/` and are renamed into place only once every file
// is present, so a crash or a lost connection never leaves a directory that looks ready.

import EngineCore
import Foundation

actor ModelStore {
    private static let markerName = ".simple-voice-complete"

    let root: URL
    private var downloads: [ModelID: Task<Void, any Error>] = [:]

    init(root: URL) {
        self.root = root
    }

    /// The first system whose Core ML runs Fluid Speech Pico's pieces and the Indic model's int4
    /// weights and states.
    #if os(iOS)
        static let statefulSystem = "iOS 18"
    #else
        static let statefulSystem = "macOS 15"
    #endif

    /// Why this system cannot run the model, or nil when it can.
    static func unsupported(_ id: ModelID) -> String? {
        if #available(macOS 15, iOS 18, *) { return nil }
        switch id {
        case .fluidSpeechPico: return "Fluid Speech Pico requires \(statefulSystem) or later"
        case .indicHinglish: return "Indic (Hinglish) requires \(statefulSystem) or later"
        default: return nil
        }
    }

    nonisolated func directory(for id: ModelID) -> URL {
        root.appendingPathComponent(id.rawValue, isDirectory: true)
    }

    nonisolated func status(of model: HubModel) -> ModelStatusResult {
        if let reason = Self.unsupported(model.id) { return .unsupported(reason) }
        var result: ModelStatusResult
        if let size = completedSize(of: model) {
            result = .ready(sizeBytes: size)
        } else {
            result = .notDownloaded()
            result.sizeBytes = model.catalog.downloadBytes
        }
        result.license = model.catalog.license
        result.source = model.catalog.source
        result.revision = model.catalog.revision
        return result
    }

    /// The model directory, or an error telling the user to download the model first.
    nonisolated func readyDirectory(for model: HubModel) throws -> URL {
        guard completedSize(of: model) != nil else {
            throw EngineError("\(model.id.rawValue) is not downloaded; download it in Settings")
        }
        return directory(for: model.id)
    }

    /// Downloads the model unless it is already complete. A second request for a model that is
    /// already downloading waits for the first one instead of starting another transfer.
    func download(_ model: HubModel, progress: ProgressSink) async throws {
        if completedSize(of: model) != nil { return }
        if let running = downloads[model.id] {
            try await running.value
            return
        }
        let destination = directory(for: model.id)
        let partial = root.appendingPathComponent(model.id.rawValue + ".partial", isDirectory: true)
        let task = Task {
            if let archive = model.archive {
                try await ArchiveDownload(
                    model: model, archive: archive, destination: destination, partial: partial, progress: progress
                ).run()
            } else {
                try await HubDownload(model: model, destination: destination, partial: partial, progress: progress)
                    .run()
            }
        }
        downloads[model.id] = task
        do {
            // Cancelling the request that started the transfer stops it.
            try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            downloads[model.id] = nil
        } catch {
            downloads[model.id] = nil
            if Task.isCancelled || error is CancellationError || error is EngineError {
                throw error
            }
            throw EngineError("Downloading \(model.id.rawValue) failed: \(describe(error))")
        }
    }

    func delete(_ model: HubModel) throws {
        let manager = FileManager.default
        let targets = [
            directory(for: model.id),
            root.appendingPathComponent(model.id.rawValue + ".partial", isDirectory: true),
        ]
        for target in targets where manager.fileExists(atPath: target.path) {
            try manager.removeItem(at: target)
        }
    }

    /// The completed size, or nil when the folder has no completion marker or lacks a file the
    /// loader reads (a pack from before the model gained a part), so it is downloaded again.
    private nonisolated func completedSize(of model: HubModel) -> Int64? {
        let folder = directory(for: model.id)
        let marker = folder.appendingPathComponent(Self.markerName)
        guard let text = try? String(contentsOf: marker, encoding: .utf8) else { return nil }
        let entries = model.archive?.entries ?? model.sources.flatMap(\.entries)
        guard ModelFolder.missing(entries, in: folder).isEmpty else { return nil }
        return Int64(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Marks `partial` complete and moves it into place, replacing any older copy.
    fileprivate static func install(_ partial: URL, at destination: URL, totalBytes: Int64) throws {
        let marker = partial.appendingPathComponent(markerName)
        try String(totalBytes).write(to: marker, atomically: true, encoding: .utf8)
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) {
            try manager.removeItem(at: destination)
        }
        try manager.moveItem(at: partial, to: destination)
    }
}

// MARK: - Hugging Face transfer

private struct PlannedFile {
    let repo: String
    let revision: String
    let remotePath: String
    let localPath: String
    let size: Int64
    /// The digest the catalog pins, else the one the repository lists for a large file.
    let sha256: String?
}

private struct HubDownload {
    let model: HubModel
    let destination: URL
    let partial: URL
    let progress: ProgressSink

    func run() async throws {
        let files = try await plan()
        let total = files.reduce(Int64(0)) { $0 + $1.size }
        let manager = FileManager.default
        try manager.createDirectory(at: partial, withIntermediateDirectories: true)

        let counter = ByteCounter(total: total, progress: progress)
        let transfer = FileTransfer(counter: counter)
        let session = URLSession(configuration: .default, delegate: transfer, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        for file in files {
            let target = partial.appendingPathComponent(file.localPath)
            // Files left complete by an interrupted attempt are kept, so a retry resumes.
            if let attributes = try? manager.attributesOfItem(atPath: target.path),
                (attributes[.size] as? NSNumber)?.int64Value == file.size,
                (try? verifyDigest(of: target, file: file)) != nil
            {
                counter.finishFile(file.size)
                continue
            }
            try Task.checkCancellation()
            let url = try resolveURL(repo: file.repo, revision: file.revision, path: file.remotePath)
            let what = "\(file.remotePath) of \(file.repo)"
            try await RetryPolicy().run {
                try await transfer.fetch(url, to: target, bytes: file.size, using: session, what: what)
                try HubReply.verifySize(of: target, bytes: file.size, what: what)
            }
            do {
                try verifyDigest(of: target, file: file)
            } catch {
                // A corrupt or changed file is never kept for a retry.
                try? manager.removeItem(at: target)
                throw EngineError("\(what) is not the published file: \(error)")
            }
            counter.finishFile(file.size)
        }

        await progress.report(1, "Finishing", force: true)
        try ModelStore.install(partial, at: destination, totalBytes: total)
        Log.info("downloaded \(model.id.rawValue) (\(total) bytes)")
    }

    private func verifyDigest(of target: URL, file: PlannedFile) throws {
        guard let sha256 = file.sha256 else { return }
        try ModelArchive.verify(target, sha256: sha256)
    }

    /// Lists every source and keeps only the files the loader reads.
    private func plan() async throws -> [PlannedFile] {
        var files: [PlannedFile] = []
        for source in model.sources {
            files += try await plan(source)
        }
        return files
    }

    private func plan(_ source: HubSource) async throws -> [PlannedFile] {
        let entries = try await HubListing.entries(
            from: try listingURL(source), repo: source.repo, policy: RetryPolicy(),
            fetch: { url in try await URLSession.shared.data(from: url) })

        let files = entries.compactMap { entry -> PlannedFile? in
            guard entry.type == "file", let local = source.localPath(forRepoPath: entry.path) else { return nil }
            return PlannedFile(
                repo: source.repo, revision: source.revision, remotePath: entry.path, localPath: local,
                size: entry.byteCount, sha256: source.sha256[local] ?? entry.lfs?.oid)
        }
        for required in source.entries {
            let present = files.contains { $0.localPath == required || $0.localPath.hasPrefix(required + "/") }
            if !present {
                throw EngineError("\(source.repo) no longer contains \(required); update Simple Voice")
            }
        }
        return files
    }

    private func listingURL(_ source: HubSource) throws -> URL {
        let folder = source.subdirectory.isEmpty ? "" : "/" + source.subdirectory
        let text = "https://huggingface.co/api/models/\(source.repo)/tree/\(source.revision)\(folder)?recursive=true"
        guard let url = URL(string: text) else { throw EngineError("invalid listing URL \(text)") }
        return url
    }

    private func resolveURL(repo: String, revision: String, path: String) throws -> URL {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        let text = "https://huggingface.co/\(repo)/resolve/\(revision)/\(encoded)"
        guard let url = URL(string: text) else { throw EngineError("invalid download URL \(text)") }
        return url
    }
}

// MARK: - Archive transfer

/// One pinned tar from the publisher's host. The tar is kept inside the partial directory until
/// it is unpacked, so an interrupted download keeps it for the retry and deleting the model
/// removes it.
private struct ArchiveDownload {
    let model: HubModel
    let archive: ArchiveSource
    let destination: URL
    let partial: URL
    let progress: ProgressSink

    func run() async throws {
        guard let url = URL(string: archive.url) else { throw EngineError("invalid download URL \(archive.url)") }
        let manager = FileManager.default
        try manager.createDirectory(at: partial, withIntermediateDirectories: true)
        let tar = partial.appendingPathComponent(".download.tar")
        let counter = ByteCounter(total: archive.bytes, progress: progress)
        let kept = (try? manager.attributesOfItem(atPath: tar.path))?[.size] as? NSNumber
        if kept?.int64Value != archive.bytes {
            try Task.checkCancellation()
            let transfer = FileTransfer(counter: counter)
            let session = URLSession(configuration: .default, delegate: transfer, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            let what = "the \(model.id.rawValue) archive"
            try await RetryPolicy().run {
                try await transfer.fetch(url, to: tar, bytes: archive.bytes, using: session, what: what)
                try HubReply.verifySize(of: tar, bytes: archive.bytes, what: what)
            }
        }
        counter.finishFile(archive.bytes)

        await progress.report(1, "Unpacking", force: true)
        do {
            try ModelArchive.verify(tar, sha256: archive.sha256)
        } catch {
            // A corrupt or changed archive is never kept for a retry.
            try? manager.removeItem(at: tar)
            throw EngineError("\(model.id.rawValue) download is not the published file: \(error)")
        }
        try Tar.extract(tar, into: partial)
        try manager.removeItem(at: tar)
        for entry in archive.entries where !manager.fileExists(atPath: partial.appendingPathComponent(entry).path) {
            throw EngineError("\(archive.url) no longer contains \(entry); update Simple Voice")
        }
        try ModelStore.install(partial, at: destination, totalBytes: archive.bytes)
        Log.info("downloaded \(model.id.rawValue) (\(archive.bytes) bytes)")
    }
}
