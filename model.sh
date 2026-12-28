#!/bin/zsh
# Downloads a Whisper model for Dito. Doesn't touch the app, so its permissions stay.
#   ./model.sh          lists the installed models
#   ./model.sh small    downloads ggml-small.bin
# Names: https://huggingface.co/ggerganov/whisper.cpp/tree/main
set -euo pipefail
dir="$HOME/Library/Application Support/Dito/Models"; mkdir -p "$dir"
if (( $# == 0 )); then ls -lh "$dir" | awk 'NR > 1 {print $5, $NF}'; exit; fi
name="${${1#ggml-}%.bin}"; repo="${2:-ggerganov/whisper.cpp}"; sum="${3:-}"
[[ "$name" =~ '^[A-Za-z0-9._-]+$' ]] || { echo "Invalid model name: $1" >&2; exit 2; }
file="ggml-$name.bin"; url="https://huggingface.co/$repo"
[ -n "$sum" ] || sum="$(curl -fsSL "$url/raw/main/$file" | awk -F: '/^oid sha256:/ {print $2}')" || true
[ -n "$sum" ] || { echo "Model not found: $name" >&2; exit 1; }
ok() { [ -f "$1" ] && [ "$(shasum -a 256 < "$1" | cut -d' ' -f1)" = "$sum" ]; }
if ok "$dir/$file"; then echo "Model ready: $name"; exit; fi
echo "Downloading $name..."
curl -fL --progress-bar --retry 5 -C - -o "$dir/$file.part" "$url/resolve/main/$file"
ok "$dir/$file.part" || { rm -f "$dir/$file.part"; echo "The download is corrupted. Run it again." >&2; exit 1; }
mv -f "$dir/$file.part" "$dir/$file"
echo "Model ready: $name"
