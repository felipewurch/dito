#!/bin/zsh
# Builds and assembles build/Dito.app
set -e
cd "${0:A:h}"
swift build -c release
app=build/Dito.app
rm -rf build; mkdir -p $app/Contents/MacOS $app/Contents/Resources build/icon.iconset
cp .build/release/Dito $app/Contents/MacOS/
strip -x $app/Contents/MacOS/Dito
cp Info.plist $app/Contents/
swift icon.swift build/icon.iconset
iconutil -c icns build/icon.iconset -o $app/Contents/Resources/AppIcon.icns
codesign --force --sign - $app
codesign --verify --strict $app
echo "Done: $PWD/$app"
