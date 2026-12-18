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

export MACOSX_DEPLOYMENT_TARGET=13.0
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target}"
cargo build --release --offline --features c-api --manifest-path "$root/Cargo.toml"
mkdir -p "$contents/MacOS" "$contents/Resources" "$CARGO_TARGET_DIR/swift-cache"

xcrun swiftc -O -target "$(uname -m)-apple-macosx13.0" \
    -module-cache-path "$CARGO_TARGET_DIR/swift-cache" \
    -import-objc-header "$here/Diktovka-Bridging.h" \
    "$here/"*.swift "$CARGO_TARGET_DIR/release/libtinyasr.a" -lz \
    -o "$contents/MacOS/Diktovka"

cp "$here/Info.plist" "$contents/Info.plist"
cp "$root/LICENSE" "$contents/Resources/LICENSE-TinyASR.txt"
cp "$models/uz.tzf.gz" "$models/en-ru-uk.tzf.gz" "$models/silero_vad.onnx.gz" "$contents/Resources/"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
mv "$bundle" "$app"
