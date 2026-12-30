#!/bin/bash
# Builds a locally signed Boomerang.app and signs it, without installing it.
# With --universal it runs on Intel Macs too, which takes twice as long.
set -euo pipefail
cd "$(dirname "$0")/.."

# Keep the local Mac app and release artifacts connected to the configured portal.
# This file is ignored by Git and contains only the Amplify public client settings.
if [ -f .build/amplify-public.env ]; then
    set -a
    source .build/amplify-public.env
    set +a
fi

# SDK 27's State macro plugin is absent in some Command Line Tools installs.
if [ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]; then
    export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
fi
name="Boomerang Local Signing"
build_root="${BOOMERANG_BUILD_ROOT:-${TMPDIR:-/tmp}/BoomerangBuild}"
app="$build_root/Boomerang.app"
stage_root=$(mktemp -d "${TMPDIR:-/tmp}/Boomerang-sign.XXXXXX")
stage_app="$stage_root/Boomerang.app"
trap 'rm -rf "$stage_root"' EXIT
signing_dir="$PWD/.build/signing"
signing_keychain="$signing_dir/BoomerangSigning.keychain-db"
signing_password_file="$signing_dir/keychain-password"

prepare_signing_identity() {
    mkdir -p "$signing_dir"
    chmod 700 "$signing_dir"
    if [ ! -s "$signing_password_file" ]; then
        umask 077
        openssl rand -hex 32 > "$signing_password_file"
    fi
    chmod 600 "$signing_password_file"
    local password
    password=$(cat "$signing_password_file")

    if [ ! -f "$signing_keychain" ]; then
        security create-keychain -p "$password" "$signing_keychain" >/dev/null
        security set-keychain-settings -lut 21600 "$signing_keychain"
    fi
    security unlock-keychain -p "$password" "$signing_keychain" >/dev/null

    if ! security find-identity -p codesigning -v "$signing_keychain" 2>/dev/null | grep -Fq "$name"; then
        local private_key="$signing_dir/signing-private-key.pem"
        local certificate="$signing_dir/signing-certificate.pem"
        local identity_bundle="$signing_dir/signing-identity.p12"
        openssl req -new -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 \
            -subj "/CN=$name" \
            -addext "basicConstraints=critical,CA:TRUE" \
            -addext "keyUsage=critical,digitalSignature,keyCertSign,cRLSign" \
            -addext "extendedKeyUsage=critical,codeSigning" \
            -keyout "$private_key" -out "$certificate"
        openssl pkcs12 -export -name "$name" -inkey "$private_key" -in "$certificate" \
            -out "$identity_bundle" -passout "pass:$password"
        security import "$identity_bundle" -f pkcs12 -k "$signing_keychain" \
            -P "$password" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
        security add-trusted-cert -r trustRoot -p codeSign -k "$signing_keychain" "$certificate" >/dev/null
        rm -f "$private_key" "$certificate" "$identity_bundle"
    fi

    security set-key-partition-list -S apple-tool:,apple:,codesign: -s \
        -k "$password" "$signing_keychain" >/dev/null
    signing_identity=$(security find-identity -p codesigning -v "$signing_keychain" 2>/dev/null \
        | awk -v name="$name" 'index($0, "\"" name "\"") { print $2; exit }')
    if [ -z "$signing_identity" ]; then
        echo "Could not prepare a usable local code-signing identity." >&2
        return 1
    fi
}

prepare_signing_identity

if [ "${1:-}" = --universal ]; then archs="arm64 x86_64"; else archs=$(uname -m); fi
binaries=()
for arch in $archs; do
    swift build --build-system native -c release --arch "$arch" -Xswiftc -module-cache-path -Xswiftc "$PWD/.build/BoomerangModuleCache"
    binaries+=("$(swift build --build-system native -c release --arch "$arch" -Xswiftc -module-cache-path -Xswiftc "$PWD/.build/BoomerangModuleCache" --show-bin-path)/Boomerang")
done

mkdir -p "$build_root" "$stage_app/Contents/MacOS" "$stage_app/Contents/Resources"
lipo -create "${binaries[@]}" -output "$stage_app/Contents/MacOS/Boomerang"
cp docs/boomerang-cursor.png "$stage_app/Contents/Resources/BoomerangCursor.png"
cp scripts/AppIcon.icns "$stage_app/Contents/Resources/AppIcon.icns"
cp scripts/Info.plist "$stage_app/Contents/Info.plist"
if [ -n "${BOOMERANG_AMPLIFY_BACKEND_URL:-}" ]; then
    /usr/libexec/PlistBuddy -c "Set :AmplifyBackendURL $BOOMERANG_AMPLIFY_BACKEND_URL" "$stage_app/Contents/Info.plist"
fi
if [ -n "${BOOMERANG_AMPLIFY_PUBLISHABLE_KEY:-}" ]; then
    /usr/libexec/PlistBuddy -c "Set :AmplifyPublishableKey $BOOMERANG_AMPLIFY_PUBLISHABLE_KEY" "$stage_app/Contents/Info.plist"
fi
cp scripts/PrivacyInfo.xcprivacy "$stage_app/Contents/Resources/PrivacyInfo.xcprivacy"

strip_bundle_metadata() {
    xattr -cr "$1"
    # File Provider can materialize AppleDouble sidecar files after ditto copies an
    # app into the workspace. They are not resources and must not ship inside .app.
    find "$1" -type f -name '._*' -delete
    # Finder and File Provider can attach these to app bundles inside Documents
    # immediately after xattr -cr. Remove the package-level copies explicitly.
    xattr -d com.apple.FinderInfo "$1" 2>/dev/null || true
    xattr -d 'com.apple.fileprovider.fpfs#P' "$1" 2>/dev/null || true
}
strip_bundle_metadata "$stage_app"
codesign --keychain "$signing_keychain" --force --options runtime --entitlements scripts/Boomerang.entitlements --sign "$signing_identity" "$stage_app"
strip_bundle_metadata "$stage_app"
codesign --verify --strict --verbose=2 "$stage_app"

# The workspace lives in a File Provider folder that may re-add Finder metadata as the
# signature is written. Sign and verify in /tmp, then place the finished bundle here.
rm -rf "$app"
ditto "$stage_app" "$app"
strip_bundle_metadata "$app"
codesign --verify --deep --strict --verbose=2 "$app"
