#!/bin/bash
# Internal build step. Extract only reviewed files from the exact local archives.
set -euo pipefail
cache="$1"
work="$2"
contents="$3"
runtime=sherpa-onnx-v1.12.20-osx-universal2-shared
model=kokoro-multi-lang-v1_0

verify() {
  if [[ ! -f "$1" || -L "$1" ]] || [[ "$(shasum -a 256 < "$1")" != "$2  -" ]]; then
    echo "Missing or incompatible file: $1. See docs/kokoro.md." >&2
    exit 1
  fi
}
verify "$cache/runtime-1.12.20.tar.bz2" ee78b87028e42e461cd828ce4a4fdcaed602b659a811cd104c4219aecf0a0290

mkdir -p "$contents/Frameworks"
tar -xjf "$cache/runtime-1.12.20.tar.bz2" -C "$work" "$runtime/include" "$runtime/lib"
cp "$work/$runtime/include/sherpa-onnx/c-api/c-api.h" "$work/c-api.h"
verify "$work/c-api.h" b575df36a35db0b384a708b05df968846af8c215ae5e9f3b76d35f31620d0ea3
for library in libonnxruntime.1.17.1.dylib libsherpa-onnx-c-api.dylib; do
  file="$contents/Frameworks/$library"
  xcrun lipo "$work/$runtime/lib/$library" -thin arm64 -output "$file"
  codesign --force --sign - --timestamp=none "$file"
done
if [[ "$4" == runtime ]]; then exit 0; fi
verify "$cache/kokoro.tar.bz2" 60703707bc05ccd48d60e1eb723f38b07d6e474795a0b6a588d7220400e0f7a4
mkdir -p "$contents/Resources/Kokoro"
tar -xjf "$cache/kokoro.tar.bz2" -C "$contents/Resources/Kokoro" --strip-components 1 \
  "$model/voices.bin" "$model/model.onnx" "$model/tokens.txt" "$model/lexicon-us-en.txt" \
  "$model/espeak-ng-data" "$model/LICENSE" "$model/README.md"
