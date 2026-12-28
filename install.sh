#!/bin/zsh
# Installs or updates Dito. Safe to run again: it only replaces what changed.
#   From a release, it downloads the finished app.   From the source folder, it builds it.
#   DITO_FROM=/folder ./install.sh    takes the files from a folder instead of the internet.
set -euo pipefail
version=""; sum="" # filled in by release.sh

stop() { echo "$1" >&2; exit 1; }

main() { # everything in a function, so an interrupted download never runs half of it
  [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] || stop "Dito needs a Mac with Apple silicon (M1 or later)."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || stop "Dito needs macOS 14 or later."
  [ "$(id -u)" != 0 ] || stop "Run this without sudo."

  local new
  if [ -n "$version" ]; then
    local from="${DITO_FROM:-https://github.com/felipewurch/dito/releases/download/v$version}"
    [[ "$from" == /* ]] && from="file://${from// /%20}"
    tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
    echo "Downloading Dito $version..."
    curl -fsSL --retry 5 -o "$tmp/Dito.zip" "$from/Dito.zip" || stop "Couldn't download Dito. Check your connection and try again."
    [ "$(shasum -a 256 "$tmp/Dito.zip" | cut -d' ' -f1)" = "$sum" ] || stop "The download is corrupted. Run it again."
    ditto -x -k "$tmp/Dito.zip" "$tmp/new"; new="$tmp/new"
  else
    [ -f "${script:h}/build.sh" ] || stop "Run install.sh from the Dito source folder."
    cd "${script:h}"
    xcrun --find swift >/dev/null 2>&1 || stop "Building needs Apple's command line tools: xcode-select --install"
    echo "Building..."
    local log="$(mktemp)"
    { ./build.sh && ./engine.sh; } > "$log" 2>&1 || { tail -30 "$log" >&2; stop "The build failed. Full log: $log"; }
    rm -f "$log"; new="$PWD/build"
  fi
  "$new/tools/dito" setup "$new"
}

script="${0:A}"
main "$@"
