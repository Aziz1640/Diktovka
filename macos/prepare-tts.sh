#!/bin/bash
set -euo pipefail

if [ "$#" -ne 1 ] || [ -e "$1" ] || [ -L "$1" ]; then
    echo "Usage: macos/prepare-tts.sh /path/to/new-tts-directory" >&2
    exit 64
fi

stage="$(mktemp -d "${1}.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/model" "$stage/runtime"

fetch() {
    local url="$1" file="$2" digest="$3"
    curl --fail --location --silent --show-error --retry 2 "$url" -o "$file"
    if [ "$(shasum -a 256 "$file" | cut -d ' ' -f 1)" != "$digest" ]; then
        echo "Unexpected SHA-256 for $url" >&2
        exit 1
    fi
}

model=https://huggingface.co/ali10x/ovoz-tts-v1/resolve/6db443b3c1984bcdf5a8f026af08c02c19206851
fetch "$model/ovoz-tts-v1.onnx" "$stage/model/ovoz-tts-v1.onnx" 5dda4e4d24a0079c1c0fc4a0800e7ee87bffdfeb1cbb394a75830224f7806574
fetch "$model/uz-frontend.mjs" "$stage/model/uz-frontend.mjs" 3a4138e5e678533ceb5c90320b91356c20c63ae8ffe293f4b190e60cb95ac570
fetch "$model/LICENSE" "$stage/model/LICENSE" cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30

runtime=https://github.com/microsoft/onnxruntime/releases/download/v1.23.2/onnxruntime-osx-universal2-1.23.2.tgz
fetch "$runtime" "$stage/runtime.tgz" 49ae8e3a66ccb18d98ad3fe7f5906b6d7887df8a5edd40f49eb2b14e20885809
tar -xzf "$stage/runtime.tgz" -C "$stage/runtime" --strip-components=2
rm "$stage/runtime.tgz"
mv "$stage" "$1"
