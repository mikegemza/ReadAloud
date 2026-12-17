#!/bin/bash
# Local builds only. No package manager, network requests or permission changes.
set -euo pipefail
cd "$(dirname "$0")"

usage() {
  echo "Usage: ./build.sh [--universal | --kokoro ARCHIVE_DIRECTORY | --runtime ARCHIVE_DIRECTORY | --timing ARCHIVE_DIRECTORY]" >&2
  exit 2
}

variant=apple
name=ReadAloud
output="build/$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
case "$#" in
  0) ;;
  1)
    [[ "$1" == --universal ]] || usage
    variant=universal
    name=ReadAloud-Universal
    ;;
  2)
    case "$1" in
      --kokoro) variant=kokoro; name=ReadAloud-Kokoro ;;
      --runtime) variant=runtime; name=ReadAloud-Runtime ;;
      --timing) variant=timing; name=LatencyCheck; output=.build ;;
      *) usage ;;
    esac
    ;;
  *) usage ;;
esac

mkdir -p .build/cache "$output"
stage="$(mktemp -d "$PWD/.build/stage.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/$name.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
plutil -lint Resources/Info.plist
cp Resources/Info.plist "$contents/"
cp Resources/ReadAloud.icns LICENSE NOTICE "$contents/Resources/"
flags=(-swift-version 6 -module-cache-path "$PWD/.build/cache" -O -whole-module-optimization)
minimum="$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)"

if [[ "$variant" != apple && "$variant" != universal ]]; then
  [[ "$(uname -m)" == arm64 ]] || { echo "Optional Kokoro builds require Apple silicon." >&2; exit 1; }
  bash Tools/prepare-kokoro.sh "$2" "$stage" "$contents" "$variant"
  flags+=(-D LOCAL_KOKORO -import-objc-header "$stage/c-api.h")
  baseID="$(plutil -extract CFBundleIdentifier raw Resources/Info.plist)"
  plutil -replace CFBundleIdentifier -string "$baseID.$variant" "$contents/Info.plist"
  if [[ "$variant" == runtime ]]; then flags+=(-D LOCAL_MODEL_STORE); fi
fi

sources=(Tests/PickerCheck.swift Tests/DirectCheck.swift)
for file in Sources/*.swift; do
  if [[ "$variant" == timing && "$file" == Sources/App.swift ]]; then continue; fi
  sources+=("$file")
done
if [[ "$variant" == timing ]]; then
  flags+=(-D LATENCY_CHECK)
  sources+=(Tests/LatencyCheck.swift Tests/InstantCheck.swift Tests/SettingsChecks.swift)
  plutil -replace CFBundleExecutable -string LatencyCheck "$contents/Info.plist"
fi
executable="$(plutil -extract CFBundleExecutable raw "$contents/Info.plist")"
compile_slice() {
  xcrun swiftc "${flags[@]}" -target "$1-apple-macosx$minimum" "${sources[@]}" -o "$2"
}
if [[ "$variant" == universal ]]; then
  compile_slice arm64 "$stage/arm64"
  compile_slice x86_64 "$stage/x86_64"
  xcrun lipo -create "$stage/arm64" "$stage/x86_64" -output "$contents/MacOS/$executable"
else
  compile_slice "$(uname -m)" "$contents/MacOS/$executable"
fi
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"

# Replace only a prior build of this variant. Never merge a stale Frameworks
# folder into a clean build, or discard the previous app on a compiler error.
target="$output/$name.app"
if [[ -e "$target" || -L "$target" ]]; then
  old="$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist" 2>/dev/null || true)"
  new="$(plutil -extract CFBundleIdentifier raw "$contents/Info.plist")"
  if [[ -L "$target" || "$old" != "$new" ]]; then
    echo "Refusing to replace an unrelated bundle at $target" >&2
    exit 1
  fi
  mv "$target" "$stage/previous.app"
fi
if ! mv "$app" "$target"; then
  if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$target"; fi
  exit 1
fi
echo "Built $PWD/$target"
