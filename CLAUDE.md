@README.md

## When someone asks you to install or update Dito

- Run the install line from the README. It needs no clone, no Homebrew and no developer tools. It downloads about 580 MB, so allow several minutes. If it stops, it says why, and running it again continues from there.
- Don't work around macOS permissions. Tell the person to allow Microphone and system audio recording when asked, and to turn on Dito in System Settings > Privacy & Security > Accessibility.
- To check it works, run `~/.local/bin/dito check`. Then have them click in a text field, press Control + Option + D, speak, and press it again.
- To change the model, update or uninstall, use the `dito` command (see the README). Don't reinstall the app to change a model.
- Never delete `~/Library/Application Support/Dito` without asking: the recordings are there.

## When changing the code

- Changing a model or the engine must never change the app: macOS ties permissions to the exact build.
- Never add network access. Keep `Offline.lock()` first at launch.
- Dito never downloads anything itself: Dito Downloader does, without access to the recordings.
- Keep the engine and the models pinned by checksum. A new model goes in `models.txt`, which installed copies read from the `main` branch: the first line that fits a Mac is what people get, so test it before adding it there.
- To release: raise the version in `Info.plist`, commit, push, and run `./release.sh publish`.
