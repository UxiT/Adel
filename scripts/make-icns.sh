#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
SET="$WORK/AppIcon.iconset"
mkdir -p "$SET"

swiftc scripts/make-icon.swift -o "$WORK/make-icon"
for pixels in 16 32 64 128 256 512 1024; do
  "$WORK/make-icon" "$WORK/$pixels.png" "$pixels"
done

for s in 16 32 128 256 512; do
  cp "$WORK/$s.png" "$SET/icon_${s}x${s}.png"
  cp "$WORK/$((s*2)).png" "$SET/icon_${s}x${s}@2x.png"
done
iconutil -c icns "$SET" -o Resources/AppIcon.icns
cp "$WORK/256.png" docs/assets/icon.png
echo "Built Resources/AppIcon.icns and docs/assets/icon.png"
