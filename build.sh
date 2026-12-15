#!/bin/bash
set -e
cd "$(dirname "$0")"
app="${BUILD_DIR:-build}/雪莲.app"
contents="$app/Contents"
res="$contents/Resources"
mkdir -p "$contents/MacOS" "$res"
cp Info.plist "$contents/"
cp LICENSE "$res/LICENSE.txt"
cp DiscLabel.png "$res/"
if [ ! -f "$res/SnowLotus.icns" ] || [ ! -f "$res/Flower.png" ] || [ SnowLotus.png -nt "$res/SnowLotus.icns" ]; then
  temp=$(mktemp -d)
  icons="$temp/SnowLotus.iconset"
  mkdir -p "$icons"
  for n in 16 32 128 256 512; do
    sips -z "$n" "$n" SnowLotus.png --out "$icons/icon_${n}x${n}.png" >/dev/null
    sips -z "$((2*n))" "$((2*n))" SnowLotus.png --out "$icons/icon_${n}x${n}@2x.png" >/dev/null
  done
  iconutil -c icns "$icons" -o "$res/SnowLotus.icns"
  cp "$icons/icon_256x256.png" "$res/Flower.png"
  for f in "$icons"/*.png; do unlink "$f"; done
  rmdir "$icons" "$temp"
fi
swiftc -target arm64-apple-macosx14.0 -swift-version 5 -parse-as-library "${@}" Disc.swift Player.swift Interface.swift Features.swift Audio.swift Panels.swift -o "$contents/MacOS/SnowLotus"
codesign --force --sign - "$app"
