#!/bin/bash
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
    echo "Usage: macos/package.sh /path/to/model-directory /path/to/output.pkg [/path/to/app.zip]" >&2
    exit 64
fi
models="$1"
package="$2"
app_archive="${3:-}"
notary_profile="${DIKTOVKA_NOTARY_PROFILE:-}"
if [ -n "$app_archive" ] && [ -z "$notary_profile" ]; then
    echo "Set DIKTOVKA_NOTARY_PROFILE to export a notarized app archive." >&2
    exit 64
fi
if [ -n "$notary_profile" ] && { [ -z "${DIKTOVKA_APP_SIGN_IDENTITY:-}" ] || [ -z "${DIKTOVKA_INSTALLER_SIGN_IDENTITY:-}" ]; }; then
    echo "Notarization requires Developer ID application and installer signing identities." >&2
    exit 64
fi
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT

notarize() {
    local archive="$1"
    xcrun notarytool submit "$archive" --keychain-profile "$notary_profile" --wait \
        --timeout 8m --output-format json > "$stage/notarization.json"
    cat "$stage/notarization.json"
    test "$(plutil -extract status raw "$stage/notarization.json")" = Accepted
}

# Sign after combining the two executables, so the final bundle is sealed once.
DIKTOVKA_APP_SIGN_IDENTITY= DIKTOVKA_ARCH=arm64 "$here/build.sh" "$models" "$stage/arm64"
DIKTOVKA_APP_SIGN_IDENTITY= DIKTOVKA_ARCH=x86_64 "$here/build.sh" "$models" "$stage/intel"
mkdir -p "$stage/root"
app="$stage/root/Diktovka.app"
ditto "$stage/arm64/Diktovka.app" "$app"
lipo -create "$stage/arm64/Diktovka.app/Contents/MacOS/Diktovka" \
    "$stage/intel/Diktovka.app/Contents/MacOS/Diktovka" -output "$stage/Diktovka"
mv "$stage/Diktovka" "$app/Contents/MacOS/Diktovka"
if [ -n "${DIKTOVKA_APP_SIGN_IDENTITY:-}" ]; then
    codesign --force --options runtime --timestamp --entitlements "$here/Diktovka.entitlements" \
        --sign "$DIKTOVKA_APP_SIGN_IDENTITY" "$app"
else
    codesign --force --sign - "$app"
fi
codesign --verify --strict --all-architectures "$app"

pkgbuild --analyze --root "$stage/root" "$stage/components.plist"
plutil -replace '0.BundleIsRelocatable' -bool NO "$stage/components.plist"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
pkgbuild --root "$stage/root" --component-plist "$stage/components.plist" \
    --identifier local.tinyasr.diktovka.installer --version "$version" \
    --install-location /Applications "$stage/DiktovkaPayload.pkg"
cat > "$stage/Distribution.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<installer-gui-script minSpecVersion="2">
  <title>Diktovka $version</title>
  <options customize="never" require-scripts="false" hostArchitectures="arm64,x86_64"/>
  <allowed-os-versions><os-version min="13.0"/></allowed-os-versions>
  <choices-outline><line choice="diktovka"/></choices-outline>
  <choice id="diktovka" visible="false">
    <pkg-ref id="local.tinyasr.diktovka.installer"/>
  </choice>
  <pkg-ref id="local.tinyasr.diktovka.installer" version="$version">DiktovkaPayload.pkg</pkg-ref>
</installer-gui-script>
XML
if [ -n "${DIKTOVKA_INSTALLER_SIGN_IDENTITY:-}" ]; then
    productbuild --sign "$DIKTOVKA_INSTALLER_SIGN_IDENTITY" --distribution "$stage/Distribution.xml" \
        --package-path "$stage" "$package"
else
    productbuild --distribution "$stage/Distribution.xml" --package-path "$stage" "$package"
fi


if [ -n "$notary_profile" ]; then
    notarize "$package"
    xcrun stapler staple "$package"
    xcrun stapler validate "$package"
fi
if [ -n "$app_archive" ]; then
    # Apple also issues a ticket for the signed app inside the notarized installer.
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    ditto -c -k --sequesterRsrc --keepParent "$app" "$app_archive"
fi
