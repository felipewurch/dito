#!/bin/zsh
# Builds build/tools: the Whisper engine, from fixed sources, and what goes with it.
# The result is a single program that only needs macOS 14 or later.
set -euo pipefail
cd "${0:A:h}"
commit=96ec4d9823e9d0211944172da35f9f29134af990 # whisper.cpp 1.9.6
out=build/tools; stamp="$commit $(shasum -a 256 < engine.sh)"
work="$PWD/.build/engine"; mkdir -p "$work" "$out"

get() { # file, SHA-256, address
  [ "$(shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1)" = "$2" ] && return
  curl -fsSL --retry 5 -o "$1" "$3"
  [ "$(shasum -a 256 "$1" | cut -d' ' -f1)" = "$2" ] || { rm -f "$1"; echo "Unexpected content: $3" >&2; exit 1; }
}

if [ "$(cat "$work/stamp" 2>/dev/null)" != "$stamp" ]; then
  get "$work/cmake.tgz" 55d0cc30ab949dfa074a84cce5b90b45554ed035e032cd6470bc8dae09e86778 \
    https://github.com/Kitware/CMake/releases/download/v4.5.2/cmake-4.5.2-macos-universal.tar.gz &
  a=$!
  get "$work/whisper.tgz" 4d46e659151f31535b3947e322a58b0c604d3cbe93dfb284294e989a19d25ad7 \
    https://github.com/ggml-org/whisper.cpp/archive/$commit.tar.gz &
  b=$!
  get "$work/ggml-silero-v5.1.2.bin" 29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf \
    https://huggingface.co/ggml-org/whisper-vad/resolve/9ffd54a1e1ee413ddf265af9913beaf518d1639b/ggml-silero-v5.1.2.bin &
  c=$!
  wait $a; wait $b; wait $c
  rm -rf "$work"/{cmake,src,out}; mkdir "$work"/{cmake,src}
  tar xzf "$work/cmake.tgz" -C "$work/cmake" --strip-components 1
  tar xzf "$work/whisper.tgz" -C "$work/src" --strip-components 1
  cmake="$work/cmake/CMake.app/Contents/bin/cmake"; map="-ffile-prefix-map=$work/src=whisper.cpp"
  "$cmake" -S "$work/src" -B "$work/out" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
    -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_CCACHE=OFF \
    -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
    -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF -DWHISPER_SDL2=OFF \
    -DCMAKE_C_FLAGS="$map" -DCMAKE_CXX_FLAGS="$map" -DCMAKE_ASM_FLAGS="$map"
  "$cmake" --build "$work/out" --target whisper-cli -j "$(sysctl -n hw.ncpu)"
  strip -x "$work/out/bin/whisper-cli"
  codesign --force --sign - "$work/out/bin/whisper-cli"
  # Nothing outside macOS: it has to run on a Mac with nothing else installed.
  if otool -L "$work/out/bin/whisper-cli" | tail -n +2 | grep -vE '^\s(/usr/lib/|/System/)'; then
    echo "The engine depends on something that isn't part of macOS." >&2; exit 1
  fi
  echo "$stamp" > "$work/stamp"
fi

cp "$work/out/bin/whisper-cli" "$work/ggml-silero-v5.1.2.bin" dito models.txt "$out/"
cp "$work/src/samples/jfk.wav" "$out/sample.wav"
cp LICENSE "$out/LICENSE"; cp licenses.txt "$out/"
chmod +x "$out/dito" "$out/whisper-cli"

helper="$out/Dito Downloader.app"; mkdir -p "$helper/Contents/MacOS"
clang -O2 -Wall -Werror -arch arm64 -mmacosx-version-min=14.0 -o "$helper/Contents/MacOS/downloader" downloader.c
cat > "$helper/Contents/Info.plist" <<END
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.dito.downloader</string>
<key>CFBundleName</key><string>Dito Downloader</string>
<key>CFBundleExecutable</key><string>downloader</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
END
codesign --force --sign - "$helper"
echo "Done: $PWD/$out"
