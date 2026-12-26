<div align="center">

<img src="client/app/icon.svg" alt="talkflow" width="96" height="96">

# talkflow

**Free, open-source dictation that runs on your own computer!**<br>
Hold <kbd>fn</kbd>, speak, let go. Your words are typed into whatever app you're in.

[![Latest release](https://img.shields.io/github/v/release/saamirkhrl/talkflow?label=release&color=1f1e22)](https://github.com/saamirkhrl/talkflow/releases/latest)
[![License: MIT](https://img.shields.io/github/license/saamirkhrl/talkflow?color=1f1e22)](LICENSE)
[![Platforms](https://img.shields.io/badge/platform-macOS%20%7C%20Windows-1f1e22)](#download)
[![GitHub stars](https://img.shields.io/github/stars/saamirkhrl/talkflow?style=flat&color=1f1e22)](https://github.com/saamirkhrl/talkflow/stargazers)
![Visits](https://visitor-badge.laobi.icu/badge?page_id=saamirkhrl.talkflow&left_text=visits&left_color=%231f1e22)

[Website](https://talkflow.live) · [Download](#download) · [Report a bug](https://github.com/saamirkhrl/talkflow/issues/new) · [Security](SECURITY.md) · [Español](README.es.md) · [Deutsch](README.de.md)

</div>

<p align="center">
<a href="https://www.star-history.com/#saamirkhrl/talkflow&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=saamirkhrl/talkflow&type=Date&theme=dark">
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=saamirkhrl/talkflow&type=Date">
    <img alt="Star history chart for saamirkhrl/talkflow" src="https://api.star-history.com/svg?repos=saamirkhrl/talkflow&type=Date">
  </picture>
</a>
</p>

<br>

<p align="center">
<img src="docs/how-it-works.svg" alt="How talkflow works: hold fn, Whisper transcribes on your Mac, simple rules tidy the text, the words are typed into your app">
</p>

## Contents

- [Features](#features)
- [Download](#download)
- [How it works](#how-it-works)
- [First launch](#first-launch)
- [Privacy](#privacy)
- [Uninstall](#uninstall)
- [Troubleshooting](#troubleshooting)
- [Contributing](#contributing)
- [License](#license)

## Features

- **Works in every app.** Text lands in the focused field, whether that's a chat, an email, a terminal or a document.
- **Private by design.** Speech is recognized by Whisper ([whisper.cpp](https://github.com/ggml-org/whisper.cpp)) on your own processor. It works with Wi-Fi off.
- **Free, with no account.** No sign-up, no subscription and no word limit.
- **Clean text.** Spoken punctuation, lists and filler-word removal are handled for you.
- **Learns your words.** Names and terms you correct are remembered.
- **Your shortcut.** <kbd>fn</kbd> by default, or any modifier key or combination you record.
- **A home screen.** Words dictated, speaking speed, your daily streak and the typing time you've saved.
- **Meeting notes (Mac).** In the app window's Notes section, record a call and get a transcript written on your Mac, with the voices told apart. A summary, action items and questions about the meeting are optional and use your own key. Mac only for now.
- **Hands-free.** Double-tap <kbd>fn</kbd> to keep dictating without holding it; tap it again to finish, or press <kbd>esc</kbd> to cancel.
- **From the menu bar.** Start dictation, take meeting notes and open your recent notes from the menu bar icon.
- **A recording bar.** While a meeting records, a small bar at the bottom of the screen shows the time, both voices' levels and Stop. Drag it anywhere.
- **Optional connections, all off until you turn them on** (Settings > Connections):
  - **Meeting reminders.** A minute before a meeting in your calendar, talkflow offers to join the call and take notes, and Home lists what's up next. It reads the calendars already in the Calendar app (Google, iCloud, Exchange) on your Mac, so there is no Google sign-in.
  - **Claude can read your notes.** A local MCP server (`talkflowd --mcp`) lets Claude Code, Claude Desktop and other MCP apps list, search and read your meeting notes. Read-only, no account, no network.
  - **Encrypted sync.** Keeps notes in step across your Macs through a folder you pick, such as one in iCloud Drive. Notes are sealed on your Mac with a key only your Macs hold; audio is never synced.
  - **Azure AI Foundry.** Use a Claude or OpenAI model deployed in your own Foundry resource instead of a direct key (Settings > API keys).
  - **OpenRouter.** Use any model on OpenRouter with your own key for meeting notes; a Claude model also handles punctuation and corrections (Settings > API keys).

## Download

| Platform | Download |
|---|---|
| macOS (Apple Silicon) | [Download](https://talkflow.live/download/mac-apple-silicon) |
| macOS (Intel) | [Download](https://talkflow.live/download/mac-intel) |
| Windows (x64, runs on Arm too) | [Download](https://talkflow.live/download/windows-x64) |

**Requirements:** macOS 13 or later, or Windows 10 (1809) or later. The speech model needs about 200 MB of disk space, plus about 574 MB for the optional, more accurate final-pass model, which downloads only if you turn on Accurate final pass in Settings. Meeting notes need macOS 14.2 or later; they can use that same larger model and, to tell voices apart (Apple Silicon only), about 21 MB of speaker models, both downloaded only when you click.

### Build from source

You need the Swift toolchain (`xcode-select --install`) and `cmake` to build the speech engine ([cmake.org](https://cmake.org/download/), `brew install cmake` or `pip3 install cmake`).

```bash
git clone https://github.com/saamirkhrl/talkflow.git
cd talkflow
./install.sh
```

## How it works

1. Hold <kbd>fn</kbd> and speak.
2. Let go of <kbd>fn</kbd>.
3. Your words are typed into the focused text field, once, when you release.

Nothing is typed while you speak, so nothing is ever deleted and retyped. That's what makes it feel smooth. English only for now.

To use a different shortcut, open **Settings > Shortcut** and pick Right Option, Right Command, Control + Option, or record your own.

## First launch

Setup walks you through it:

1. **Permissions:** Microphone and Accessibility. Accessibility also lets talkflow notice the <kbd>fn</kbd> key, so it doesn't ask for Input Monitoring (and isn't listed there). Meeting notes ask for one more, System Audio Recording, the first time you record a meeting.
2. **Speech engine:** it downloads the English model (about 190 MB) and starts the engine in the background. The engine (whisper.cpp's `whisper-server`) ships inside the app at `talkflow.app/Contents/Helpers/whisper-server`, so Homebrew isn't needed.

<details>
<summary>Upgrading from a Homebrew-based install</summary>

If an earlier talkflow set the engine up with Homebrew's `whisper-cpp`, talkflow moves its background service onto the bundled engine the next time it starts, keeping your model and settings. Homebrew's `whisper-cpp` stays installed; `brew uninstall whisper-cpp` removes it if nothing else needs it.

</details>

## Privacy

- **Speech stays on your computer.** It is transcribed locally by Whisper, on your Mac or PC. Dictation audio is held in memory and never written to disk.
- **Meeting notes (Mac).** When you click **Start recording** in Notes, talkflow records your microphone and, separately, the sound your Mac plays, through a Core Audio process tap (macOS 14.2 or later, with the System Audio Recording permission). It never uses Screen Recording and never connects to your meeting app. The recording is saved to disk until the notes are written: echo removal, telling the voices apart and Whisper transcription all run on your Mac, and the audio is deleted as soon as the transcript is saved. It is kept only if writing the notes or deleting the audio fails, and then the note says so and offers Delete. Notes use no network except two downloads you click (a larger speech model, about 574 MB, and speaker models, about 21 MB, from Hugging Face) and the key option below. Logs hold counts and durations, never what was said. **Telling the other people that they are being recorded is your responsibility, and the law on recording differs from place to place.**
- **Optional cloud keys.** In Settings > API keys you can add your own OpenAI key (transcription) or Anthropic key (punctuation). That step then goes to that provider and is billed to your account. It's off unless you add a key. Without Apple Intelligence, AI corrections (off by default) also use the Anthropic key while Claude punctuation is on, so the dictated text is sent to Anthropic in a second, billed request. Summary, action items and Ask in meeting notes use your key once one is saved (talkflow asks once before the first request): a meeting's transcript text (never audio) is sent to Anthropic, or to OpenAI if you only have an OpenAI key, billed to you.
- **Optional connections.** Each is off until you turn it on, and each says what it does before you do.
  - *Meeting reminders* asks macOS for calendar access the first time you turn it on and reads events on your Mac only. Titles and links are kept in memory, never written to disk or sent anywhere.
  - *The MCP server* runs only when an MCP app you set up starts it, talks to that app over a local pipe (no network port), and is read-only. While the switch is off it answers every request with nothing. What the connected app does with what it reads is up to that app.
  - *Encrypted sync* seals each note with AES-GCM using a 256-bit key kept beside your API keys in `~/Library/Application Support/com.samir.talkflow/sync-key` (readable only by you), and writes only the sealed files to the folder you pick. File and folder names are keyed hashes, so the folder doesn't reveal which note is which. The key reaches another Mac only if you carry its recovery code there yourself. There is no talkflow server.
  - *Azure AI Foundry* sends the same transcript text the key option above would send, to your own Foundry resource instead, billed to your Azure account.
  - *OpenRouter* sends the same transcript text to OpenRouter, and on to the model you chose, only once you save a key, billed to your OpenRouter account. Audio never leaves your Mac.
- **Update checks.** The app checks GitHub for updates shortly after it starts (when you're online), every few hours while it runs, and when you open the app window. It downloads only the release's small manifest file. Updates install only when you click, and only if the download matches the release's sha256 checksum. See [docs/releases.md](docs/releases.md).
- **Install count.** The first time an official release runs while online, it sends one empty request so installs can be counted. It sends no ID and nothing about you, your computer or your usage, and once it succeeds it never sends again. Builds from source send nothing. See [docs/telemetry.md](docs/telemetry.md).
- **Your data** lives in one folder: `~/Library/Application Support/talkflow/` on a Mac, `%APPDATA%\talkflow\` on Windows. `stats.json` holds your stats and `settings.json` your settings and learned words. On a Mac, meeting notes are in `notes/<id>/` there (the transcript, the note's details and any summary or questions); apart from learned words, they are the only text of what was said that talkflow keeps. On Windows, models and logs are in `%LOCALAPPDATA%\talkflow\`.
- **Full details** are in the [privacy policy](https://talkflow.live/privacy).

## Uninstall

In talkflow's **Settings**, scroll to **Uninstall talkflow** and click **Uninstall...**. It removes the app (the speech engine is inside it), the engine's background service, the speech models, saved API keys, logs, caches, the login item and the app's permissions. It doesn't touch Homebrew or anything installed with it.

Your data folder, meeting notes included, is kept, so reinstalling picks up where you left off. Delete `~/Library/Application Support/talkflow/` for a completely fresh start.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Holding fn does nothing | Right-click the talkflow icon in the menu bar and choose **Finish setup...** (it shows while something is missing; Home has the same link) and do what it asks. If Accessibility was just granted, press **Restart talkflow**. |
| The emoji picker or dictation opens when you press fn | System Settings > Keyboard > "Press the globe key to" > **Do Nothing**. |
| Words never appear | The speech engine may be down. `curl http://127.0.0.1:8178/` should answer. Log: `~/Library/Logs/TalkFlow/whisper-server.log`. Restart it with `launchctl kickstart -k gui/$(id -u)/com.samir.talkflow.whisperserver`. |
| Setup says the speech engine is missing | The app is damaged or incomplete. Download talkflow again and replace the copy in Applications. |
| A permission is on but it still fails (often right after an update) | macOS is holding the permission for the previous copy. Right-click the talkflow icon in the menu bar, choose **Finish setup...** and press **Reset and allow again**, or remove talkflow from that list in System Settings with **-**, add it again with **+** and switch it on. Why: [docs/signing.md](docs/signing.md). |

Still stuck? [Open an issue](https://github.com/saamirkhrl/talkflow/issues/new) with your macOS version and what you tried.

## Contributing

Bug reports, ideas and pull requests are welcome.

- **Bugs and ideas:** [open an issue](https://github.com/saamirkhrl/talkflow/issues). Include your OS version and steps to reproduce.
- **Pull requests:** keep each one focused on a single change, and describe how you tested it.
- **Docs:** typo fixes and clarifications in the README or `docs/` are welcome as small PRs.
- **Security issues:** please don't file a public issue. See [SECURITY.md](SECURITY.md) for private reporting.

## License

talkflow is released under the [MIT License](LICENSE).
