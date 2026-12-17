# Testing Read Aloud

## Without screen access

From the repository root, run the checks that fit your setup.

| Command | Coverage |
| --- | --- |
| `./build.sh` | Local Apple Speech build and signature verification |
| `./test.sh --logic-only` | Input boundaries, owner selection, duplicate suppression, cancellation and timeout behavior using synthetic data |
| `./test.sh` | Also runs Vision on generated images and renders an installed Apple voice into memory |
| `./test.sh --blend` | After the [optional build](kokoro.md), adds model metadata, all blend coefficients, immutability and temporary file cleanup |
| `./Tools/source-release.sh && ./Tools/check-install.sh` | Builds a ZIP from the Git index, then runs the archived installer in a temporary home folder. Verifies the app, protects existing copies and never opens the app. |

To exercise the packaged UI, close that copy of Read Aloud and run this command in a logged-in Mac session. The window needs keyboard focus. It posts synthetic events only to itself, uses muted speech and exits when done. Check the log for a final shutdown pass and no failures. The command opens a visible test window.

```sh
mkdir -p .build
open -n -W --stdout "$PWD/.build/direct-check.log" build/0.7.0/ReadAloud.app --args --check-direct
cat .build/direct-check.log
```

For the optional variant, substitute `build/0.7.0/ReadAloud-Kokoro.app` and append `--check-kokoro`. The CI workflow tests the default build, logic checks and installation from the source ZIP. It does not attempt live capture or interact with macOS privacy settings.

### Voice & Models

Use the [local archives](kokoro.md) for these optional, muted checks. The first two launches use a fresh preferences domain and remove it after reading. The last command exercises real Kokoro synthesis, preset editing, fallback and re-verification. It imports a model in a temporary folder, checks rejection of invalid data and simulates Trash inside that folder.

```sh
cache="$HOME/Downloads/kokoro-cache"
./build.sh --timing "$cache"
check=.build/LatencyCheck.app/Contents/MacOS/LatencyCheck
token="$(uuidgen)"
"$check" --check-direct --settings --test-domain "$token" --write
"$check" --check-direct --settings --test-domain "$token"
"$check" --check-direct --settings --archive "$cache/kokoro.tar.bz2"
```

For a manual check, save a named mix in **Blends**, preview it and press Stop. Quit and reopen that same variant. Verify that the blend and speed return, the editor is empty and monitoring is off. Disable Kokoro and check that Apple Speech is selected. Re-enable it and recall your preset.

## Live checks

Only test with invented text and a clear background. Run one watch at a time. Screen access applies to the specific app you run.

1. Try **Direct** first. Confirm sound and Stop.
2. Choose **Follow**, turn off first-scan speech and show a single short backgroundless note. Check that the current note is read once.
3. Move or recreate the same words somewhere else. Put unrelated text in a different app. Neither should trigger speech.
4. Replace the note with a different sentence on a dark background. Confirm one new reading without restarting.
5. Stop during speech. Change the visible note and wait. It should stay silent.
6. Repeat with first-scan speech on. Compare all words you heard with the final text, including the first and last words. Report corrections, omissions or repetitions separately from timing.

The older **Settings → Marked Replies…** experiment is separate. It uses a coded test line, confirmation and a marker on every reply. Follow needs none of those steps.

## Timing and reliability

Development measurements used Fable + George at 1.25× on one Apple silicon Mac. The two builds used generated transparent 1920 × 1080 images, real Vision recognition and local Kokoro. Each short fixture used four arrival offsets. The measurements exclude real window discovery and capture.

| Input | Three matching reads | First scan |
| --- | ---: | ---: |
| Backgroundless, five words, median of four | 1.52 s | 0.66 s |
| Dark card, five words, median of four | 1.53 s | 0.63 s |
| 31 words, one trial per style | 1.32 s | 0.51–0.53 s |

The three-read estimate uses player time at the first non-silent sample. First-scan timing uses the audio node’s first rendered sample above the same amplitude threshold. Neither measures acoustic onset. The revised audible run was unverified. A cold packaged Vision test took about 32 seconds, and voice warmup took about one second in a fresh process.

All ten unchanged generated replies matched their settled words. A deliberately late correction played both versions. During live development a dark-backed example matched, while a backgroundless example repeated words. A subsequent punctuation and cursor fix passed generated tests. Its live effect still needs verification. These numbers are development results, not a speed or accuracy guarantee for this build.

### Reproduce the synthetic comparison

The timing executable requires the same [local archives](kokoro.md) as the optional app. It mutes its own mixer by default. Use a logged-in Mac session.

```sh
./build.sh --timing "$HOME/Downloads/kokoro-cache"
benchmark=.build/LatencyCheck.app/Contents/MacOS/LatencyCheck
"$benchmark" --check-direct
"$benchmark" --check-direct --instant
"$benchmark" --check-direct --instant --stop
"$benchmark" --check-direct --exercise
```

The timing output is in milliseconds. Compare the played words with the final OCR in addition to the onset. The late-change fixture deliberately expects a mismatch. The executable’s optional live and audible flags are outside these synthetic checks. Never enable live testing over personal content.
