#!/bin/bash
# Build a flat macOS Installer package. Never install, launch or publish it.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
  echo "Usage: ./Tools/installer.sh [--sign | --local-kokoro]" >&2
  exit 2
}
[[ $# -le 1 ]] || usage
plist=Resources/Info.plist
version="$(plutil -extract CFBundleShortVersionString raw "$plist")"
minimum="$(plutil -extract LSMinimumSystemVersion raw "$plist")"
bundle="$(plutil -extract CFBundleIdentifier raw "$plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$minimum" =~ ^[0-9]+\.[0-9]+$ ]]
[[ "$bundle" =~ ^[a-zA-Z0-9.-]+$ ]]

name="Read Aloud"
receipt="io.github.mikegemza.readaloud.pkg"
arch="arm64,x86_64"
flavor="Uses installed Apple English voices. The optional Kokoro mixer requires a separate build."
source="build/$version/ReadAloud-Universal.app"
out=.build/installer
stem="ReadAloud-$version-macOS-universal"
mode="${1:-}"
case "${1:-}" in
  "") stem="$stem-preview" ;;
  --sign)
    # Explicit opt-in only. Trusted timestamps require a network connection.
    [[ "${APP_IDENTITY:-}" == "Developer ID Application: "?* &&
       "${INSTALLER_IDENTITY:-}" == "Developer ID Installer: "?* ]] || {
      echo "Set APP_IDENTITY and INSTALLER_IDENTITY to the two Developer ID certificate names." >&2
      exit 2
    }
    ;;
  --local-kokoro)
    name="Read Aloud Kokoro"
    bundle="$bundle.kokoro"
    receipt="$receipt.kokoro"
    arch="arm64"
    flavor="Private Apple silicon build with Kokoro. Open Voice &amp; Models to mix voices and save presets."
    source="build/$version/ReadAloud-Kokoro.app"
    out=.build/private
    stem="ReadAloud-$version-Kokoro-arm64-private"
    ;;
  *) usage ;;
esac

if [[ "$arch" == arm64 ]]; then
  [[ -d "$source" && ! -L "$source" ]] || {
    echo "Build Kokoro first. See docs/kokoro.md." >&2
    exit 1
  }
else
  # Build from source, never from an arbitrary app in the working directory.
  ./build.sh --universal
fi
codesign --verify --strict --deep "$source"
mkdir -p "$out"
stage="$(mktemp -d "$PWD/.build/package.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/payload" "$stage/pages"
app="$stage/payload/$name.app"
ditto --noextattr --noacl --norsrc "$source" "$app"
if [[ "${1:-}" == --sign ]]; then
  codesign --force --options runtime --timestamp --sign "$APP_IDENTITY" "$app"
fi
codesign --verify --deep --strict "$app"
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == "$bundle" ]]

# Update only the named app in /Applications. Do not follow copies in a
# checkout, another release folder or the user's home directory.
components="$stage/components.plist"
pkgbuild --analyze --root "$stage/payload" "$components"
plutil -replace 0.BundleIsRelocatable -bool false "$components"
plutil -replace 0.BundleHasStrictIdentifier -bool true "$components"
plutil -replace 0.BundleIsVersionChecked -bool true "$components"
plutil -replace 0.BundleOverwriteAction -string upgrade "$components"
pkgbuild --root "$stage/payload" --component-plist "$components" \
  --identifier "$receipt" --version "$version" --install-location /Applications \
  --ownership recommended "$stage/ReadAloud.pkg"

cat > "$stage/pages/Welcome.html" <<HTML
<!doctype html><html lang="en"><head><meta charset="utf-8">
<style>body { font: 13px/1.45 -apple-system, sans-serif } h1 { font-size: 22px } small { font-size: 11px }</style>
</head><body>
<h1>Listen while you work.</h1>
<p><b>$name $version</b> reads pasted text, a selected screen area or a moving Skydive note.</p>
<p>$flavor</p>
<p>Installer places <b>$name.app</b> in Applications. You decide whether to allow screen access.</p>
<p><small>Created by Mike Gemza &nbsp; · &nbsp; MIT License</small></p>
</body></html>
HTML
cat > "$stage/pages/Finish.html" <<HTML
<!doctype html><html lang="en"><head><meta charset="utf-8">
<style>body { font: 13px/1.45 -apple-system, sans-serif } h1 { font-size: 22px }</style>
</head><body>
<h1>Try your first reading</h1>
<p>Open <b>$name</b> in Applications. Paste a sentence into Direct and press <b>⌘ Return</b> to hear it.</p>
<p>Use the <b>gear</b> to preview a voice and set your speed.</p>
<p>For Follow or Screen OCR, allow the installed app in <b>System Settings → Privacy &amp; Security → Screen &amp; System Audio Recording</b>, then quit and reopen it. Direct works without this access.</p>
</body></html>
HTML

cat > "$stage/Distribution.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
  <title>$name $version</title>
  <welcome file="Welcome.html"/>
  <conclusion file="Finish.html"/>
  <options customize="never" require-scripts="false" hostArchitectures="$arch"/>
  <domains enable_localSystem="true" enable_currentUserHome="false" enable_anywhere="false"/>
  <volume-check><allowed-os-versions><os-version min="$minimum"/></allowed-os-versions></volume-check>
  <choices-outline><line choice="app"/></choices-outline>
  <choice id="app" visible="false" title="$name"><pkg-ref id="$receipt"/></choice>
  <pkg-ref id="$receipt" version="$version" onConclusion="none">ReadAloud.pkg</pkg-ref>
</installer-gui-script>
XML
# Resolve the component only in staging. The product cannot pick up a second
# package with the same name from the caller's working directory.
(
  cd "$stage"
  args=(--distribution Distribution.xml --package-path . --resources pages)
  if [[ "$mode" == --sign ]]; then
    args+=(--sign "$INSTALLER_IDENTITY" --timestamp)
  fi
  productbuild "${args[@]}" "$stem.pkg"
)
./Tools/verify-installer.sh "$stage/$stem.pkg" "$mode"
mv "$stage/$stem.pkg" "$out/$stem.pkg"
(cd "$out" && shasum -a 256 "$stem.pkg" > "$stem.pkg.sha256" && shasum -a 256 -c "$stem.pkg.sha256")
echo "Built $PWD/$out/$stem.pkg"
case "${1:-}" in
  --sign) echo "Notarize, staple, verify and regenerate the checksum before release." ;;
  --local-kokoro) echo "Unsigned private package. Keep it off GitHub." ;;
  *) echo "Unsigned preview for local verification. See docs/releasing.md for public signing." ;;
esac
