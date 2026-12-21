#!/bin/bash
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
if [ "$#" -ne 2 ]; then
    echo "Usage: windows/build.sh /path/to/model-directory /path/to/output.exe" >&2
    exit 64
fi
models="$(cd "$1" && pwd)"
destination="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/models"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target/windows}"

unpack() {
    local file="$1"
    local expected="$2"
    if [ "$(git hash-object "$models/$file.gz")" != "$expected" ]; then
        echo "TinyASR model differs from the pinned upstream revision: $file.gz" >&2
        exit 1
    fi
    gzip -dc "$models/$file.gz" > "$stage/models/$file"
}
unpack uz.tzf c401f86636f691edb358866ac1deafed68cc812f
unpack en-ru-uk.tzf b3c9fc7d8f0270eaeae847dfb85d43e81450308f
unpack silero_vad.onnx a7c248644718ed29544de783889463a292995045

magick "$root/assets/Diktovka.png" -define icon:auto-resize=256,128,64,48,32,24,16 "$stage/Diktovka.ico"
cp "$here/diktovka.rc" "$stage/diktovka.rc"
(
    cd "$stage"
    "${ZIG:-zig}" rc /fo diktovka.res diktovka.rc
)

cargo build --offline --release --target x86_64-pc-windows-gnu --manifest-path "$here/engine/Cargo.toml"
compiler_options=(-target x86_64-windows-gnu -std=c11 -Wall -Wextra -Werror -O2 -Wl,--subsystem,windows)
installer_options=("-DAPP_DIR=$stage" "-DOUTPUT=$stage/Diktovka-Setup.exe")
winsparkle="${DIKTOVKA_WINSPARKLE_DIR:-}"
if [ -n "$winsparkle" ]; then
    source "$root/release/update-channel.sh"
    printf '#define DIKTOVKA_UPDATE_FEED "%s"\n#define DIKTOVKA_UPDATE_KEY "%s"\n' \
        "$windows_appcast" "$windows_update_key" > "$stage/update-channel.h"
    compiler_options+=(-DDIKTOVKA_UPDATES -I "$winsparkle/include" -I "$stage"
        "$winsparkle/x64/Release/WinSparkle.lib")
    installer_options+=(-DDIKTOVKA_UPDATES)
    cp "$winsparkle/x64/Release/WinSparkle.dll" "$stage/"
    cp "$winsparkle/COPYING" "$stage/LICENSE-WinSparkle.txt"
    cp "$winsparkle/COPYING.expat" "$stage/LICENSE-WinSparkle-Expat.txt"
fi
"${ZIG:-zig}" cc "${compiler_options[@]}" \
    "$here/diktovka.c" "$stage/diktovka.res" "$CARGO_TARGET_DIR/x86_64-pc-windows-gnu/release/libdiktovka_windows_engine.a" \
    -lwinmm -lshell32 -luser32 -ladvapi32 -lws2_32 -luserenv -lbcrypt -lntdll -ldbghelp -lapi-ms-win-core-synch-l1-2-0 -lkernel32 -lunwind \
    -o "$stage/Diktovka.exe"
cp "$root/LICENSE" "$stage/LICENSE-TinyASR.txt"
makensis -WX -V3 "${installer_options[@]}" "$here/installer.nsi"
mv "$stage/Diktovka-Setup.exe" "$destination"
