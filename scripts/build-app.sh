#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
configuration="${1:-debug}"
if [[ "$configuration" != debug && "$configuration" != release ]]; then
    print -u2 "Usage: scripts/build-app.sh [debug|release]"
    exit 1
fi
swift build -c "$configuration"
binary_path="$(swift build -c "$configuration" --show-bin-path)"
app="$PWD/dist/CutRoom.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary_path/CutRoom" "$app/Contents/MacOS/CutRoom.next"
mv -f "$app/Contents/MacOS/CutRoom.next" "$app/Contents/MacOS/CutRoom"
cp Resources/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
print "Built $app"