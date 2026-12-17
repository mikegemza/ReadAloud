#!/bin/bash
# Build a private copy from this source folder. No downloads or administrator access.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
unset CDPATH

fail() { printf '\n%s\n' "$*" >&2; exit 1; }
work=""
cleanup() {
  local result=$?
  if [[ -n "$work" ]]; then rm -rf "$work"; fi
  if [[ $result -ne 0 && -t 0 ]]; then
    printf '\nRead the message above. Press Return to close.\n' >&2
    read -r _ || true
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

launch=yes
name="Read Aloud"
product="ReadAloud"
cache=""
if [[ "${1:-}" == --no-open ]]; then launch=no; shift; fi
if [[ $# -eq 2 && "$1" == --kokoro && -n "$2" ]]; then
  cache="$(cd -P -- "$2" && pwd)" || fail "Choose a folder with both Kokoro archives. See docs/kokoro.md."
  name="Read Aloud Kokoro"
  product="ReadAloud-Kokoro"
elif [[ $# -ne 0 ]]; then
  fail "Usage: ./Install.command [--no-open] [--kokoro ARCHIVE_DIRECTORY]"
fi

cd -P -- "$(dirname "$0")"
[[ "$(uname -s)" == Darwin ]] || fail "Read Aloud requires macOS."
[[ "$EUID" -ne 0 ]] || fail "Run this as your regular user, without sudo."
[[ -n "${HOME:-}" && "$HOME" == /* && "$HOME" != / && -d "$HOME" ]] || fail "Your home folder is unavailable."
[[ -f build.sh && -f Resources/Info.plist && -d Sources && -d Tests ]] ||
  fail "Unzip the entire source archive first. Keep Install.command in its original folder."

applications="$HOME/Applications"
target="$applications/$name.app"
[[ ! -L "$applications" ]] || fail "Your Applications folder is a link. Use the manual build steps in README.md."
ensure_vacant() {
  if [[ -e "$target" || -L "$target" ]]; then
    fail "~/Applications/$name.app already exists. Quit and move that copy aside before installing. It has been left untouched."
  fi
}
ensure_vacant

echo "Read Aloud  •  Local installation"
echo "Checking your Mac and Apple developer tools…"
os="$(sw_vers -productVersion)"
[[ "${os%%.*}" -ge 26 ]] || fail "Read Aloud requires macOS 26 or later."
if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swiftc >/dev/null 2>&1; then
  fail "Apple developer tools are missing. See Quick start in README.md, then try again."
fi
sdk="$(xcrun --sdk macosx --show-sdk-version)" || fail "Select Apple developer tools with the macOS 26 SDK or newer."
swift="$(xcrun swiftc --version 2>&1 | sed -nE 's/^.*Swift version ([0-9]+).*/\1/p')"
[[ "${sdk%%.*}" -ge 26 && "$swift" -ge 6 ]] ||
  fail "Update the Apple developer tools to Swift 6 and the macOS 26 SDK or newer."
if [[ -n "$cache" ]]; then
  [[ "$(uname -m)" == arm64 ]] || fail "Kokoro requires Apple silicon."
  [[ -f "$cache/kokoro.tar.bz2" && -f "$cache/runtime-1.12.20.tar.bz2" ]] ||
    fail "Both local archives are required. See docs/kokoro.md."
fi

version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
identifier="$(plutil -extract CFBundleIdentifier raw Resources/Info.plist)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Invalid app version."
echo "Building $name $version. The first build may take a few minutes."

# Stage only build inputs, even if this checkout contains other apps or caches.
mkdir -p "$applications"
work="$(mktemp -d "$applications/.read-aloud.XXXXXXXX")"
mkdir "$work/Sources" "$work/Resources" "$work/Tests" "$work/Tools"
cp build.sh LICENSE NOTICE "$work/"
cp Resources/Info.plist Resources/ReadAloud.icns "$work/Resources/"
cp Sources/*.swift "$work/Sources/"
cp Tests/DirectCheck.swift Tests/PickerCheck.swift "$work/Tests/"
if [[ -n "$cache" ]]; then
  cp Tools/prepare-kokoro.sh "$work/Tools/"
  identifier="$identifier.kokoro"
  /bin/bash "$work/build.sh" --kokoro "$cache"
else
  /bin/bash "$work/build.sh"
fi

built="$work/build/$version/$product.app"
info="$built/Contents/Info.plist"
[[ "$(plutil -extract CFBundleIdentifier raw "$info")" == "$identifier" &&
   "$(plutil -extract CFBundleShortVersionString raw "$info")" == "$version" &&
   -x "$built/Contents/MacOS/ReadAloud" ]] || fail "The build did not match the expected app."
codesign --verify --deep --strict "$built"
mv "$built" "$work/$name.app"
ensure_vacant
mv -n "$work/$name.app" "$applications/"
[[ ! -e "$work/$name.app" && -d "$target" ]] || fail "Another copy appeared during setup. Nothing was overwritten."
printf '\nInstalled ~/Applications/%s.app\n' "$name"
echo "Try a sentence in Direct. Only Follow and Screen OCR need screen access."
if [[ "$launch" == yes ]]; then
  open "$target" || fail "Installation finished. Open $name from your home Applications folder."
fi
