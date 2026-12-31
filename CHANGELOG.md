<!-- FilePath: CHANGELOG.md -->

# Changelog

Release notes for each version are also on the
[GitHub releases page](https://github.com/yuyudhan/simple-voice/releases).

## Unreleased

## v0.5.6 - 2026-12-31

### Added

- TinyASR, Telegram's tiny speech model, as a voice model you can download (70 MB, the smallest)
  in Settings → Transcription. It runs on the processor alone and writes a sentence in about a
  tenth of a second, in English, Hindi, Marathi, Urdu, Spanish, Italian or Portuguese, and it
  uses your Dictionary's names. It hears one language per recording and writes Hindi in
  Devanagari. In English, Parakeet makes about half as many mistakes. The default model does not
  change. macOS only.
- "Recommended for you" in Settings: a model or a setting that suits your languages and computer
  better, with the reason and one button that does it; the model list marks the recommended model.
  Nothing changes until you press the button. For this, Simple Voice now reads one public file
  from GitHub once a day; it sends nothing about you or your computer. Turn it off in Settings →
  App → Recommendations.

### Changed

- The saved Groq key shows its last four characters in Settings, so you can tell which key it is.

### Fixed

- Linux: the app starts again on Ubuntu 22.04 and 24.04. Recent 0.5 builds, 0.5.5 included, needed
  a newer system library (glibc 2.43) than those have.

### Security

- Updated `serde_json` past two published advisories (RUSTSEC-2026-0649 and RUSTSEC-2026-0650).

## v0.5.5 - 2026-12-23

### Changed

- Numbers you say are written as numerals: "zero point three point nine one five one" comes out as
  0.3.9151, "twenty five tickets" as 25 tickets, "fifty percent" as 50% and "two lakh fifty
  thousand" as 2,50,000. It works with every voice model, with or without a formatting model.
  Small numbers in a sentence ("one of them") stay words. It is on after updating; turn it off in
  Settings → Formatting → Write numbers as numerals.

## v0.5.4 - 2026-12-21

### Changed

- The Fallback language setting is gone. Only Groq used it, to transcribe again a recording whose
  language it heard as one you don't speak; Groq now does that in the first of your languages
  that is not English (Hindi, for most people). Nothing to do after updating: your languages stay
  as they are.

### Fixed

- A phrase the speech model got stuck repeating is written once.

## v0.5.2 - 2026-12-09

Using Groq? Paste your Groq API key once in Settings after updating: since v0.5.1 Simple Voice
keeps it in its own storage and no longer reads the key an earlier version saved in the
Keychain.

### Changed

- Every voice model downloaded from Hugging Face is pinned to an exact commit of its repository,
  so a change upstream never changes the model Simple Voice downloads.

### Fixed

- Parakeet TDT v3 is now told to expect English whenever English is among your dictation
  languages (otherwise the first selected language it knows), instead of guessing among its
  European languages on its own. It still cannot write Hindi, Hinglish or Telugu: choose Smart
  Select or a Whisper or Indic model for those.
- Linux: the installer accepts `libgtk-3-0t64`, the name GTK 3 has on Ubuntu 24.04, Debian 13
  and later, instead of asking for `libgtk-3-0` there.

## v0.5.1 - 2026-12-07

### Changed

- Indic (Hinglish) is about eight times faster: its decoder remembers the words it has already
  written and runs on the Neural Engine, so a sentence is written in about a third of a second
  (0.35 s on an M4 Mac mini, against 3 s before). The download is now 675 MB; an Indic model
  downloaded before downloads its new part again by itself.

### Fixed

- Simple Voice no longer asks for your login keychain password ("Simple Voice wants to access
  key dev.yuyudhan.simplevoice.groq"). Your Groq API key is now kept by Simple Voice itself, in a
  file only you can read in its data folder, and Settings looks it up only when Groq is chosen.
  A key saved by an earlier version is not read: if you use Groq, paste your key again in
  Settings.
- The message after an update ("Simple Voice is updated to …") is green, like other good news,
  instead of orange.

## v0.5.0 - 2026-11-26

### Added

- Formatting while you speak: with the live transcript on and on-device models, the recording so
  far is transcribed again every few seconds and its finished sentences go through the AI
  formatting pass while you are still talking, so after you stop only the last part is
  formatted. The pasted text still comes from the whole recording; a formatted sentence is kept
  only where its words match it exactly.
- Fluid Speech Pico, FluidVoice's compressed Parakeet (161 MB, a third of Parakeet TDT v3), as a
  voice model in Settings → Transcription on macOS 15+. Choose it like any other model; it uses
  the Dictionary booster like Parakeet TDT. CC-BY-4.0, credit FluidVoice.
- Indic (Hinglish): Hindi and Hindi-English dictation written in Roman letters ("main kal office
  aaunga") by Indic-Transcribe-Flex, the model FluidVoice's Indic option is built on, on this Mac
  (macOS 15+, 698 MB download, no account needed). It runs on the GPU, is ready about two
  seconds after you choose it, and writes 9 s of speech in about a second on an M5. Smart Select
  now runs it first for Hinglish, with Hinglish Whisper as its retry. Built with
  Indic-Transcribe-Flex from Bodhan AI / AI4Bharat (Indic Open Model License v1.0).

### Changed

- Settings → Dictation → Input device no longer has an Automatic entry. It shows the Mac's
  built-in microphone, selected by default, and connecting Bluetooth headphones never moves
  dictation to them; choose another input there to keep it. A Mac without a built-in microphone
  (Mac mini, Mac Studio) shows "System default (…)" and says so. iMac microphones now count as
  built-in.

### Fixed

- A long dictation is no longer pasted with most of its words missing: when the AI formatting
  pass returns under 60 % of the words of a dictation of 60 words or more, the unformatted text
  is pasted instead and History says why.
- Downloading a voice model (Parakeet TDT v3 and the others from Hugging Face) no longer fails
  with "The data couldn't be read because it isn't in the correct format" when Hugging Face's bot
  check or a network filter answers instead of the file list. Simple Voice now tries again after
  a few seconds (also after rate limits, server errors and dropped connections), and if it still
  fails it says what failed, with the HTTP status and what to try. A file that arrives short or
  replaced is never installed.

## v0.4.1 - 2026-11-12

### Changed

- A shorter install command: `curl -fsSL https://yuyudhan.github.io/simple-voice/install | sh`.
  That address serves the latest release's `install.sh` byte for byte, published only after it
  matches the release's new `SHA256SUMS`. The README leads with it.
- `install.sh` and `install-linux.sh` are POSIX `sh` now (piped to `sh`, `dash`, `bash` or `zsh`;
  the older `| bash` still works). They print `✓` steps, the installed version and one `Next:`
  line; every failure (a missing release, no network, a checksum mismatch) is one
  `simple-voice: error: ...` line with exit status 1, and the download folder is removed on every
  exit. `install.sh` checks `install-linux.sh` against `SHA256SUMS` before it hands over on Linux.
  `SIMPLE_VOICE_VERSION` picks a release like `--version`.
- Every release carries `SHA256SUMS` (`scripts/release/checksums.sh`, run by both publish steps;
  `just checksums X.Y.Z` after uploading a changed installer).

## v0.4.0 - 2026-11-09

### Added

- A banner at the top of the window for every problem that stops or degrades dictation. Each one
  says in plain words what is wrong and has a button for the fix, and goes away by itself once the
  problem is fixed. The problems covered are: no microphone; the chosen microphone missing,
  unplugged, muted or sending no audio; the microphone busy or failing to open; microphone or
  Accessibility access off; the speech engine stopped or not responding; the voice model missing,
  downloading, unavailable or failing; the Groq key missing or refused, its rate limit and no
  network; a shortcut taken by another app; and on Linux, no PipeWire/PulseAudio, no paste tool,
  or Wayland's missing global shortcuts. The buttons open the exact System Settings pane, choose
  a microphone, check again, restart the engine, download the model, or open provider or
  shortcut settings.
- The menu bar menu and its tooltip show the most important problem; choosing it opens the
  window.
- [Troubleshooting](docs/troubleshooting.md): what each banner means and how to fix it.

### Fixed

- A computer without a microphone (a Mac mini, a desktop without a headset) no longer waits
  silently forever when you dictate. Simple Voice refuses to start the dictation and says that
  no microphone is connected.
- Unplugging the microphone during a dictation stops the recording at once and transcribes what
  was heard up to that point, instead of hanging.
- On Linux, a failing or missing audio device no longer floods the log with tens of thousands of
  ALSA errors a minute. The failing stream (microphone capture or the sound cues' output) is
  closed, the error is logged once, and the app reports the problem.
- `simple-voice --start` with no usable microphone prints why (the banner's words, such as "No
  microphone connected") and exits with status 1, instead of doing nothing.
- On Linux, plugging in or pulling out a microphone (or changing the default input) shows or
  clears the "No microphone connected" banner at once instead of at the next check a few seconds
  later.
