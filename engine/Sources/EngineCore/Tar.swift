// FilePath: engine/Sources/EngineCore/Tar.swift
// Unpacks the plain tar archives models are published as. iOS has no `tar` to run, and reading the
// format here keeps one path for the Mac and the phone.

import Foundation

public enum Tar {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    private static let blockBytes = 512
    private static let copyBytes = 1 << 20

    private struct Entry {
        let path: String
        let size: Int
        let kind: UInt8
    }

    /// Writes the archive's files and folders below `directory` without their top-level folder.
    /// Entries that would leave `directory`, links and devices are refused.
    public static func extract(_ archive: URL, into directory: URL) throws {
        let name = archive.lastPathComponent
        guard let input = try? FileHandle(forReadingFrom: archive) else {
            throw Failure(description: "the tar \(name) cannot be read")
        }
        defer { try? input.close() }
        // The path a pax header gives the entry after it, when the plain field is too short.
        var longPath: String?
        while let entry = try entry(from: input, named: longPath, in: name) {
            longPath = nil
            switch entry.kind {
            case UInt8(ascii: "x"):
                longPath = paxPath(try read(entry.size, from: input, in: name))
                try skipPadding(after: entry.size, in: input)
            case UInt8(ascii: "g"):
                try skip(entry.size, in: input)
            case UInt8(ascii: "5"):
                guard let target = try target(of: entry.path, in: directory) else { continue }
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            case UInt8(ascii: "0"), 0:
                guard let target = try target(of: entry.path, in: directory) else {
                    try skip(entry.size, in: input)
                    continue
                }
                try copy(entry.size, from: input, to: target, in: name)
                try skipPadding(after: entry.size, in: input)
            default:
                throw Failure(description: "the tar \(name) holds \(entry.path), which is not a file or folder")
            }
        }
    }

    /// The next header, or nil at the end marker (a block of zeros).
    private static func entry(from input: FileHandle, named longPath: String?, in archive: String) throws -> Entry? {
        let header = [UInt8](try read(blockBytes, from: input, in: archive))
        if header.allSatisfy({ $0 == 0 }) { return nil }
        func text(_ range: Range<Int>) -> String {
            String(decoding: header[range].prefix { $0 != 0 }, as: UTF8.self)
        }
        let sum = header.enumerated().reduce(0) { $0 + ((148..<156).contains($1.offset) ? 32 : Int($1.element)) }
        guard octal(text(148..<156)) == sum, let size = octal(text(124..<136)) else {
            throw Failure(description: "the tar \(archive) is damaged")
        }
        let prefix = text(257..<262) == "ustar" ? text(345..<500) : ""
        let path = longPath ?? (prefix.isEmpty ? text(0..<100) : prefix + "/" + text(0..<100))
        return Entry(path: path, size: size, kind: header[156])
    }

    private static func octal(_ field: String) -> Int? {
        Int(field.trimmingCharacters(in: .whitespaces), radix: 8).flatMap { $0 >= 0 ? $0 : nil }
    }

    /// Where an entry lands, or nil for the top-level folder itself.
    private static func target(of path: String, in directory: URL) throws -> URL? {
        let parts = path.split(separator: "/").filter { $0 != "." }
        guard !path.hasPrefix("/"), !parts.contains("..") else {
            throw Failure(description: "the tar entry \(path) leaves the model folder")
        }
        guard parts.count > 1 else { return nil }
        return directory.appendingPathComponent(parts.dropFirst().joined(separator: "/"))
    }

    /// The `path` record of a pax header, whose records read `<length> <key>=<value>` and a newline.
    private static func paxPath(_ records: Data) -> String? {
        for record in records.split(separator: UInt8(ascii: "\n")) {
            let parts = String(decoding: record, as: UTF8.self).split(separator: " ", maxSplits: 1)
            if parts.count == 2, parts[1].hasPrefix("path=") { return String(parts[1].dropFirst(5)) }
        }
        return nil
    }

    private static func copy(_ size: Int, from input: FileHandle, to target: URL, in archive: String) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: target)
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        var left = size
        while left > 0 {
            // Each read is an autoreleased buffer; a phone must not keep them all until the end.
            try autoreleasepool {
                let bytes = try read(min(left, copyBytes), from: input, in: archive)
                try output.write(contentsOf: bytes)
                left -= bytes.count
            }
        }
    }

    private static func read(_ count: Int, from input: FileHandle, in archive: String) throws -> Data {
        guard count > 0 else { return Data() }
        guard let data = try input.read(upToCount: count), data.count == count else {
            throw Failure(description: "the tar \(archive) ends too early")
        }
        return data
    }

    private static func skipPadding(after size: Int, in input: FileHandle) throws {
        let padding = (blockBytes - size % blockBytes) % blockBytes
        if padding > 0 { try input.seek(toOffset: try input.offset() + UInt64(padding)) }
    }

    private static func skip(_ size: Int, in input: FileHandle) throws {
        try input.seek(toOffset: try input.offset() + UInt64(size))
        try skipPadding(after: size, in: input)
    }
}
