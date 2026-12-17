# Optional offline voices

Read Aloud can run Kokoro v1.0 locally on Apple silicon. Pick any of 27 US and UK English voices or mix two together. The built-in **Fable + George 50/50** preset is always available when Kokoro is enabled. Apple Speech remains available in both optional builds.

## Bring your own archives

Use a separate directory outside the repository for the local archives. Both builds need the runtime archive at build time. Choose whether to include the model now or import it later. Read Aloud checks the exact SHA-256 digests before extraction.

| Local filename | Required contents |
| --- | --- |
| `runtime-1.12.20.tar.bz2` | sherpa-onnx 1.12.20, `sherpa-onnx-v1.12.20-osx-universal2-shared`, including ONNX Runtime 1.17.1 |
| `kokoro.tar.bz2` | `kokoro-multi-lang-v1_0` with the 54-speaker table, English lexicon and eSpeak NG data |

```text
ee78b87028e42e461cd828ce4a4fdcaed602b659a811cd104c4219aecf0a0290  runtime-1.12.20.tar.bz2
60703707bc05ccd48d60e1eb723f38b07d6e474795a0b6a588d7220400e0f7a4  kokoro.tar.bz2
```

## Install with the voice mixer

With both verified archives in `~/Downloads/kokoro-cache`, open Terminal in the extracted Read Aloud source folder and run the following command.

```sh
/bin/bash ./Install.command --kokoro "$HOME/Downloads/kokoro-cache"
```

This builds and opens `~/Applications/Read Aloud Kokoro.app`. It leaves the Apple Speech edition in place. Click the gear, choose **Blends**, click **Use** beside **Fable + George**, then **Preview voice**.

## Build inside the source folder

If both archives are in `~/Downloads/kokoro-cache`, run the following from the repository root.

```sh
./build.sh --kokoro "$HOME/Downloads/kokoro-cache"
./test.sh --blend
open build/0.7.0/ReadAloud-Kokoro.app
```

Click the gear or press **⌘,**. Open **Models**, check for **Verified** and choose **Use Kokoro**. Disabling Kokoro unloads the speech engine and switches to Apple Speech. The bundled model stays inside the signed app. To check the files again, click **Refresh & verify**.

## Manage a local copy

If you prefer to keep the model outside the app, build with only the runtime archive.

```sh
./build.sh --runtime "$HOME/Downloads/kokoro-cache"
open build/0.7.0/ReadAloud-Runtime.app
```

1. Open **Voice & Models → Models → Import local model…**. Select the matching `kokoro.tar.bz2` file (about 350 MB). Allow space for a temporary copy and about 378 MB of extracted data.
2. Read Aloud verifies a private copy of the archive, extracts the required data with macOS `tar`, verifies the resulting files and moves them into `~/Library/Application Support/io.github.mikegemza.readaloud/Models/Kokoro-v1`. The original archive stays untouched.
3. Click **Use Kokoro** and preview a voice. **Show in Finder** locates the verified files. **Remove local copy…** asks before moving the imported folder to Trash. Your presets stay available for the next import.

Only the exact v1.0 archive above is supported. The app has no downloader. For a failed integrity check, remove the damaged imported copy and reimport a verified archive. For a bundled model, rebuild from the matching archives. Each variant has separate preferences and can require its own screen permission.

## Make a voice

Open **Blends** and choose two different voices. The slider moves toward the voice you want to emphasize, in increments of one percentage point. The swap button reverses their positions and keeps each voice’s share. Click **50 / 50** to equalize them or **Use** beside a preset to restore it.

Click **Preview voice** to try a short sample, then **Save as preset…** to give the mix a name. Pick it later from the main voice menu or **Blends**. The **…** menu lets you rename, replace or delete a saved preset. Changing the slider does not overwrite a preset. Speed and Follow options are shared across presets.

## What the build does

[The preparation script](../Tools/prepare-kokoro.sh) extracts the pinned header, two arm64 libraries and optionally the model data. [VoiceModel.swift](../Sources/VoiceModel.swift) checks both libraries and the complete set of model files before the native engine loads. Only data can be imported. Neither build downloads dependencies or edits the original archives.

[VoiceTable.swift](../Sources/VoiceTable.swift) combines two speaker style tensors at your selected weights before synthesis. The optional test checks all 130,560 Float32 values. Slot 27 (Lewis) is reserved for the blend in a temporary table, so it’s excluded from the picker. The temporary file contains only model data and is removed after loading, including on cancellation. The original voice table stays intact.

Changing a blend reloads the model on its next use. By default, first-scan Follow prewarms the selected Kokoro voice with synthetic input. Turn this off in **Voice** to defer the work until the first reply. Longer replies use short opening phrases followed by buffered playback. This can change pacing or introduce a pause at a phrase boundary. Stop discards audio still in the queue.

## Distribution boundary

This repository ships integration source only. Model weights, voices, language data, sherpa-onnx, ONNX Runtime and other third-party components have their own terms. Keep locally built Kokoro apps and caches out of source releases. Review each component’s notices and distribution requirements before sharing any combined binary.
