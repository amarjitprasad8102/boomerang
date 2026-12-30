#!/bin/bash
# Package the approved Boomerang artwork; no API call is made.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p scripts/AppIcon.iconset chrome-extension/icons
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" docs/boomerang-icon.png --out "scripts/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
    doubled=$((size * 2))
    sips -z "$doubled" "$doubled" docs/boomerang-icon.png --out "scripts/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns scripts/AppIcon.iconset -o scripts/AppIcon.icns
for size in 16 32 48 128; do
    sips -z "$size" "$size" docs/boomerang-icon.png --out "chrome-extension/icons/$size.png" >/dev/null
done
