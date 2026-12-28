# Dito

Turns speech into text on your own Mac. Dito is a simple, lightweight menu bar app that records audio and transcribes it locally with Whisper. The Whisper model can be swapped without touching the app.

## What it does

| Mode | Shortcut | What it does |
|---|---|---|
| Record and transcribe | ⌃⌥R | Transcribes when you stop |
| Speak and paste | ⌃⌥D | Transcribes and pastes into the focused field |
| Record and save | ⌃⌥G | Saves the audio to transcribe later |

- Any of the three shortcuts stops the current recording.
- A tab slides out of the notch to show the recording, the transcription progress and the result, then goes back in. You can also keep a microphone button there. On screens without a notch, it comes from below the menu bar.
- The menu bar icon follows along: it moves with your voice, fills up from 0 to 100% during transcription and turns into a check mark at the end.
- Every recording stays in a list, where you can copy the text, transcribe again, show the file in Finder or move it to the Trash.
- If Dito closes during a recording or transcription, the audio is kept to transcribe later.
- The language is detected automatically, or you can pick any language the model supports.

## Privacy

Dito runs entirely on your Mac. At launch it asks macOS to block network access for itself and for everything it runs, including Whisper (`Offline.swift`). The kernel enforces the block, and Dito won't open if it can't be applied. Only setup uses the internet, to install `whisper-cpp` and download the models.

Recordings and text are stored unencrypted in `~/Library/Application Support/Dito/Gravacoes`. Text you copy or paste goes through the system clipboard, where other apps can read it.

## Install

You need a Mac with Apple silicon, macOS 14 or later, and [Homebrew](https://brew.sh). Tell Claude Code:

> Install Dito from github.com/felipewurch/dito

Or do it yourself, in a folder you'll keep:

```sh
git clone https://github.com/felipewurch/dito.git && cd dito && ./install.sh
```

Then allow Microphone and Accessibility when Dito asks. Accessibility is only used to paste.

## Update

| What | How | Permissions |
|---|---|---|
| Whisper model | `./model.sh small`, then pick it in the gear menu | Stay |
| Whisper engine | `brew upgrade whisper-cpp` | Stay |
| Dito | `git pull --ff-only && ./install.sh` | Allow again if the app changed |

If the Accessibility switch looks on but pasting fails, run `tccutil reset Accessibility local.dito` and allow it again.

## Models

Dito works with Whisper models in the `whisper.cpp` format (`ggml-*.bin`). Larger models are usually more accurate and slower.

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

```sh
./build.sh                                                     # creates build/Dito.app
build/Dito.app/Contents/MacOS/Dito --check audio.wav /tmp/out  # tests; needs a 16 kHz mono WAV with speech
build/Dito.app/Contents/MacOS/Dito --shots /tmp/screens        # images of each screen (the folder must exist)
```

Neither mode uses the microphone. `--check` tries to reach example.com to confirm the block works.

## Code

- `AppModel.swift`: state, recording, transcription queue and dictation
- `Store.swift`: recording files
- `Whisper.swift`: runs `whisper-cli`
- `Offline.swift`: network block
- `System.swift`: global shortcuts and pasting
- `FloatingPanel.swift`: tab below the notch
- `StatusIcon.swift`: animated menu bar icon
- `Estimate.swift`: transcription progress
- `Views.swift`: interface
- `main.swift`: menu bar and test modes

## Credits

Dito's transcription is possible thanks to these projects, all under the MIT license:

- [Whisper](https://github.com/openai/whisper), by OpenAI: the speech models
- [whisper.cpp](https://github.com/ggml-org/whisper.cpp), by Georgi Gerganov and contributors: runs the models on the Mac
- [Silero VAD](https://github.com/snakers4/silero-vad), by the Silero team: finds the speech in the audio

## License

Copyright (c) 2026 Felipe Würch. Dito is free software under the [GNU General Public License v3.0](LICENSE): you can use, change and share it, but if you distribute a modified version, its source code must stay open under the same license. It comes with no warranty.
