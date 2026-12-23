#!/bin/bash
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
if [ "$#" -ne 2 ]; then
    echo "Usage: macos/build.sh /path/to/model-directory /path/to/output-directory" >&2
    exit 64
fi
models="$(cd "$1" && pwd)"
mkdir -p "$2"
destination="$(cd "$2" && pwd)"
app="$destination/Diktovka.app"
if [ -e "$app" ] || [ -L "$app" ]; then
    echo "Build destination already contains Diktovka.app: $destination" >&2
    exit 73
fi
stage="$(mktemp -d "$destination/.diktovka.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Diktovka.app"
contents="$bundle/Contents"

verify_model() {
    local name="$1"
    local expected="$2"
    if [ "$(git hash-object "$models/$name")" != "$expected" ]; then
        echo "TinyASR model differs from the pinned upstream revision: $name" >&2
        exit 1
    fi
}
verify_model uz.tzf.gz c401f86636f691edb358866ac1deafed68cc812f
verify_model en-ru-uk.tzf.gz b3c9fc7d8f0270eaeae847dfb85d43e81450308f
verify_model silero_vad.onnx.gz a7c248644718ed29544de783889463a292995045

tts="${DIKTOVKA_TTS_DIR:-}"
minimum_macos=13.0
if [ -n "$tts" ]; then
    minimum_macos=13.4
fi
export MACOSX_DEPLOYMENT_TARGET="$minimum_macos"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target}"
architecture="${DIKTOVKA_ARCH:-$(uname -m)}"
case "$architecture" in
    arm64) target=aarch64-apple-darwin ;;
    x86_64) target=x86_64-apple-darwin ;;
    *) echo "Unsupported Mac architecture: $architecture" >&2; exit 64 ;;
esac
cargo build --release --offline --features c-api --target "$target" --manifest-path "$root/Cargo.toml"
mkdir -p "$contents/MacOS" "$contents/Resources" "$CARGO_TARGET_DIR/swift-cache"

swift_options=(-O -target "$architecture-apple-macosx$minimum_macos")
sparkle="${DIKTOVKA_SPARKLE_DIR:-}"
if [ -n "$sparkle" ]; then
    swift_options+=(-D DIKTOVKA_UPDATES -F "$sparkle" -framework Sparkle
        -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
    mkdir -p "$contents/Frameworks"
    ditto "$sparkle/Sparkle.framework" "$contents/Frameworks/Sparkle.framework"
    cp "$sparkle/LICENSE" "$contents/Resources/LICENSE-Sparkle.txt"
fi
if [ -n "$tts" ]; then
    runtime="$tts/runtime"
    library="$runtime/lib/libonnxruntime.1.23.2.dylib"
    mkdir -p "$contents/Frameworks" "$contents/Resources/UzbekSpeech"
    cp "$library" "$contents/Frameworks/"
    cp "$runtime/LICENSE" "$contents/Resources/UzbekSpeech/LICENSE-ONNX-Runtime.txt"
    cp "$runtime/ThirdPartyNotices.txt" "$contents/Resources/UzbekSpeech/"
    cp "$tts/model/LICENSE" "$contents/Resources/UzbekSpeech/LICENSE-OvozAI.txt"
    cp "$tts/model/uz-frontend.mjs" "$tts/model/ovoz-tts-v1.onnx" "$contents/Resources/UzbekSpeech/"
    xcrun clang -arch "$architecture" -O2 -I "$runtime/include" \
        -c "$here/UzbekTTS.c" -o "$stage/uzbek-tts.o"
    swift_options+=(-D DIKTOVKA_TTS -framework JavaScriptCore "$library" "$stage/uzbek-tts.o")
    if [ -z "$sparkle" ]; then
        swift_options+=(-Xlinker -rpath -Xlinker @executable_path/../Frameworks)
    fi
fi
xcrun swiftc "${swift_options[@]}" \
    -module-cache-path "$CARGO_TARGET_DIR/swift-cache" \
    -import-objc-header "$here/Diktovka-Bridging.h" \
    "$here/"*.swift "$CARGO_TARGET_DIR/$target/release/libtinyasr.a" -lz \
    -o "$contents/MacOS/Diktovka"

iconset="$stage/Diktovka.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$root/assets/Diktovka.png" \
        --out "$iconset/icon_${size}x${size}.png" >/dev/null
    retina=$((size * 2))
    sips -z "$retina" "$retina" "$root/assets/Diktovka.png" \
        --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$contents/Resources/Diktovka.icns"

plist="$contents/Info.plist"
cp "$here/Info.plist" "$plist"
plutil -replace LSMinimumSystemVersion -string "$minimum_macos" "$plist"
if [ -n "$sparkle" ]; then
    source "$root/release/update-channel.sh"
    plutil -insert SUFeedURL -string "$macos_appcast" "$plist"
    plutil -insert SUPublicEDKey -string "$macos_update_key" "$plist"
    plutil -insert SUEnableAutomaticChecks -bool YES "$plist"
    plutil -insert SUAllowsAutomaticUpdates -bool NO "$plist"
    plutil -insert SUAllowsPackageUpdates -bool NO "$plist"
    plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$plist"
fi
cp "$root/LICENSE" "$contents/Resources/LICENSE-TinyASR.txt"
cp "$models/uz.tzf.gz" "$models/en-ru-uk.tzf.gz" "$models/silero_vad.onnx.gz" "$contents/Resources/"
bash "$here/sign-app.sh" "$bundle"
mv "$bundle" "$app"
