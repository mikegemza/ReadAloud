# Preparing a public source release

Read Aloud ships as source. [Install.command](../Install.command) builds the app on the reader’s Mac using the installed Apple tools. A public release needs no signing credentials, prebuilt app, model or system installer.

## Review the Git tree

1. Check the version, minimum OS and bundle identifiers in [Info.plist](../Resources/Info.plist) and [build.sh](../build.sh). Sync the [README](../README.md), [release notes](../CHANGELOG.md) and test commands.
2. Inspect `git diff --cached --stat`, `git diff --cached --check` and `git ls-files --stage`. The installer and shell entry points must be executable. Keep the [license](../LICENSE) and [notice](../NOTICE) with all copies.
3. Review every staged path and its contents, including comments, test inputs, automation, document links and media metadata. Look for private names, account and device identifiers, local paths, credentials, recordings and real user content. Use synthetic examples for UI images. Check the public author attribution separately.
4. Check author and committer names and email addresses before publishing Git history. A source ZIP contains files only. It does not include local Git configuration, commit history or commits made after extraction.

## Build and check

Run these commands from the project root on a Mac with the required developer tools.

```sh
./build.sh
./test.sh --logic-only
./Tools/source-release.sh
./Tools/check-install.sh
```

The [archive script](../Tools/source-release.sh) packages the Git index, rejects unexpected paths and file types, and writes a ZIP and SHA-256 file under `.build/release/`. Its path checks supplement manual content review. [The installer check](../Tools/check-install.sh) extracts that ZIP, uses a temporary home directory with spaces, runs the command with `--no-open`, checks the local app and tests refusal to overwrite an existing copy.

Review the file list, test the ZIP and verify the checksum from the release directory.

```sh
cd .build/release
unzip -Z1 ReadAloud-0.7.0-source.zip
unzip -tq ReadAloud-0.7.0-source.zip
shasum -a 256 -c ReadAloud-0.7.0-source.zip.sha256
```

For additional coverage see [local tests](testing.md). Record any untested hardware, live capture or first launch behavior in the release notes.

## Publish when ready

Use a clean, reviewed commit. Check that `git write-tree` matches `git rev-parse 'HEAD^{tree}'`. The repository root should contain `README.md`, `Install.command`, `Sources/` and the other source files, including `.github/` and `.gitignore`. Use Git so executable file modes survive. Verify the macOS checks on that revision before tagging it.

For a v0.7.0 release, attach the reviewed `ReadAloud-0.7.0-source.zip` and `ReadAloud-0.7.0-source.zip.sha256`. Keep `.build/`, `build/`, private packages, app bundles and model archives out of the repository and release assets. The optional `.pkg` helper scripts are separate developer tools. Neither the source installer nor the release workflow invokes them.
