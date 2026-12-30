// FilePath: engine/Tests/EngineCoreChecks/TinyAsrChecks.swift
// TinyASR hears one language per recording and only those of its packs: the languages offered to
// detection, the refusal of any other, and the gzip files the packs are published as.

import EngineCore
import Foundation

@MainActor func checkTinyAsr() {
    checkLanguages()
    checkGzip()
    checkSpeechGaps()
    let word = TinyAsrPack.Word(text: "kal", start: 0.75, end: 1)
    check(
        word.earlier(by: 0.5) == TinyAsrPack.Word(text: "kal", start: 0.25, end: 0.5)
            && word.earlier(by: 0.9).start == 0,
        "word times are the recording's, without the silence put before it")
    check(
        TinyAsrPack.context(from: ["Ajjwar", "Kubernetes"]) == "Ajjwar. Kubernetes.",
        "names are separate sentences, so two of them never form one")
    check(
        Set(TinyAsrPack.all.map(\.file) + [TinyAsrPack.speechDetector, TinyAsrPack.languageDetector])
            == Set(TinyAsrPack.checksums.keys),
        "every file the engine loads is downloaded and has a checksum")
}

@MainActor private func checkLanguages() {
    do {
        let chosen = try TinyAsrPack.candidates(pinned: nil, allowed: ["hi", "de", "en"])
        check(chosen == ["hi", "en"], "only the languages a pack hears are candidates: \(chosen)")
        let pinned = try TinyAsrPack.candidates(pinned: "hi", allowed: ["en"])
        check(pinned == ["hi"], "a pinned language wins over the allowed ones")
        let all = try TinyAsrPack.candidates(pinned: nil, allowed: [])
        check(all.count == 7, "with nothing asked for, every language is a candidate: \(all)")
    } catch {
        check(false, "supported languages were refused: \(error)")
    }
    do {
        _ = try TinyAsrPack.candidates(pinned: nil, allowed: ["de", "ja"])
        check(false, "languages without a pack must be refused")
    } catch {
        check("\(error)".contains("German, Japanese"), "the refusal names the languages: \(error)")
        check("\(error)".contains("Hindi"), "the refusal names what TinyASR knows: \(error)")
    }
    check(TinyAsrPack.hearing("ur") == TinyAsrPack.hearing("hi"), "Hindi and Urdu share a pack")
    check(TinyAsrPack.hearing("de") == nil, "German has no pack")
}

@MainActor private func checkGzip() {
    // printf 'TinyASR TinyASR TinyASR' > text; gzip -n text, and gzip text, which stores the name.
    guard
        let packed = Data(base64Encoded: "H4sIAAAAAAAAAwvJzKt0DA5SCEGlAaaxYFYXAAAA"),
        let named = Data(base64Encoded: "H4sICG56NGsAA3RleHQAC8nMq3QMDlIIQaUBprFgVhcAAAA=")
    else { return check(false, "the gzip fixtures are base64") }
    for file in [packed, named] {
        do {
            let text = try String(decoding: Gzip.unpack(file), as: UTF8.self)
            check(text == "TinyASR TinyASR TinyASR", "gzip round trip: \(text)")
        } catch {
            check(false, "a valid gzip file was refused: \(error)")
        }
    }
    var wrongSize = packed
    wrongSize[wrongSize.count - 4] ^= 0xff
    for (what, data) in [("truncated", packed.dropLast(12)), ("wrong size", wrongSize), ("text", Data("abc".utf8))] {
        do {
            _ = try Gzip.unpack(Data(data))
            check(false, "a damaged gzip file (\(what)) must be refused")
        } catch {
            check("\(error)".contains("gzip"), "the refusal says what is wrong: \(error)")
        }
    }
}
