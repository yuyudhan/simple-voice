// FilePath: engine/Tests/EngineCoreChecks/ModelFolderChecks.swift
// A downloaded model folder counts as complete only while it holds every entry the loader reads,
// so a pack installed before a model gained a part (Indic's DecoderKV) is downloaded again
// instead of failing to load.

import EngineCore
import Foundation

@MainActor func checkModelFolder() {
    let manager = FileManager.default
    let folder = manager.temporaryDirectory.appendingPathComponent("model-folder-\(UUID().uuidString)")
    defer { try? manager.removeItem(at: folder) }
    do {
        try manager.createDirectory(
            at: folder.appendingPathComponent("Encoder.mlmodelc"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent("vocab.json"))
    } catch {
        check(false, "the scratch model folder could not be written: \(error)")
        return
    }
    check(
        ModelFolder.missing(["Encoder.mlmodelc", "vocab.json"], in: folder).isEmpty,
        "files and compiled-model folders both count as present")
    check(
        ModelFolder.missing(["Encoder.mlmodelc", "DecoderKV.mlmodelc", "vocab.json"], in: folder)
            == ["DecoderKV.mlmodelc"],
        "an entry the folder lacks is reported")
    check(
        ModelFolder.missing(["vocab.json"], in: folder.appendingPathComponent("absent")) == ["vocab.json"],
        "a missing folder lacks every entry")
}
