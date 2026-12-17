#!/bin/bash
# Assemble a source-only archive from the Git index. Never package the
# working directory, a built .app or a developer's model cache.
set -euo pipefail
cd "$(dirname "$0")/.."
git diff --cached --check
tree="$(git write-tree)"
for path in LICENSE NOTICE README.md Resources/Info.plist Install.command build.sh test.sh; do
  git cat-file -e "$tree:$path"
done
for script in Install.command build.sh test.sh Tools/source-release.sh Tools/check-install.sh; do
  [[ "$(git ls-tree "$tree" -- "$script")" == "100755 blob "* ]] || {
    echo "Missing executable bit or script: $script" >&2
    exit 1
  }
done

# Treat even a force-added binary, symlink or submodule as a release error.
while IFS= read -r -d '' entry; do
  meta="${entry%%$'\t'*}"
  path="${entry#*$'\t'}"
  case "$meta" in
    "100644 blob "*|"100755 blob "*) ;;
    *) echo "Unexpected file type: $path" >&2; exit 1 ;;
  esac
  case "$path" in
    .gitignore|LICENSE|NOTICE|README.md|SECURITY.md|CONTRIBUTING.md|CHANGELOG.md|Install.command|build.sh|test.sh|\
    docs/kokoro.md|docs/releasing.md|docs/testing.md|.github/ISSUE_TEMPLATE/bug_report.md|.github/pull_request_template.md|\
    .github/workflows/checks.yml|Resources/Info.plist|Resources/ReadAloud.icns|docs/icon.png|docs/preview.png|docs/blends.png|\
    Tools/Icon.swift|Tools/check-install.sh|Tools/installer.sh|Tools/prepare-kokoro.sh|Tools/source-release.sh|Tools/verify-installer.sh) ;;
    Sources/*.swift|Tests/*.swift)
      [[ "$path" =~ ^(Sources|Tests)/[A-Za-z][A-Za-z0-9]*\.swift$ ]] || { echo "Review source path: $path" >&2; exit 1; } ;;
    *) echo "Review this path before including it in a release: $path" >&2; exit 1 ;;
  esac
  if [[ "$(git cat-file -s "$tree:$path")" -gt 3000000 ]]; then
    echo "Unexpectedly large source file: $path" >&2
    exit 1
  fi
done < <(git ls-tree -rz "$tree")

plist="$(git show "$tree:Resources/Info.plist")"
name="$(plutil -extract CFBundleExecutable raw - <<< "$plist")"
version="$(plutil -extract CFBundleShortVersionString raw - <<< "$plist")"
[[ "$name" =~ ^[a-zA-Z0-9_-]+$ && "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
mkdir -p .build/release
archive="$name-$version-source.zip"
git archive --format=zip --prefix="$name-$version/" --output=".build/release/$archive" "$tree"
cd .build/release
unzip -tq "$archive"
shasum -a 256 "$archive" > "$archive.sha256"
echo "Git tree $tree"
echo "Source archive in $PWD"
cat "$archive.sha256"
