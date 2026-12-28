@README.md

## When someone asks you to install or update Dito

- Clone to a permanent folder (suggest `~/dito`), not a temporary one: updates run from there. If it's already cloned, run `git pull --ff-only` instead.
- Run `./install.sh`. The first run downloads about 575 MB, so allow several minutes. If it stops, it says what's missing. Ask before installing Homebrew or Apple's command line tools.
- Don't work around macOS permissions. Tell the person to allow Microphone when asked, and to turn on Dito in System Settings > Privacy & Security > Accessibility.
- To check it works, have them click in a text field, press Control + Option + D, speak, and press it again.
- To change the model, run `./model.sh <name>` and have them pick it in Dito's gear menu. Don't reinstall the app for this.
- To uninstall, quit Dito and move `/Applications/Dito.app` to the Trash. Recordings are in `~/Library/Application Support/Dito`: ask before removing them.

## When changing the code

- Changing a model or the engine must never change the app: macOS ties permissions to the exact build.
- Never add network access. Keep `Offline.lock()` first at launch.
