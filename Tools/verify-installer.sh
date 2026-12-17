#!/bin/bash
# Check a project-built package by expanding it. Nothing gets installed.
set -euo pipefail
fail() { echo "Installer check failed: $*" >&2; exit 1; }
[[ $# -ge 1 && $# -le 2 && -f "$1" ]] || fail "expected a package path and optional --sign or --local-kokoro"
pkg="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
cd "$(dirname "$0")/.."
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
minimum="$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)"
bundle="$(plutil -extract CFBundleIdentifier raw Resources/Info.plist)"
receipt="io.github.mikegemza.readaloud.pkg"
name="Read Aloud"
arch="arm64,x86_64"
case "${2:-}" in
  ""|--sign) ;;
  --local-kokoro) name="Read Aloud Kokoro"; bundle="$bundle.kokoro"; receipt="$receipt.kokoro"; arch=arm64 ;;
  *) fail "unrecognized verification mode" ;;
esac

mkdir -p .build
stage="$(mktemp -d "$PWD/.build/verify-package.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
pkgutil --expand-full "$pkg" "$stage/expanded"
root="$stage/expanded"
component="$root/ReadAloud.pkg"
payload="$component/Payload"
app="$payload/$name.app"
[[ -z "$(find "$root" -type l -print)" ]] || fail "unexpected symlink"
[[ "$(find "$root" -name '*.pkg' -print)" == "$component" && ! -e "$component/Scripts" ]] || fail "components or scripts"
[[ "$(find "$payload" -mindepth 1 -maxdepth 1 -print)" == "$app" ]] || fail "unexpected payload"
for page in Welcome Finish; do
  [[ -s "$root/Resources/$page.html" ]] || fail "missing $page"
done
assert_xml() {
  [[ "$(xmllint --nonet --xpath "boolean($2)" "$1")" == true ]] || fail "$2"
}
assert_xml "$root/Distribution" "/installer-gui-script[
  options[@require-scripts='false' and @hostArchitectures='$arch'] and
  volume-check/allowed-os-versions/os-version[@min='$minimum'] and
  domains[@enable_localSystem='true' and @enable_anywhere='false' and @enable_currentUserHome='false'] and
  pkg-ref[@id='$receipt' and @version='$version' and text()='#ReadAloud.pkg'] and
  welcome[@file='Welcome.html'] and conclusion[@file='Finish.html'] and not(.//script)]"
assert_xml "$component/PackageInfo" "/pkg-info[
  @identifier='$receipt' and @version='$version' and @install-location='/Applications' and
  @relocatable='false' and not(relocate/*) and not(scripts) and
  bundle[@id='$bundle' and @path='./$name.app'] and bundle-version/bundle[@id='$bundle'] and
  strict-identifier/bundle[@id='$bundle'] and upgrade-bundle/bundle[@id='$bundle']]"
contents="$app/Contents"
info="$contents/Info.plist"
[[ "$(plutil -extract CFBundleIdentifier raw "$info")" == "$bundle" &&
   "$(plutil -extract CFBundleShortVersionString raw "$info")" == "$version" &&
   "$(plutil -extract LSMinimumSystemVersion raw "$info")" == "$minimum" ]] || fail "app metadata"
cmp LICENSE "$contents/Resources/LICENSE"
cmp NOTICE "$contents/Resources/NOTICE"
cmp Resources/ReadAloud.icns "$contents/Resources/ReadAloud.icns"
codesign --verify --strict --deep --all-architectures "$app"
binary="$contents/MacOS/ReadAloud"
xcrun lipo "$binary" -verify_arch arm64
if [[ "$arch" == arm64 ]]; then
  diff -qr "build/$version/ReadAloud-Kokoro.app" "$app"
else
  xcrun lipo "$binary" -verify_arch x86_64
  # A public build may contain only the Apple Speech executable, icon and notices.
  (cd "$contents" && find . -type f -print | LC_ALL=C sort) > "$stage/files"
  diff -u - "$stage/files" <<'FILES'
./Info.plist
./MacOS/ReadAloud
./Resources/LICENSE
./Resources/NOTICE
./Resources/ReadAloud.icns
./_CodeSignature/CodeResources
FILES
fi
if [[ "${2:-}" == --sign ]]; then
  pkgutil --check-signature "$pkg" > "$stage/signature"
  grep -q 'Developer ID Installer:' "$stage/signature" || fail "installer identity"
  codesign -dv --verbose=4 "$app" 2> "$stage/app-signature"
  grep -q '^Authority=Developer ID Application:' "$stage/app-signature" || fail "app identity"
  grep -q 'flags=.*runtime' "$stage/app-signature" || fail "hardened runtime"
fi
echo "Verified $name $version ($arch), /Applications, upgrade rules, notices, app signature and script-free payload."
