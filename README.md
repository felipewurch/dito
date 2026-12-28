# Dito

macOS menu bar app that records audio and transcribes it locally with Whisper (Portuguese and English).

| Mode | Shortcut | What it does |
|---|---|---|
| Record and transcribe | ⌃⌥R | Transcribes when you stop |
| Speak and paste | ⌃⌥D | Transcribes and pastes into the focused field |
| Record and save | ⌃⌥G | Saves the audio to transcribe later |

## Privacy

Dito runs entirely on this Mac. At launch it asks macOS to block network access for itself and for everything it runs, including Whisper (`Offline.swift`). The kernel enforces the block, and Dito won't open if it can't be applied. Only setup uses the internet, to install `whisper-cpp` and download the models.

Recordings and text are stored unencrypted in `~/Library/Application Support/Dito/Gravacoes`. Text you copy or paste goes through the system clipboard, where other apps can read it.

## Requirements

- `brew install whisper-cpp` (the app calls `whisper-cli`)
- Models in `../whisper/models`, copied into the app by `build.sh`

## Build and test

```sh
./build.sh                                                     # creates build/Dito.app
build/Dito.app/Contents/MacOS/Dito --check audio.wav /tmp/out  # tests; needs a 16 kHz mono WAV with speech
build/Dito.app/Contents/MacOS/Dito --shots /tmp/screens        # images of each screen (the folder must exist)
```

Neither mode uses the microphone. `--check` tries to reach example.com to confirm the block works.

## Install

Quit Dito (with no recording in progress) and copy `build/Dito.app` to `/Applications`.
The signature is ad hoc: with each new version, macOS asks for Microphone and Accessibility again.
If the Accessibility switch looks on but pasting fails, run
`tccutil reset Accessibility local.dito` and allow it again.

## Code

- `AppModel.swift`: state, recording, transcription queue and dictation
- `Store.swift`: recording files
- `Whisper.swift`: runs `whisper-cli`
- `Offline.swift`: network block
- `System.swift`: global shortcuts and pasting
- `FloatingPanel.swift`: widget window
- `Views.swift`: interface
- `main.swift`: menu bar and test modes
