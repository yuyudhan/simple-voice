// FilePath: engine/Sources/SimpleVoiceEngine/Speech/ModelCatalog.swift
// What each downloadable model is made of and where it comes from: the Hugging Face files the
// loader needs, or the pinned archive a publisher hosts itself, plus the licence, provenance,
// pinned revision and size shown before download.

import EngineCore
import Foundation

/// The files of one Hugging Face repository folder that a local model needs.
struct HubSource: Sendable {
    let repo: String
    /// Repository folder holding the variant (empty for the repository root).
    let subdirectory: String
    /// Files or `.mlmodelc` directories, relative to `subdirectory`.
    let entries: [String]
    /// Commit the files are listed and fetched from, so a download is exactly what the catalog
    /// describes and was tested against, never whatever a branch has moved to since.
    let revision: String
    /// Lowercase hex SHA-256 by path inside the model directory, checked after each transfer.
    var sha256: [String: String] = [:]

    /// Maps a repository path to its path inside the model directory, or nil when not needed.
    func localPath(forRepoPath repoPath: String) -> String? {
        let prefix = subdirectory.isEmpty ? "" : subdirectory + "/"
        guard repoPath.hasPrefix(prefix) else { return nil }
        let relative = String(repoPath.dropFirst(prefix.count))
        let wanted = entries.contains { relative == $0 || relative.hasPrefix($0 + "/") }
        return wanted ? relative : nil
    }
}

/// A model its publisher ships as one tar on its own host, pinned by SHA-256. Its entries share
/// one top-level folder, which is dropped on unpacking.
struct ArchiveSource: Sendable {
    let url: String
    let sha256: String
    let bytes: Int64
    /// Files or `.mlmodelc` directories the loader needs, checked after unpacking.
    let entries: [String]
}

/// Everything one local model needs, possibly gathered from several repositories. Every source
/// lands at the top of the same model directory, so their local paths must not overlap.
struct HubModel: Sendable {
    let id: ModelID
    let sources: [HubSource]
    /// What the user is told before downloading: licence and origin, plus the pinned revision and
    /// exact size where the catalog fixes them.
    let catalog: ModelCatalog
    /// Set instead of `sources` for a model shipped as one archive.
    var archive: ArchiveSource? = nil

    static let qwenFile = "Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
    static let madladFile = "madlad400-3b-mt-q4_k_m.gguf"
    private static let diarizerEntries = [
        "Segmentation.mlmodelc", "FBank.mlmodelc", "Embedding.mlmodelc", "PldaRho.mlmodelc", "plda-parameters.json",
    ]

    static func forModel(_ id: ModelID) -> HubModel? {
        switch id {
        case .parakeetTdtV3:
            HubModel(
                id: id,
                sources: [
                    HubSource(
                        repo: "FluidInference/parakeet-tdt-0.6b-v3-coreml",
                        subdirectory: "",
                        entries: [
                            "Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc",
                            "JointDecisionv3.mlmodelc", "parakeet_vocab.json",
                        ],
                        revision: "7dd20fe6b1797d35f5e3307e8b1732d9a178edfe"
                    )
                ],
                catalog: ModelCatalog(
                    license: "CC-BY-4.0",
                    source: "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml "
                        + "(Core ML conversion of https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3)",
                    revision: "7dd20fe6b1797d35f5e3307e8b1732d9a178edfe",
                    downloadBytes: 483_105_645
                ))
        case .parakeetTdtV2:
            HubModel(
                id: id,
                sources: [
                    HubSource(
                        repo: "FluidInference/parakeet-tdt-0.6b-v2-coreml",
                        subdirectory: "",
                        entries: [
                            "Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc",
                            "JointDecision.mlmodelc", "parakeet_vocab.json",
                        ],
                        revision: "ee09c569f73759e6d44c9bd16766f477b2b36d39"
                    )
                ],
                catalog: ModelCatalog(
                    license: "CC-BY-4.0",
                    source: "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml "
                        + "(Core ML conversion of https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2)",
                    revision: "ee09c569f73759e6d44c9bd16766f477b2b36d39",
                    downloadBytes: 464_413_247
                ))
        case .parakeetFlash:
            // The 1280 ms variant: the helper transcribes whole recordings, where the largest
            // chunk gives the best accuracy and throughput.
            HubModel(
                id: id,
                sources: [
                    HubSource(
                        repo: "FluidInference/parakeet-realtime-eou-120m-coreml",
                        subdirectory: "1280ms",
                        entries: [
                            "streaming_encoder.mlmodelc", "decoder.mlmodelc", "joint_decision.mlmodelc", "vocab.json",
                        ],
                        revision: "40a23f4c0b333aa17ad8c0f2ea47ec2347f2f355"
                    )
                ],
                catalog: ModelCatalog(
                    license: "NVIDIA Open Model License "
                        + "(https://www.nvidia.com/en-us/agreements/enterprise-software/nvidia-open-model-license/)",
                    source: "https://huggingface.co/FluidInference/parakeet-realtime-eou-120m-coreml "
                        + "(Core ML conversion of https://huggingface.co/nvidia/parakeet_realtime_eou_120m-v1)",
                    revision: "40a23f4c0b333aa17ad8c0f2ea47ec2347f2f355",
                    downloadBytes: 224_525_706
                ))
        case .whisperLargeV3Turbo:
            HubModel(
                id: id,
                sources: [
                    HubSource(
                        repo: "argmaxinc/whisperkit-coreml",
                        subdirectory: "openai_whisper-large-v3-v20240930_turbo",
                        entries: [
                            "AudioEncoder.mlmodelc", "MelSpectrogram.mlmodelc", "TextDecoder.mlmodelc",
                            "TextDecoderContextPrefill.mlmodelc", "config.json", "generation_config.json",
                        ],
                        revision: "0f63a7800b00dd0226abd051b906c246e1907482"
                    ),
                    whisperTokenizer,
                ],
                catalog: ModelCatalog(
                    license: "MIT (Core ML conversion); tokenizer Apache-2.0",
                    source: "https://huggingface.co/argmaxinc/whisperkit-coreml "
                        + "(openai_whisper-large-v3-v20240930_turbo); tokenizer https://huggingface.co/openai/whisper-large-v3",
                    revision: "0f63a7800b00dd0226abd051b906c246e1907482",
                    downloadBytes: 1_641_227_906
                ))
        case .whisperHinglish:
            HubModel(
                id: id,
                sources: [
                    HubSource(
                        repo: "vbhar/whisperkit-hindi2hinglish-prime-coreml",
                        subdirectory: "Oriserve_Whisper-Hindi2Hinglish-Prime_fp16",
                        entries: [
                            "AudioEncoder.mlmodelc", "MelSpectrogram.mlmodelc", "TextDecoder.mlmodelc",
                            "config.json", "generation_config.json",
                        ],
                        revision: "ecc2db74281f13b024e4f7fe76baae0d7d25bd1c"
                    ),
                    whisperTokenizer,
                ],
                catalog: ModelCatalog(
                    license: "Apache-2.0",
                    source: "https://huggingface.co/vbhar/whisperkit-hindi2hinglish-prime-coreml "
                        + "(Core ML conversion of https://huggingface.co/Oriserve/Whisper-Hindi2Hinglish-Prime); "
                        + "tokenizer https://huggingface.co/openai/whisper-large-v3",
                    revision: "ecc2db74281f13b024e4f7fe76baae0d7d25bd1c",
                    downloadBytes: 3_101_031_104
                ))
        case .qwen3Instruct:
            HubModel(
                id: id,
                sources: [
                    HubSource(
                        repo: "unsloth/Qwen3-4B-Instruct-2507-GGUF",
                        subdirectory: "",
                        entries: [qwenFile],
                        revision: "a06e946bb6b655725eafa393f4a9745d460374c9"
                    )
                ],
                catalog: ModelCatalog(
                    license: "Apache-2.0",
                    source: "https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF "
                        + "(Q4_K_M quantization of https://huggingface.co/Qwen/Qwen3-4B-Instruct-2507)",
                    revision: "a06e946bb6b655725eafa393f4a9745d460374c9",
                    downloadBytes: 2_497_281_120
                ))
        case .speakerDiarization:
            HubModel(
                id: id,
                sources: [
                    HubSource(
                        repo: "FluidInference/speaker-diarization-coreml",
                        subdirectory: "",
                        entries: diarizerEntries,
                        revision: "7eab74f3463c736418d0eb10296261ae581146c9"
                    )
                ],
                catalog: ModelCatalog(
                    license: "CC-BY-4.0 (pyannote speaker-diarization-community-1, WeSpeaker, "
                        + "BUT Speech@FIT PLDA; Core ML conversion by Fluid Inference)",
                    source: "https://huggingface.co/FluidInference/speaker-diarization-coreml",
                    revision: "7eab74f3463c736418d0eb10296261ae581146c9",
                    downloadBytes: 21_599_417
                ))
        case .madlad:
            // GGUF-my-repo (llama.cpp convert_hf_to_gguf + Q4_K_M) conversion of Google's
            // checkpoint; a second repository holds a byte-identical file.
            HubModel(
                id: id,
                sources: [
                    HubSource(
                        repo: "mtsdurica/madlad400-3b-mt-Q4_K_M-GGUF",
                        subdirectory: "",
                        entries: [madladFile],
                        revision: "7f55e827c4c2fd1fdc52893879e18966d2867dba"
                    )
                ],
                catalog: ModelCatalog(
                    license: "Apache-2.0",
                    source: "https://huggingface.co/mtsdurica/madlad400-3b-mt-Q4_K_M-GGUF "
                        + "(Q4_K_M quantization of https://huggingface.co/google/madlad400-3b-mt)",
                    revision: "7f55e827c4c2fd1fdc52893879e18966d2867dba",
                    downloadBytes: 1_858_124_864
                ))
        case .parakeetVocabulary:
            HubModel(
                id: id,
                sources: [
                    HubSource(
                        repo: "FluidInference/parakeet-ctc-110m-coreml",
                        subdirectory: "",
                        entries: VocabularyBooster.requiredEntries,
                        revision: "accdafd8cf8a2ff1cabe3c11e54416b405d409aa"
                    )
                ],
                catalog: ModelCatalog(
                    license: "CC-BY-4.0",
                    source: "https://huggingface.co/FluidInference/parakeet-ctc-110m-coreml "
                        + "(Core ML conversion of https://huggingface.co/nvidia/parakeet-tdt_ctc-110m)",
                    revision: "accdafd8cf8a2ff1cabe3c11e54416b405d409aa",
                    downloadBytes: 102_802_455
                ))
        case .fluidSpeechPico:
            FluidSpeechPack.forModel(id).map { pack in
                HubModel(
                    id: id,
                    sources: [],
                    catalog: ModelCatalog(
                        license: "CC-BY-4.0 (credit: Fluid Speech Pico by FluidVoice, built on NVIDIA Parakeet TDT "
                            + "0.6B v3 and Moondream Parakeet Ultra)",
                        source: pack.archive.url
                            + " (FluidVoice, https://fluidvoice.com; compressed from https://huggingface.co/nvidia/"
                            + "parakeet-tdt-0.6b-v3 by distillation from Moondream Parakeet Ultra)",
                        revision: "1.1.1",
                        downloadBytes: pack.archive.bytes
                    ),
                    archive: pack.archive
                )
            }
        case .indicHinglish:
            // Converted and published by scripts/models/indic-flex/publish.sh; a new upstream
            // version is a new tagged revision of this repository, pinned here.
            HubModel(
                id: id,
                sources: [
                    HubSource(
                        repo: "simple-voice/indic-transcribe-flex-coreml",
                        subdirectory: "",
                        entries: IndicEngine.requiredEntries,
                        revision: Self.indicRevision
                    )
                ],
                catalog: ModelCatalog(
                    license: "Indic Open Model License v1.0 (Built with Indic-Transcribe-Flex from Bodhan AI / "
                        + "AI4Bharat; on NVIDIA Canary-1B-v2, CC-BY-4.0)",
                    source: "https://huggingface.co/simple-voice/indic-transcribe-flex-coreml (Core ML int4 "
                        + "conversion of https://huggingface.co/bodhan-ai/indic-transcribe-flex at "
                        + "ecba9bac9013c0340fe814b336897ee51ed80be9)",
                    revision: Self.indicRevision,
                    downloadBytes: 674_849_088
                ))
        case .tinyAsr:
            HubModel(
                id: id,
                sources: [
                    HubSource(
                        repo: "TelegramMessenger/TinyASR",
                        subdirectory: "models",
                        entries: TinyAsrPack.checksums.keys.sorted(),
                        revision: "0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239",
                        sha256: TinyAsrPack.checksums
                    )
                ],
                catalog: ModelCatalog(
                    license: "Apache-2.0 (Silero VAD part: MIT)",
                    source: "https://huggingface.co/TelegramMessenger/TinyASR",
                    revision: "0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239",
                    downloadBytes: TinyAsrPack.downloadBytes
                ))
        case .appleSpeech, .appleIntelligence:
            nil
        }
    }

    /// WhisperKit looks for `tokenizer.json` at the top of the model folder before it would
    /// fetch one, so bundling the large-v3 tokenizer keeps loading offline.
    private static let whisperTokenizer = HubSource(
        repo: "openai/whisper-large-v3",
        subdirectory: "",
        entries: ["tokenizer.json", "tokenizer_config.json"],
        revision: "06f233fe06e710322aca913c1bc4249a0d71fce1"
    )

    /// `flex-ecba9bac9013` of simple-voice/indic-transcribe-flex-coreml plus DecoderKV (T922).
    private static let indicRevision = "9fd3d003b999fad572aeb1d54c5f954118d9c63d"
}

/// The download facts of a catalog model, reported by `model_status` so the user sees licence,
/// origin, pinned revision and exact size before choosing to download.
struct ModelCatalog: Sendable {
    let license: String
    let source: String
    let revision: String
    let downloadBytes: Int64
}
