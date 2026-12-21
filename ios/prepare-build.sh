#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
models="${DIKTOVKA_MODELS_DIR:-$root/models}"
export PATH="$HOME/.cargo/bin:$PATH"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PROJECT_TEMP_DIR/tinyasr}"

verify_model() {
    local path="$models/$1"
    if [ ! -f "$path" ] || [ "$(git hash-object "$path")" != "$2" ]; then
        echo "error: TinyASR modeli topilmadi yoki mos kelmaydi: $path" >&2
        exit 1
    fi
}
verify_model uz.tzf.gz c401f86636f691edb358866ac1deafed68cc812f
verify_model en-ru-uk.tzf.gz b3c9fc7d8f0270eaeae847dfb85d43e81450308f
verify_model silero_vad.onnx.gz a7c248644718ed29544de783889463a292995045

libraries=()
for architecture in $ARCHS; do
    case "$PLATFORM_NAME/$architecture" in
        iphoneos/arm64) target=aarch64-apple-ios ;;
        iphonesimulator/arm64) target=aarch64-apple-ios-sim ;;
        iphonesimulator/x86_64) target=x86_64-apple-ios ;;
        *) echo "error: Unsupported iOS platform and architecture: $PLATFORM_NAME/$architecture" >&2; exit 1 ;;
    esac
    cargo build --release --offline --features c-api --target "$target" --manifest-path "$root/Cargo.toml"
    libraries+=("$CARGO_TARGET_DIR/$target/release/libtinyasr.a")
done

mkdir -p "$DERIVED_FILE_DIR"
if [ "${#libraries[@]}" -eq 1 ]; then
    cp "${libraries[0]}" "$DERIVED_FILE_DIR/libtinyasr.a"
else
    xcrun lipo -create "${libraries[@]}" -output "$DERIVED_FILE_DIR/libtinyasr.a"
fi

resources="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
mkdir -p "$resources"
cp "$models/uz.tzf.gz" "$models/en-ru-uk.tzf.gz" "$models/silero_vad.onnx.gz" "$resources/"
cp "$root/LICENSE" "$resources/LICENSE-TinyASR.txt"
