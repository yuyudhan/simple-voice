<!-- FilePath: README.md -->

<p align="center">
    <img src="branding/icon.png" width="128" height="128" alt="Simple Voice icon">
</p>

<h1 align="center">Simple Voice</h1>

<p align="center">
    Speak anywhere on your Mac. Clean, well-formatted text lands in whatever you are typing into.
</p>

```sh
curl -fsSL https://yuyudhan.github.io/simple-voice/install | sh
```

<p align="center">
    Installs or updates Simple Voice for your user, checked against the release's SHA-256 and code signature. Apple Silicon Mac with macOS 14+, or Debian/Ubuntu on x86-64. <a href="#install">Other ways to install</a>
</p>

<p align="center">
    <a href="https://github.com/yuyudhan/simple-voice/releases/latest"><img src="https://img.shields.io/github/v/release/yuyudhan/simple-voice?label=release" alt="Latest release"></a>
    <a href="https://github.com/yuyudhan/simple-voice/actions/workflows/ci.yml"><img src="https://github.com/yuyudhan/simple-voice/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
    <img src="https://img.shields.io/badge/macOS-14%2B%20%C2%B7%20Apple%20Silicon-black" alt="macOS 14+ on Apple Silicon">
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
</p>

<p align="center">
    <a href="#install">Install</a> · <a href="docs/features.md">Features</a> · <a href="docs/getting-started.md">Getting started</a> · <a href="docs/privacy.md">Privacy</a>
</p>

![Holding fn while saying a short greeting that changes its mind ("the launch is on friday, no wait, thursday"), then the cleaned-up email pasted into Mail](docs/images/demo.gif)

## Install

Requires an Apple Silicon Mac with macOS 14 (Sonoma) or later, or Debian/Ubuntu Linux on x86-64 (see [Simple Voice on Linux](docs/linux.md)).

```sh
curl -fsSL https://yuyudhan.github.io/simple-voice/install | sh
```

That address serves the `install.sh` of the latest release byte for byte; the same script is at `https://github.com/yuyudhan/simple-voice/releases/latest/download/install.sh` (`curl -fsSL <that URL> | sh` works the same, and so does the older `| bash`). It downloads into a temporary folder it removes when it ends, checks the download against the release's SHA-256 checksum and the app's code signature before it replaces `~/Applications/Simple Voice.app`, and needs no administrator password. To install a specific release, use `... | sh -s -- --version X.Y.Z`.

Then open **Simple Voice** from Spotlight or `~/Applications` and grant the permissions it asks for: Microphone and Accessibility, plus Speech Recognition if you use Apple Speech. See [Getting started](docs/getting-started.md).

| Task                          | How                                                                   |
| ----------------------------- | --------------------------------------------------------------------- |
| Upgrade                       | Click **Install update** in the app, or run the install command again |
| Uninstall                     | `... \| sh -s -- --uninstall`                                         |
| Uninstall and delete all data | `... \| sh -s -- --uninstall --purge`                                 |

Uninstalling quits the app, removes it and resets its permissions; your history, dictionary and settings stay in `~/.simplevoice` for a later reinstall. `--purge` deletes them too, including a database you moved in Settings → Privacy & data (the folder itself and any other files in it stay).

Releases are signed with the project's own certificate, so macOS keeps Simple Voice's permissions across upgrades. Until Apple notarizes them, the install script clears the download quarantine so macOS opens the app.

## Why Simple Voice

- **Works everywhere.** Mail, chat, your editor, a terminal: the text is pasted where your cursor is.
- **Local by default, Groq optional.** Smart Select picks the model from the languages you speak: Parakeet, Whisper (Hindi and Hinglish too) or Apple Speech, with Apple Intelligence or a downloaded Qwen3 4B model for clean-up. No cloud, no account, works offline. If you want Groq's hosted Whisper or chat models, add your own Groq API key and turn them on; Settings says plainly what is sent, and the on-device models take over whenever Groq fails.
- **Personal touches.** A style per app, snippets you trigger by voice, optional spelling hints from the text around your cursor and your code editor, and a live transcript while you speak.
- **Meetings.** Record a meeting (and optionally what your Mac plays), get a timestamped transcript split by speaker, a summary with action items, answers grounded in the transcript, and translations, all on-device.
- **Reads like you wrote it.** Fillers and false starts are dropped, lists get laid out, and your dictionary spells names and jargon your way.
- **Yours alone.** No account, no telemetry. History, dictionary and insights stay on your Mac.

![Five spoken phrases turned into clean text: fillers and false starts dropped, shortcuts, jargon, dictionary names and Hinglish](docs/images/cleanup.gif)

See [all features](docs/features.md).

## How it works

![Hold fn and speak, speech to text, clean up, pasted in place](docs/images/how-it-works.gif)

Hold **fn** and speak, let go to paste. Or press **Control+/** to start and stop. Both shortcuts can be changed in Settings, where you can also let Esc cancel a recording (off by default).

To change text you already wrote, select it in any app, press **Option+/**, say how to change it ("make this more formal", "turn this into bullets", "fix the typos") and press **Option+/** again. The rewrite replaces the selection, and Cmd+Z undoes it.

![Selecting a note, pressing Option+/ and saying "make this more formal", then the note rewritten in place](docs/images/edit-by-voice.gif)

|                | On-device (default)                                                                                                                                                    | Groq (optional, your own key)                                                      |
| -------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| Speech to text | Parakeet TDT v3 (25 European languages), Parakeet TDT v2 and Flash Dictation (English), Hinglish Whisper (Hindi, Hinglish), Whisper Turbo (99 languages), TinyASR (7 languages, 70 MB), Apple Speech | Whisper Large v3 Turbo or Whisper Large v3                                         |
| Clean up       | Apple Intelligence, or Qwen3 4B Instruct (llama.cpp, any Apple Silicon Mac)                                                                                            | Any Groq chat model (default `qwen/qwen3.8-27b`)                                   |
| Meetings       | Your voice model with timestamps, a 22 MB speaker diarization model, and your clean-up model                                                                           | Summaries and chat only; recordings, transcription and translation stay on the Mac |
| You need       | A one-time model download (22 MB to 3.1 GB); Apple Speech and Apple Intelligence need macOS 26                                                                         | A Groq API key, kept by Simple Voice on your Mac                                         |

Mix and match: any speech engine works with any clean-up model, and clean-up can be turned off. If clean-up fails, the plain transcript is pasted, so nothing is lost. If Groq fails or is slow, your on-device choice does the job instead.

## A look inside

![A tour of the History, Insights, Dictionary, Style and Models pages](docs/images/tour.gif)

- **History.** Every dictation with the time, the app it went to and the text. Search, copy, retry.
- **Insights.** Speaking speed, words, streaks and where you dictate.
- **Dictionary.** Names, jargon and `heard -> written` rules.
- **Style.** Formal or Casual, overall, per kind of app, or per app.
- **Snippets.** Spoken triggers for text you use often.
- **Meetings.** Recordings, speakers, summaries, questions and translations.
- **Transcription.** Pick an on-device voice model, or opt into Groq Whisper.

## Your data stays yours

![No account, no telemetry, and everything stored in ~/.simplevoice on your Mac](docs/images/privacy.gif)

Everything lives in `~/.simplevoice` on your Mac: settings, history, dictionary, snippets, meetings, insights and downloaded models. There is no account and no telemetry. By default nothing you say or write leaves your Mac; the only network use is a model download you start, the daily update check and a daily read of a public recommendations file; both daily requests can be turned off. If you turn on Groq, the recordings or text of the parts you chose go to Groq under your own API key, which Simple Voice keeps in `~/.simplevoice`, readable only by you. Read more in [Privacy and your data](docs/privacy.md).

## Build from source

You need macOS 14 or later on Apple Silicon, Xcode 26 or its Command Line Tools (for the macOS 26 SDK), Rust via [rustup](https://rustup.rs), [bun](https://bun.sh), [just](https://just.systems) and sqlx-cli with SQLite support.

```sh
git clone https://github.com/yuyudhan/simple-voice.git
cd simple-voice
just setup     # install dependencies and git hooks
just dev       # run the app
just build     # build the release .app (a .deb on Linux)
```

On Debian/Ubuntu the same commands work without Xcode; the [development guide](docs/internal/development.md#linux-debianubuntu-x86-64) lists the packages to install.

The [development guide](docs/internal/development.md) covers the prerequisites, quality gates and the Swift engine helper.

## Contributing

Issues and pull requests are welcome. Start with the [contributor guide](AGENTS.md) and [docs/internal](docs/internal/), and run `just check` before you push.

## License

[MIT](LICENSE) © 2026 yuyudhan
