#!/bin/zsh
# Prepares a release in dist/: the finished app and an installer that only accepts that exact file.
#   ./release.sh            builds and prepares
#   ./release.sh publish    also creates the release on GitHub, with a copy of the automatic models
# The version comes from Info.plist.
set -euo pipefail
cd "${0:A:h}"
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
if [ "${1:-}" = publish ]; then
  [ -z "$(git status --porcelain)" ] || { echo "Commit your changes first." >&2; exit 1; }
  git fetch -q origin main
  [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "Push your changes first." >&2; exit 1; }
fi

./build.sh; ./engine.sh
if strings -a build/Dito.app/Contents/MacOS/Dito build/tools/whisper-cli | grep -qF "$HOME"; then
  echo "A program has a path from this Mac in it." >&2; exit 1
fi
rm -rf dist; mkdir -p dist/pack
cp -R build/Dito.app build/tools dist/pack/
ditto -c -k --norsrc --noextattr dist/pack dist/Dito.zip; rm -rf dist/pack
sum="$(shasum -a 256 dist/Dito.zip | cut -d' ' -f1)"
sed "s/^version=\"\"; sum=\"\".*/version=\"$version\"; sum=\"$sum\"/" install.sh > dist/install.sh
grep -q "$sum" dist/install.sh; chmod +x dist/install.sh
echo "Ready: dist/ (version $version)"
[ "${1:-}" = publish ] || exit 0

if ! gh release view models >/dev/null 2>&1; then
  copies=()
  while read -r name ram bytes model url; do
    curl -fL --progress-bar -o "dist/ggml-$name.bin" "$url"
    [ "$(shasum -a 256 "dist/ggml-$name.bin" | cut -d' ' -f1)" = "$model" ]
    copies+=("dist/ggml-$name.bin")
  done < <(grep -vE '^\s*(#|$)' models.txt | awk '$2 != "-"')
  gh release create models $copies --prerelease --title "Whisper models" \
    --notes "Copies of the models Dito chooses on its own, used only if the original address stops working."
fi
gh release create "v$version" dist/Dito.zip dist/install.sh --latest --title "Dito $version" --generate-notes
