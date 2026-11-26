// FilePath: engine/Sources/EngineCore/ModelFolder.swift
// What a downloaded model folder lacks. A folder is complete only while it holds every entry its
// loader reads, so a pack installed before the model gained a part is downloaded again.

import Foundation

public enum ModelFolder {
    /// The `entries` (files or folders, relative to `directory`) that are not there, in order.
    public static func missing(_ entries: [String], in directory: URL) -> [String] {
        let manager = FileManager.default
        return entries.filter { !manager.fileExists(atPath: directory.appendingPathComponent($0).path) }
    }
}
