// FilePath: engine/Sources/EngineCore/ModelArchive.swift
// Models published as one tar rather than a Hugging Face folder (Fluid Speech Pico). The catalog
// pins the archive's SHA-256, so the helper only unpacks bytes that are exactly what it lists.

import CryptoKit
import Foundation

public enum ModelArchive {
    /// Bytes hashed per read, so a large archive never sits in memory whole.
    public static let readChunkBytes = 4 << 20

    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    /// Lowercase hex SHA-256 of the file's bytes.
    public static func sha256Hex(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        // Each read is an autoreleased buffer; a phone must not keep them all until the end.
        while try autoreleasepool(invoking: {
            guard let chunk = try handle.read(upToCount: readChunkBytes), !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Throws unless the file's SHA-256 is `sha256` (hex, either case).
    public static func verify(_ file: URL, sha256: String) throws {
        let actual = try sha256Hex(of: file)
        guard actual == sha256.lowercased() else {
            throw Failure(
                description: "\(file.lastPathComponent) has SHA-256 \(actual), expected \(sha256.lowercased())")
        }
    }
}
