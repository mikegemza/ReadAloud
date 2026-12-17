#!/bin/bash
# Exercise the archived command as a normal user, with a disposable HOME and no UI.
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
archive="ReadAloud-$version-source.zip"
(cd .build/release && shasum -a 256 -c "$archive.sha256")
tmp="$(mktemp -d "$PWD/.build/install-check.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/Example Home" "$tmp/Source With Spaces"
unzip -q ".build/release/$archive" -d "$tmp/Source With Spaces"
src="$tmp/Source With Spaces/ReadAloud-$version"
cmd="$src/Install.command"
[[ -x "$cmd" && -x "$src/build.sh" ]]
export HOME="$tmp/Example Home"
app="$HOME/Applications/Read Aloud.app"
run_install() { "$cmd" --no-open "$@" </dev/null; }
expect_failure() {
  if run_install "$@" > "$tmp/result" 2>&1; then
    echo "Unexpected installer success" >&2
    exit 1
  fi
}

mkdir -p "$HOME/Applications"
ln -s "$tmp/absent" "$app"
expect_failure
[[ -L "$app" && ! -e "$tmp/absent" ]]
grep -q 'already exists' "$tmp/result"
unlink "$app"
expect_failure --kokoro "$tmp/no-such-folder"
[[ ! -e "$app" ]]
echo "PASS  Refused a dangling link and a missing model folder"

run_install
info="$app/Contents/Info.plist"
[[ -x "$app/Contents/MacOS/ReadAloud" && ! -d "$app/Contents/Frameworks" &&
   ! -e "$app/Contents/Resources/Kokoro" && ! -d "$src/build" && ! -d "$src/.build" ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$info")" == "$version" ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$info")" == "$(plutil -extract CFBundleIdentifier raw Resources/Info.plist)" ]]
cmp LICENSE "$app/Contents/Resources/LICENSE"
cmp NOTICE "$app/Contents/Resources/NOTICE"
codesign --verify --deep --strict "$app"
echo "PASS  Source ZIP built and verified in an isolated home folder"

before="$(stat -f %i "$app")"
expect_failure
grep -q 'already exists' "$tmp/result"
[[ "$(stat -f %i "$app")" == "$before" ]]
[[ "$(find "$HOME/Applications" -mindepth 1 -maxdepth 1 -print)" == "$app" ]]
codesign --verify --deep --strict "$app"
echo "PASS  A second run preserved the installed app and left no staging directory"
