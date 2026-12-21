#!/bin/bash
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
app="$1"
identity="${DIKTOVKA_APP_SIGN_IDENTITY:-}"
framework="$app/Contents/Frameworks/Sparkle.framework"

if [ -n "$identity" ]; then
    signing=(--force --options runtime --timestamp --sign "$identity")
    if [ -d "$framework" ]; then
        version="$framework/Versions/B"
        for service in "$version"/XPCServices/*.xpc; do
            codesign "${signing[@]}" --preserve-metadata=entitlements "$service"
        done
        codesign "${signing[@]}" "$version/Autoupdate"
        codesign "${signing[@]}" "$version/Updater.app"
        codesign "${signing[@]}" "$framework"
    fi
    codesign "${signing[@]}" --entitlements "$here/Diktovka.entitlements" "$app"
else
    codesign --force --sign - "$app"
fi

codesign --verify --deep --strict --all-architectures "$app"
