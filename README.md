# Dito

Turns speech into text on your own Mac. Dito is a simple, lightweight menu bar app that records audio and transcribes it locally with Whisper. The Whisper model can be swapped without touching the app.

**Website:** [bala.lat/dito](https://bala.lat/dito)

## What it does

| Mode | Shortcut | What it does |
|---|---|---|
| Record and transcribe | ⌃⌥R | Transcribes when you stop |
| Speak and paste | ⌃⌥D | Transcribes and pastes into the focused field |
| Record and save | ⌃⌥G | Saves the audio to transcribe later |

- Any of the three shortcuts stops the current recording.
- For calls, Record and transcribe and Record and save also pick up what you hear, even with headphones. This includes any other sound the Mac plays, needs macOS 14.4 or later, and can be turned off in the settings. Let people know you're recording.
- There's no time limit. An hour takes about 115 MB, or twice that during a call until it's transcribed.
- If the microphone disconnects, Dito goes on with the one that's left, in a new recording.
- A tab slides out of the notch to show the recording, the transcription progress and the result, then goes back in. On screens without a notch, it comes from below the menu bar.
- After Record and transcribe, the text appears in the notch with a button to copy it.
- The menu bar icon follows along: it moves with your voice, fills up from 0 to 100% during transcription and turns into a check mark at the end.
- Every recording stays in a list, where you can copy the text, transcribe again, show the file in Finder or move it to the Trash.
- If Dito closes during a recording or transcription, the audio is kept to transcribe later.
- In the settings, a small preview shows what each option changes. You choose where Dito shows up (menu bar, notch or both), a full or compact panel, and how much the tab and the menu bar icon show. You can also keep a microphone button below the notch, get quick actions by pointing at it, and open the panel with ⌃⌥O.
- If you hide the menu bar icon and get lost, open Dito again from Finder or Spotlight to show the panel.
- The language is detected automatically, or you can pick any language the model supports.

## Privacy

Dito runs entirely on your Mac. At launch it asks macOS to block network access for itself and for everything it runs, including Whisper (`Offline.swift`). The kernel enforces the block, and Dito won't open if it can't be applied.

Models come from a separate program, Dito Downloader, which only runs when you ask for a model. macOS stops it from opening your recordings, and every model it downloads has to match a known checksum.

Recordings and text are stored unencrypted in `~/Library/Application Support/Dito/Recordings`. Text you copy or paste goes through the system clipboard, where other apps can read it.

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 14 or later. Nothing else: no Homebrew, no developer tools, no account.

Open Terminal, paste this line and press Return:

```sh
curl -fsSL https://github.com/felipewurch/dito/releases/latest/download/install.sh | zsh
```

It downloads Dito (about 5 MB) and the best Whisper model for your Mac (574 MB), tests that it transcribes, puts Dito in Applications and opens it. If something stops it halfway, run the same line again: it continues from there.

Then allow these when Dito asks:

1. **Microphone**, to record.
2. **Accessibility**, to paste for you. Turn on Dito in System Settings > Privacy & Security > Accessibility. Without it, Dito copies the text and you paste it.
3. **System audio recording**, to include the other people in your calls. Without it, Dito only records your microphone.

To try it, click in any text field, press ⌃⌥D, speak, and press it again.

Use the command instead of downloading `Dito.zip` in the browser. Dito isn't notarized by Apple, so macOS blocks a copy downloaded that way.

<details>
<summary>Install with Claude Code</summary>

> Install Dito from github.com/felipewurch/dito

</details>

## Change, update and remove

To change the model, open Dito's settings (the gear). The arrow gets the best one for your Mac, and the menu has the others. The same and more is available in Terminal:

| What | Command | Permissions |
|---|---|---|
| Get the best model for this Mac | `~/.local/bin/dito model best` | Stay |
| Use a specific model | `~/.local/bin/dito model small` | Stay |
| See all the models | `~/.local/bin/dito models` | Stay |
| Delete a model | `~/.local/bin/dito remove small` | Stay |
| Update Dito | `~/.local/bin/dito update` | Allow again if the app changed |
| Check that everything works | `~/.local/bin/dito check` | Stay |
| Uninstall, keeping recordings and models | `~/.local/bin/dito uninstall` | Removed |

Dito never updates on its own, and an installed version keeps working without updates or internet.

**If something goes wrong**

- Run `~/.local/bin/dito check`. To repair, run the install line again: it keeps your recordings, settings and models.
- If the Accessibility switch looks on but pasting fails, run `tccutil reset Accessibility local.dito` and allow it again.
- If the menu bar icon is hidden, open Dito from Finder or Spotlight to see the panel.

**Install without internet**

Save `install.sh` and `Dito.zip` from a [release](https://github.com/felipewurch/dito/releases), and the model file for that Mac (its address is in [`models.txt`](models.txt)), in one folder. Then run `DITO_FROM=/path/to/folder zsh /path/to/folder/install.sh`.

**Where things are**

| What | Where |
|---|---|
| App | `/Applications/Dito.app` (or `~/Applications` if you can't change the first one) |
| Recordings and text | `~/Library/Application Support/Dito/Recordings` |
| Models | `~/Library/Application Support/Dito/Models` |
| Whisper engine and the `dito` command | `~/Library/Application Support/Dito/Tools` |

## Models

Dito works with Whisper models in the `whisper.cpp` format (`ggml-*.bin`). It chooses `large-v3-turbo-q5_0`, or `small-q5_1` if there isn't enough free disk space. [`models.txt`](models.txt) has the full list and the order of choice, and the `dito` command always reads its newest version.

Larger isn't always better. In a small test with real recordings (24 in each language, on an M3 Pro), the default was as accurate as the larger models:

| Model | Errors, Portuguese | Errors, English | 2 minutes of audio | Memory |
|---|---|---|---|---|
| `small-q5_1` | 12.1% | 7.6% | 4 s | 0.6 GB |
| `large-v3-turbo-q5_0` (default) | 8.8% | 6.6% | 8 s | 1.0 GB |
| `large-v3-turbo-q8_0` | 8.6% | 6.8% | 8 s | 1.3 GB |
| `large-v3-turbo` | 8.6% | 6.8% | 13 s | 2.1 GB |
| `large-v3-q5_0` | 9.2% | 7.0% | 27 s | 2.2 GB |

All the models:

<!-- models:start -->
| Model | Size | Compact versions |
|---|---|---|
| `tiny` | 78 MB | `tiny-q5_1` (32 MB), `tiny-q8_0` (44 MB) |
| `base` | 148 MB | `base-q5_1` (60 MB), `base-q8_0` (82 MB) |
| `small` | 488 MB | `small-q5_1` (190 MB), `small-q8_0` (264 MB) |
| `medium` | 1.5 GB | `medium-q5_0` (539 MB), `medium-q8_0` (823 MB) |
| `large-v3-turbo` | 1.6 GB | `large-v3-turbo-q5_0` (574 MB, default), `large-v3-turbo-q8_0` (874 MB) |
| `large-v3` | 3.1 GB | `large-v3-q5_0` (1.1 GB) |
<!-- models:end -->

These models understand about 100 languages. Versions ending in `.en`, such as `small.en`, only understand English. See the [full list](https://huggingface.co/ggerganov/whisper.cpp/tree/main).

## Build and test

This needs Apple's command line tools (`xcode-select --install`). From a clone, `./install.sh` builds and installs everything.

```sh
./build.sh                                                     # creates build/Dito.app
./engine.sh                                                    # creates build/tools, with the Whisper engine from fixed sources
./release.sh                                                   # creates dist/, with the installer and the finished app
build/Dito.app/Contents/MacOS/Dito --check audio.wav /tmp/out  # tests; needs a 16 kHz mono WAV with speech
build/Dito.app/Contents/MacOS/Dito --shots /tmp/screens        # images of each screen (the folder must exist)
build/Dito.app/Contents/MacOS/Dito --listen /tmp/sound.wav     # records what the Mac plays for 8 seconds
build/Dito.app/Contents/MacOS/Dito --get tiny-q5_1             # downloads a model the way the settings do; needs Dito installed
```

None of them uses the microphone. `--check` tries to reach example.com to confirm the block works.

## Code

- `AppModel.swift`: state, recording, transcription queue and dictation
- `CallAudio.swift`: records what the Mac plays and joins it with the microphone
- `Store.swift`: recording files
- `Whisper.swift`: runs `whisper-cli`
- `Offline.swift`: network block
- `Download.swift`, `downloader.c`: asks for a model, and the separate program that gets it
- `System.swift`: global shortcuts and pasting
- `FloatingPanel.swift`: tab below the notch
- `Options.swift`: the person's choices
- `SettingsView.swift`, `SettingsPreview.swift`: settings screen and its live preview
- `StatusIcon.swift`: animated menu bar icon
- `Estimate.swift`: transcription progress
- `Views.swift`: interface
- `main.swift`: menu bar and test modes
- `install.sh`, `dito`, `models.txt`: installer, command and model list
- `build.sh`, `engine.sh`, `release.sh`: build the app, the engine and a release

## Credits

Dito's transcription is possible thanks to these projects, all under the MIT license ([full text](licenses.txt)):

- [Whisper](https://github.com/openai/whisper), by OpenAI: the speech models
- [whisper.cpp](https://github.com/ggml-org/whisper.cpp), by Georgi Gerganov and contributors: runs the models on the Mac
- [Silero VAD](https://github.com/snakers4/silero-vad), by the Silero team: finds the speech in the audio

## License

Copyright (c) 2026 Felipe Würch. Dito is free software under the [GNU General Public License v3.0](LICENSE): you can use, change and share it, but if you distribute a modified version, its source code must stay open under the same license. It comes with no warranty.
