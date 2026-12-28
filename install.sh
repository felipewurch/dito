#!/bin/zsh
# Installs or updates Dito. Safe to run again: it only replaces the app when something changed.
set -euo pipefail
cd "${0:A:h}"
stop() { echo "$1" >&2; exit 1; }

[ "$(uname -s)-$(uname -m)" = "Darwin-arm64" ] || stop "Dito needs a Mac with Apple silicon."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || stop "Dito needs macOS 14 or later."
xcrun --find swift >/dev/null 2>&1 || stop "Install Apple's command line tools first: xcode-select --install"
if [ ! -x /opt/homebrew/bin/whisper-cli ]; then
  [ -x /opt/homebrew/bin/brew ] || stop "Install Homebrew first: https://brew.sh"
  /opt/homebrew/bin/brew install whisper-cpp
fi
./model.sh large-v3-turbo-q5_0 ggerganov/whisper.cpp 394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2
./model.sh silero-v5.1.2 ggml-org/whisper-vad 29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf

echo "Building..."
log="$(mktemp)"; ./build.sh > "$log" 2>&1 || { tail -30 "$log" >&2; stop "The build failed."; }
rm -f "$log"

dest="${DITO_DEST:-/Applications}"; app="$dest/Dito.app"; new=build/Dito.app
id() { codesign -dvvv "$1" 2>&1 | awk -F= '/^CDHash=/ {print $2}'; }
if [ -d "$app" ] && [ "$(id "$app")" = "$(id $new)" ]; then
  echo "Dito is already up to date. Permissions unchanged."
else
  if grep -qsE '"status":"(recording|transcribing)"' "$HOME/Library/Application Support/Dito/Gravacoes/"*.json(N) /dev/null; then
    stop "Dito is recording or transcribing. Try again when it's done."
  fi
  pid="$(pgrep -f "^$app/Contents/MacOS/Dito" || true)"
  if [ -n "$pid" ]; then kill ${=pid}; sleep 1; fi
  # macOS ties permissions to the exact version: clear the old ones so the switches aren't misleading.
  if [ -d "$app" ]; then
    tccutil reset Accessibility local.dito >/dev/null 2>&1 || true
    tccutil reset Microphone local.dito >/dev/null 2>&1 || true
    defaults delete local.dito askedPaste >/dev/null 2>&1 || true
    rm -rf "$app"
  fi
  cp -R $new "$dest/"
  codesign --verify --strict "$app"
  echo "Installed: $app"
  echo "Now allow Microphone and Accessibility when Dito asks."
fi
[ -n "${DITO_DEST:-}" ] || open "$app"
