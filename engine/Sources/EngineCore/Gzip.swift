// FilePath: engine/Sources/EngineCore/Gzip.swift
// Unpacks a gzip file held in memory. Foundation inflates raw DEFLATE only, so the ten-byte
// header, the stored file name and the eight-byte trailer around it are read here.

import Foundation

public enum Gzip {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    private static let headerBytes = 10
    private static let trailerBytes = 8
    /// The only header flag supported: a zero-terminated file name follows the header.
    private static let nameFlag: UInt8 = 8

    /// The unpacked bytes of a gzip file, with or without a stored file name. The stored CRC-32 is
    /// not compared: callers check the whole file's SHA-256 first.
    public static func unpack(_ file: Data) throws -> Data {
        let bytes = [UInt8](file.prefix(headerBytes))
        guard file.count > headerBytes + trailerBytes, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else {
            throw Failure(description: "not a gzip file")
        }
        var deflated = file.dropFirst(headerBytes).dropLast(trailerBytes)
        switch bytes[3] {
        case 0:
            break
        case nameFlag:
            deflated = deflated.drop { $0 != 0 }.dropFirst()
        default:
            throw Failure(description: "gzip header flags \(bytes[3]) are not supported")
        }
        let unpacked: Data
        do {
            unpacked = try (Data(deflated) as NSData).decompressed(using: .zlib) as Data
        } catch {
            throw Failure(description: "damaged gzip data")
        }
        // The last four bytes are the unpacked size, little-endian.
        let expected = file.suffix(4).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard UInt32(truncatingIfNeeded: unpacked.count) == expected else {
            throw Failure(description: "damaged gzip data: \(unpacked.count) bytes, expected \(expected)")
        }
        return unpacked
    }
}
