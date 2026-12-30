<!-- FilePath: docs/internal/engine.md -->

# simple-voice-engine

The Swift helper that Simple Voice runs as a Tauri sidecar. Everything that needs Apple frameworks
or Objective-C / C APIs lives here, so the Rust crates can forbid `unsafe`: Parakeet transcription
(FluidAudio on Core ML), Whisper transcription (WhisperKit on Core ML), Apple Speech (`SpeechAnalyzer`), Apple Intelligence post-processing
(Foundation Models), model downloads, permission checks, the frontmost app, synthetic Cmd+V,
muting the output device, the floating overlay pill and launch at login (`SMAppService.mainApp`,
which resolves to the Simple Voice.app the helper sits in). On Linux the app runs a Rust helper
of the same name built from `engine-linux/` instead ([Linux](#linux)).

## Protocol

`simple-voice-engine --models-dir <path>` reads one JSON request per line on stdin and writes one
JSON object per line on stdout. The commands, parameters and results are specified in
[architecture.md § 6](architecture.md#6-engine-helper-protocol-engine). In short:

- request `{"id": 7, "cmd": "transcribe", "model": "parakeet-tdt-v3", "wavPath": "..."}`;
- result `{"id": 7, "ok": true, "result": {...}}` or `{"id": 7, "ok": false, "error": "..."}`;
- zero or more `{"id": 7, "event": "progress", "fraction": 0.4, "message": "..."}` before a
  result (downloads).
- notifications `{"cmd": "overlay_state", ...}` carry no `id` and get no reply; they drive the
  overlay pill and are applied on the main thread in the order they arrive.

Requests run concurrently, so a long transcription or download never delays `permissions` or
`paste`; responses can therefore arrive out of order and are matched by `id`. Each line is written
with a single write. Logs go to stderr only: at startup the helper points file descriptor 1 at
stderr and keeps the real stdout private, so output from any framework cannot corrupt the stream.
The helper exits when stdin closes.

## Overlay pill

`Overlay.swift` owns the pill window and `PillView.swift` draws it in SwiftUI. The helper runs as
an accessory application (`NSApplication` with `LSUIElement` in its Info.plist): no Dock icon, no
menu bar, never activated. The pill is a borderless, non-activating `NSPanel` at status-bar level
with `canJoinAllSpaces` and `fullScreenAuxiliary`, which is what lets it float over full-screen
apps; it ignores the mouse and can never become key. The app sends `overlay_state` (the
`DictationState`), `overlay_visible` and ~30 Hz `overlay_level`; the view animates the level bars
once per displayed frame, scaled to 60 Hz so ProMotion displays move them at the same speed.

Quick check from a shell:

```sh
printf '{"id":1,"cmd":"ping"}\n{"id":2,"cmd":"permissions"}\n' \
    | engine/.build/debug/simple-voice-engine --models-dir /tmp/sv-models
```

## Correction watch

`EditWatch.swift` implements `prepare_edit_watch` and `watch_edits` (the span arithmetic lives
in `FieldSpan.swift`), which follow a pasted dictation in its field so the app can learn from
the user's corrections (requirements LC-2 and LC-3). One watch runs at a time; a new
`watch_edits` or `prepare_edit_watch` ends the running one, which then answers with its latest
snapshot.

- **Accessibility tree.** Chromium only builds its tree for assistive clients. Once per
  process the helper sets `AXManualAccessibility` on the frontmost app (Electron's own switch,
  without side effects). When that is unsupported and the bundle contains a Chromium
  `* Helper (Renderer).app`, it sets `AXEnhancedUserInterface` instead, the screen-reader
  signal Chrome, Edge, Brave and Arc react to. That attribute can slow window animations and
  confuse window managers, so it is never set on other apps and only while learning is on.
- **Locating.** For up to 1.5 s the helper reads the focused element's `AXValue` and looks for
  the pasted text (surrounding whitespace trimmed), preferring the occurrence that ends at the
  caret. Secure text fields are never read. Offsets are UTF-16, as Accessibility reports them.
- **Following.** Every 150 ms it re-reads the value and moves the span by the region that
  changed since the last read (common prefix and suffix): edits before the span shift it, edits
  after it leave it, and edits that touch it, including typing right at either end, grow or
  shrink it.
- **Ending.** When the timeout passes, focus moves to another element, or the value or span
  becomes empty. An emptied field is a sent message, so the answer is the last snapshot before
  it cleared. Logs name the app and why the watch ended, never the text.

## Build

```sh
engine/build.sh            # debug
engine/build.sh release    # release
```

The script runs `swift build --arch arm64` and copies the product to
`src-tauri/binaries/simple-voice-engine-aarch64-apple-darwin`, the name Tauri's `externalBin`
expects. That directory is ignored by git.

Requirements: Xcode 26 (or its command line tools) with Swift 6, Apple Silicon. The binary's
deployment target is macOS 14. Apple Speech and Apple Intelligence need macOS 26 and are checked
at runtime; on older systems `model_status` reports `unsupported` with a reason. FoundationModels
is linked weakly so the helper still launches on macOS 14 and 15.

Dependencies: [FluidAudio](https://github.com/FluidInference/FluidAudio) pinned to `0.17.4` and
[WhisperKit](https://github.com/argmaxinc/WhisperKit) pinned to `1.1.0`.

`engine/Info.plist` is embedded into the executable's `__TEXT,__info_plist` section by
the linker. It carries the microphone and speech recognition usage descriptions, which the
permission prompts require even for a helper binary. Debug builds embed `engine/Info.dev.plist`
instead: the same strings under the name "Simple Voice Dev" and the identifier
`dev.yuyudhan.simplevoice.dev.engine`, so a development helper never shares an identity with the
installed app's `dev.yuyudhan.simplevoice.engine`. Release builds (`just build`) keep `Info.plist`.

## Models

Local models are stored under the `--models-dir` the app passes (by default
`~/.simplevoice/models/`):

| Model id                 | Source (Hugging Face)                                                                                                                                                                                                                                                             | Files kept                                                                                                                                                                               |
| ------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `parakeet-tdt-v3`        | `FluidInference/parakeet-tdt-0.6b-v3-coreml` at commit `7dd20fe6`                                                                                                                                                                                                                 | `Preprocessor`, `Encoder`, `Decoder`, `JointDecisionv3` (`.mlmodelc`), `parakeet_vocab.json` (483 MB)                                                                                    |
| `parakeet-tdt-v2`        | `FluidInference/parakeet-tdt-0.6b-v2-coreml` at commit `ee09c569`                                                                                                                                                                                                                 | `Preprocessor`, `Encoder`, `Decoder`, `JointDecision` (`.mlmodelc`), `parakeet_vocab.json` (464 MB)                                                                                      |
| `parakeet-flash`         | `FluidInference/parakeet-realtime-eou-120m-coreml` at commit `40a23f4c`, folder `1280ms/`                                                                                                                                                                                         | `streaming_encoder`, `decoder`, `joint_decision` (`.mlmodelc`), `vocab.json` (225 MB)                                                                                                    |
| `fluid-speech-pico`      | not Hugging Face: FluidVoice's tar `https://models.fluidvoice.app/parakeet/fluid-pico/1.1.1/fluid-parakeet-pico-coreml.tar` (161,208,320 B, SHA-256 `542f74f6…df21512` pinned; CC-BY-4.0, credit "Fluid Speech Pico by FluidVoice")                                               | `Preprocessor`, `Encoder-1`…`Encoder-4`, `Decoder`, `JointDecision` (`.mlmodelc`), `parakeet_vocab.json`, plus the pack's `config.json`/`manifest.json` (154 MB)                         |
| `whisper-large-v3-turbo` | `argmaxinc/whisperkit-coreml` at commit `0f63a780`, folder `openai_whisper-large-v3-v20240930_turbo/`; tokenizer from `openai/whisper-large-v3` at commit `06f233fe`                                                                                                              | `AudioEncoder`, `MelSpectrogram`, `TextDecoder`, `TextDecoderContextPrefill` (`.mlmodelc`), `config.json`, `generation_config.json`, `tokenizer.json`, `tokenizer_config.json` (1.64 GB) |
| `whisper-hinglish`       | `vbhar/whisperkit-hindi2hinglish-prime-coreml` at commit `ecc2db74` (Apache-2.0 Core ML conversion of `Oriserve/Whisper-Hindi2Hinglish-Prime`), folder `Oriserve_Whisper-Hindi2Hinglish-Prime_fp16/`; tokenizer from `openai/whisper-large-v3` at commit `06f233fe`               | `AudioEncoder`, `MelSpectrogram`, `TextDecoder` (`.mlmodelc`), `config.json`, `generation_config.json`, `tokenizer.json`, `tokenizer_config.json` (3.1 GB)                               |
| `indic-hinglish`         | `simple-voice/indic-transcribe-flex-coreml` at revision `9fd3d003` (`flex-ecba9bac9013` plus `DecoderKV`; Indic Open Model License v1.0 Core ML conversion of `bodhan-ai/indic-transcribe-flex` at `ecba9bac`, built by `scripts/models/indic-flex/publish.sh` and `indic_kv.py`) | `Preprocessor`, `EncoderInt4`, `DecoderKV` (`.mlmodelc`), `vocab.json`, `Indic_Open_Model_License.md`, `NOTICE.md` (675 MB)                                                              |
| `tinyasr`                | `TelegramMessenger/TinyASR` at commit `0b8ad96c`, folder `models/` (Apache-2.0; Silero VAD MIT)                                                                                                                                                                                   | `en-es-it-pt.tzf.gz`, `hi-mr-ur.tzf.gz`, `silero_vad.onnx.gz`, `tinylid.bin.gz`, each checked against its SHA-256 (70 MB)                                                                |
| `parakeet-vocabulary`    | `FluidInference/parakeet-ctc-110m-coreml` at commit `accdafd8` (CC-BY-4.0 Core ML conversion of `nvidia/parakeet-tdt_ctc-110m`)                                                                                                                                                   | `MelSpectrogram`, `AudioEncoder` (`.mlmodelc`), `vocab.json`, `tokenizer.json` (103 MB)                                                                                                  |

- Every Hugging Face source is pinned to a commit in `ModelCatalog.swift`. `download_model` lists
  the repository at that commit through the Hugging Face API
  (`/api/models/<repo>/tree/<revision>?recursive=true`), keeps only the files above and downloads
  them from `/<repo>/resolve/<revision>/<path>` into `<models-dir>/<model-id>.partial/`. A file
  arrives as `<file>.part`; files already complete in a leftover `.partial` directory are reused
  and a `.part` goes on from its last byte (an HTTP range), so an interrupted download resumes.
  A file is checked against the SHA-256 the catalog pins, else the one the listing gives (every
  large file).
  When every file is present a `.simple-voice-complete` marker (holding the total size) is written
  and the directory is renamed to `<models-dir>/<model-id>/`.
- Only an HTTP 200 reply is used, or 206 for the range asked for (`EngineCore/HubTransfer.swift`,
  `Speech/FileTransfer.swift`). huggingface.co's AWS WAF
  answers a client it flags with HTTP 202, `x-amzn-waf-action` and an empty body; that, HTTP 408,
  429 (honouring `Retry-After`, at most 60 s) and 5xx, a listing body that is not the JSON list
  (a captive portal or proxy page), a file shorter or longer than the listing says, and dropped
  connections are retried after 2, 4 and 8 s; after the fourth attempt, or at once for 401, 403
  and 404, the download fails with a message naming the host, the HTTP status and the file (for a
  non-JSON listing also its content type and first characters), never the decoder's "isn't in the
  correct format" (T2794). A failed file is deleted, so no partial or substituted file is installed.
- `model_status` is `ready` only when the marker exists; `sizeBytes` is the downloaded size.
- `preload` loads a model into memory; loaded models stay resident until `delete_model`, which
  unloads the model and removes both directories.
- A model may combine files from several repositories: the Whisper models take their tokenizer
  from `openai/whisper-large-v3`, stored at the top of the model directory so WhisperKit loads it
  without the network (the helper never lets WhisperKit download anything).
- A model shipped as one archive (`fluid-speech-pico`) downloads to `.download.tar` inside
  `<model-id>.partial/` (kept for a retry when interrupted), must match its pinned SHA-256
  (otherwise the tar is deleted and the download fails), and is unpacked by `EngineCore/Tar.swift`
  dropping its single top folder; then the same marker and rename apply.
- TinyASR (`TinyAsr.swift`, `EngineCore/TinyAsrPack.swift`) is Telegram's Rust library, linked as
  the static library `engine/tinyasr` builds (its C headers are in `Sources/CTinyASR`). It is
  pinned to a commit at which it is Apache-2.0; the crates.io package is still GPL-3.0 and must
  not be used. Cargo fetches the whole repository, about 2 GB because it holds every model, on the
  first build. `engine/tinyasr/build.sh`
  hides every symbol of the library but `tinyasr_*` and `tinylid_*`: FluidAudio's prebuilt
  NemoTextProcessing carries its own Rust runtime, and Swift's native build system (Xcode 26)
  fails to link two. It also drops the library's unwind tables, which it never uses (it aborts on
  a panic) and the iPhone app's link has no room for. A pack hears exactly one language per recording: a pinned
  `language` is used as is, else the bundled `tinylid` picks among `languages`; when no pack knows any of them the request
  fails and names the ones that work. `vocabulary` biases its decoder directly. It can return
  nothing for clear speech that begins with the recording, so an empty result is decoded again
  behind 0.3 s and then 0.5 s of silence. In a long recording it can skip a whole sentence, so a
  stretch that sounds like speech and got no words is heard again on its own (`SpeechGaps`). Both packs loaded take about 270 MB, up to 510 MB while
  transcribing. Adding a published pack is one `TinyAsrPack.all` entry, its checksum and size.
- Fluid Speech packs (`FluidSpeechPack.swift`, today Fluid Speech Pico) are Parakeet TDT v3's
  contract with the encoder as one `Encoder.mlmodelc` or pieces `Encoder-1…N` (`hidden_out` →
  `hidden_in`, each also taking `mel_length`; Pico has four). `SplitEncoder`, an `MLModel`
  subclass, runs the pieces back to back so FluidAudio's batch, sliding-window streaming and
  dictionary-booster paths use them as one encoder; another pack is one `forModel` entry (tar URL,
  SHA-256, size, piece count). Pico's joint has no top-K outputs, so no language hint is passed
  (the hint goes only to joints reporting `top_k_ids`). Its pieces use macOS 15 Core ML
  operations: on macOS 14 `model_status` is `unsupported`.
- Indic (`Indic.swift`, `IndicModels.swift`): Flex's Hindi `<|romanized|>` prompt
  (`EngineCore/IndicPack.swift`) makes the model write Roman Hinglish itself; no language is
  reported, like Hinglish Whisper. FluidAudio's tokenizer force-casts `vocab.json`, so the pack's
  vocabulary is checked first (an id → piece object with Flex's prompt tokens at their ids).
  Core ML states need macOS 15: on macOS 14 `model_status` is `unsupported`. Batch only (no live
  stream). The engine runs the parts itself rather than through FluidAudio's `CanaryManager`:
  the float32 preprocessor on the CPU, the int4 encoder on the GPU (on the Neural Engine Core ML
  runs every op of it on the CPU, 174 ms a pass, against about 115 ms), and `DecoderKV` on the
  Neural Engine. `DecoderKV` (built by `scripts/models/indic-flex/indic_kv.py`) is the decoder
  with its attention keys and values in Core ML states, one multifunction model: `fill` writes
  the encoder's keys and values, `prompt` runs the 10 prompt tokens in one call, `step` runs one
  token (about 5.4 ms on an M4). `EngineCore/IndicDecoding.swift` holds the greedy loop, the
  windows of up to 15 s and FluidAudio 0.17.4's `CanaryManager` seam merge. A window of a longer
  recording ends in a pause (`SoundLevels`), so no word is cut or heard twice at a join, and a
  window without speech is skipped, for which Flex makes up words. Only speech without a 0.2 s
  pause gets windows that overlap by 3 s and are merged.
  The load ends with one pass over a second of silence, so the first dictation does not pay Core
  ML's first-prediction setup. A pack downloaded before `DecoderKV` existed lacks it, so it no
  longer counts as downloaded (`ModelFolder.missing`) and is downloaded again.
  A new upstream version: run `scripts/models/indic-flex/publish.sh <upstream sha>`, then
  `indic_kv.py`, upload `DecoderKV.mlmodelc` and pin the revision in `ModelCatalog.swift`.
- Whisper (`Whisper.swift`): the language is pinned when `language` is sent; otherwise the helper
  runs WhisperKit's language detection with a sampler restricted to the `languages` tokens (all
  languages when none are sent; skipped when exactly one is allowed), then decodes with `prompt`
  as prompt tokens. Clips under 2 s are padded with silence (WhisperKit stops 1 s before the end).
  `quality` averages segments by token count; non-finite values (an empty segment's infinite
  compression ratio) are left out. Hinglish Whisper labels romanised Hindi as `en`.
- The first load of a Whisper model compiles it for the Neural Engine: about 110 s for Whisper
  Turbo and about 240 s for Hinglish Whisper on an M-series Mac; later loads take 1–2 s. The app
  preloads the Smart Select model after its download so this never lands on a dictation. On an
  M5 the GPU is no faster for either (T3026: encoder 249 vs 275 ms, decoder steps no faster), so
  WhisperKit's default Neural Engine placement stays.
- Parakeet TDT returns `quality.confidence` (FluidAudio's `ASRResult.confidence`, 0.1–1.0).
- Parakeet TDT takes a `vocabulary` (personal dictionary names, `Vocabulary::boost_terms`) in
  `transcribe`. When `parakeet-vocabulary` is downloaded (`VocabularyBoost.swift`), FluidAudio's
  CTC keyword spotter scores those names against the recording and its rescorer swaps a
  transcript word for a name only where the audio supports the name better; without the model
  the vocabulary is ignored. The rescorer's decisions are applied to the TDT transcript itself,
  so its punctuation and casing stay; a replacement much shorter than the word it replaces
  ("Ajvarhitanshu" → "Hitanshu") is refused, since it would drop a spoken name, and so is one
  spelled less than 75% like the words it replaces (on real recordings the rescorer alone wrote a
  team's product name over "Press control" and a five-letter name over "Kafka"). The result's
  `dictionaryFixes` counts the names written in. The booster loads once (`preload` of
  `parakeet-vocabulary`, or the first dictation that sends a vocabulary) and stays resident; a
  failed rescore is logged and the TDT text is returned unchanged. The app downloads it (103 MB)
  on its own once the Dictionary holds a name and Parakeet TDT (or Smart Select) transcribes
  (`models::fetch_booster`, at launch, on a settings change and after a Dictionary addition or
  import), unless `Settings.boosterAutoDownload` is off (Settings → Transcription → Dictionary
  names, which states the size); then only the Models list's Download fetches it and a deleted
  copy stays deleted. Only Dictionary names are boosted: the built-in packs' terms, even long
  compound brands, made it write "ClickHouse" over "Lakehouse" and "AirPods" over "get pods".
- Parakeet Flash is a streaming model; for a finished recording the whole file is fed through the
  streaming manager and then flushed.
- `apple-speech` assets belong to macOS. `download_model` installs them for the requested locale
  through `AssetInventory` (default `en-US`; `en` maps to en-US, `hi` to hi-IN) and
  `delete_model` releases the app's locale reservations so macOS can reclaim the space.
- `apple-intelligence` is never downloaded by the app; `model_status` reports whether the system
  model is available and why not (device not eligible, Apple Intelligence turned off, model still
  downloading).

## Permissions (TCC)

The helper is launched by Simple Voice.app, so macOS attributes its permission checks and
prompts to the app (the responsible process), not to the helper binary:

- `permissions` reads microphone (`AVCaptureDevice`), accessibility (`AXIsProcessTrusted`) and
  speech recognition (`SFSpeechRecognizer`) status for Simple Voice. `AXIsProcessTrusted` can
  keep answering false in a running process after access is granted, so while it does, the
  helper asks a short-lived copy of itself (`simple-voice-engine --check-accessibility`, exit
  status 0 when trusted). The Fn key retry and `paste` use the same check.
- `request_permission` shows the system prompt; for accessibility it opens the prompt that
  leads to System Settings, since that permission can only be granted there.
- `open_settings` opens the matching Privacy & Security pane.
- `paste` fails with `accessibility permission missing` when the app is not trusted.
- `selected_text` needs the same trust. It asks Accessibility for the focused element's selected
  text first; apps whose content Accessibility cannot see (web pages before Chrome builds its
  accessibility tree, Electron apps) are read with a synthetic Cmd+C instead, and the previous
  pasteboard items are written back right after.
- `prepare_edit_watch` and `watch_edits` need the same trust; they read the focused element's
  value and never post events.

When the helper is run directly from a terminal, TCC attributes it to the terminal app instead,
so results differ from what the app sees.

## Linux

`engine-linux/` builds `simple-voice-engine` for Linux: a Rust binary speaking the same protocol,
so `sv-engine` and the app do not know which helper they talk to. Its dependencies are
Linux-only; on macOS the crate compiles to a stub that exits with an error, so the workspace gates
never build whisper.cpp or sherpa-onnx there. The `unsafe` FFI lives inside the `whisper-rs` and
`sherpa-onnx` crates; the helper's own code stays `forbid(unsafe_code)`.

- Transcription routes by model id (`router.rs`, `models::Runtime`); both runtimes share one
  request/reply shape (`transcript.rs`). Models download into `--models-dir` in the Swift
  helper's layout (`<id>.partial/`, then `<id>/` with `.simple-voice-complete` once every file
  matches its pinned SHA-256); a model is a list of files pinned to one Hugging Face revision
  (`models.rs`), downloaded one after another under one progress bar.
- Parakeet TDT v3 (the default) and v2: NVIDIA's 0.6B models in sherpa-onnx's int8 ONNX export
  (`csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v{3,2}-int8`: encoder, decoder, joiner,
  tokens; 671 MB / 661 MB, CC-BY-4.0), run by the `sherpa-onnx` crate's offline transducer
  recognizer (`parakeet.rs`) on up to eight CPU threads; it links sherpa-onnx and ONNX Runtime
  statically from the crate's prebuilt archive. About RTF 0.1 on a laptop CPU, 20x faster than
  Whisper Turbo. Parakeet detects its language and takes no prompt, so `language`, `languages`,
  `prompt` and `vocabulary` are ignored (the dictionary booster is macOS-only), and `quality` is
  empty. `timestamps` yields sentence segments from the token times.
- Whisper large-v3-turbo on whisper.cpp (`whisper-rs`), the q5_0 file
  `ggml-large-v3-turbo-q5_0.bin` (574 MB, MIT) from `ggerganov/whisper.cpp`. Greedy decoding with
  temperature fallback; the encoder's context is sized to the clip instead of the full 30 s window
  (about 5x faster on a dictation); `languages` restricts detection to the user's languages and
  `prompt` carries the dictionary terms. Decoder states are reused between requests, because
  whisper.cpp's language detection encodes with the previous decode's context size.
- Every other catalog model, and `generate`, `polish`, `translate`, live streams, diarization,
  system audio and the correction watch, fail with a reason the app shows ("Runs on macOS
  only ..."); `model_status` reports those models `unsupported`.
- `paste` (params: optional `window`): when `window` is given (the `window` that
  `frontmost_app` returned at the start of the dictation), first focuses that window again
  (`xdotool windowactivate --sync` under X11, `swaymsg [con_id=N] focus` under Sway) and fails
  without pressing anything when it is gone or will not take focus, so the text stays on the
  clipboard. Then presses the paste keys once: Ctrl+V, or Ctrl+Shift+V when the window is a
  terminal (Ghostty, kitty, Alacritty, ...), where Ctrl+V reaches the program inside instead of
  pasting. Keys go through `xdotool` under X11; under Wayland `ydotool` (needs write access to
  `/dev/uinput`) or `wtype` (not on GNOME). Without one, `permissions` reports Accessibility
  denied and `paste` fails with the `accessibility permission missing` marker, so the app shows
  its copied-not-pasted notice. `frontmost_app` answers the focused window's id and class
  (`xdotool` and `xprop` under X11, `swaymsg` under Sway; empty elsewhere); `selected_text`
  reads the primary selection (`xclip` / `wl-paste`). The microphone is always granted (Linux has
  no per-app grant); Speech and System Audio are `restricted`.
- `mute_output` / `unmute_output`: the default sink through `pactl` (PulseAudio or PipeWire),
  by sink name, so the sink that was muted is the one unmuted.
- `login_item` / `set_login_item`: `$XDG_CONFIG_HOME/autostart/dev.yuyudhan.simplevoice.desktop`,
  which starts the app with `--autostart`.
- `watch_fn_key` answers inactive (no Fn key on Linux); overlay notifications are ignored.
- `input_devices_changed`: `pactl subscribe` (`input_watch.rs`) reports sources, cards and the
  server's default source. After a burst has been quiet for 300 ms, the helper checks the
  microphone as the app does (`sv_audio::check_input`; a speaker monitor is not a microphone)
  and sends the event only when the answer changed, so volume changes and recordings opening the
  source stay quiet. When the subscription ends (the server stopped or restarted) it checks once
  more and subscribes again after 10 s. Without `pactl` the app's 3 s poll is all there is.

External tools run without a shell, with a timeout. `engine-linux/check.sh` (run by `just test`
and `build-linux.sh`) checks `ping`, `model_status` and exit on stdin close against a built
binary.
