#!/bin/bash
# Run only when ready to submit the final build to Apple's notary service.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${BOOMERANG_SIGNING_IDENTITY:?Set to your Developer ID Application certificate name}"
: "${BOOMERANG_NOTARY_PROFILE:?Set to a notarytool Keychain profile configured on this Mac}"
case "$BOOMERANG_SIGNING_IDENTITY" in
  'Developer ID Application:'*) ;;
  *) echo 'A Developer ID Application certificate is required.' >&2; exit 1 ;;
esac
bash scripts/bundle.sh --universal
build_root="${BOOMERANG_BUILD_ROOT:-${TMPDIR:-/tmp}/BoomerangBuild}"
app="$build_root/Boomerang.app"
codesign --force --timestamp --options runtime --entitlements scripts/Boomerang.entitlements --sign "$BOOMERANG_SIGNING_IDENTITY" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
mkdir -p dist
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' scripts/Info.plist)
archive="dist/Boomerang-$version-notary.zip"
ditto -c -k --keepParent "$app" "$archive"
xcrun notarytool submit "$archive" --keychain-profile "$BOOMERANG_NOTARY_PROFILE" --wait --output-format json > dist/notarization.json
python3 - <<'PY'
import json
with open('dist/notarization.json') as f: report=json.load(f)
if report.get('status') != 'Accepted':
    raise SystemExit('Notarization was not accepted. Inspect dist/notarization.json and the Apple notary log.')
PY
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
release_dir=$(mktemp -d)
trap 'rm -rf "$release_dir"' EXIT
ditto "$app" "$release_dir/Boomerang.app"
ln -s /Applications "$release_dir/Applications"
dmg="dist/Boomerang-$version.dmg"
hdiutil create -ov -volname Boomerang -srcfolder "$release_dir" -format UDZO "$dmg"
codesign --timestamp --sign "$BOOMERANG_SIGNING_IDENTITY" "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile "$BOOMERANG_NOTARY_PROFILE" --wait --output-format json > dist/dmg-notarization.json
python3 - <<'PY'
import json
with open('dist/dmg-notarization.json') as f: report=json.load(f)
if report.get('status') != 'Accepted': raise SystemExit('DMG notarization was not accepted.')
PY
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
shasum -a 256 "$dmg"
echo "Release ready: $dmg"
