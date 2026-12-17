<div align="center">
  <img src="docs/icon.png" width="100" height="100" alt="">
  <h1>Read Aloud</h1>
  <p><strong>Listen to a reply while you keep working on your Mac.</strong></p>
  <p>Paste text, select a reading area, or follow Skydive annotations as they move.</p>
  <p>
    <a href="#quick-start">Quick start</a> ·
    <a href="#voice--models">Voice &amp; Models</a> ·
    <a href="#follow-skydive">Follow Skydive</a> ·
    <a href="#privacy">Privacy</a> ·
    <a href="CONTRIBUTING.md">Contribute</a>
  </p>
</div>

![Read Aloud’s compact text editor and Follow controls, with Apple Speech selected and speed set to 1.25×](docs/preview.png)

Read Aloud is a small, native macOS app by [Mike Gemza](https://github.com/mikegemza). It uses the voices already on your Mac. Direct text works without screen access, and the app needs no account, API key or network connection.

**[v0.7.0 · Source release](CHANGELOG.md)** · macOS 26 or later · [MIT](LICENSE)

## Quick start

### Install from source

You’ll need **macOS 26 or later**, an installed English voice and Apple’s Command Line Tools or Xcode with **Swift 6 and the macOS 26 SDK or newer**. Apple silicon is the tested configuration. If you need the developer tools, run `xcode-select --install` in Terminal and finish Apple’s setup first.

1. Download **ReadAloud-0.7.0-source.zip** from Releases, or use **Code → Download ZIP**. Unzip the whole folder.
2. Double-click **[Install.command](Install.command)** in the extracted folder. Terminal shows progress while your Mac builds the app. The first build can take a few minutes.
3. Read Aloud opens in **Direct**. Paste *The green balloon is rising.* Press **⌘ Return** to hear it or **Stop** to interrupt playback.

The installer uses Apple Speech and puts **Read Aloud.app** in your home folder’s **Applications** directory. It uses a local ad hoc signature, so you don’t need a signing certificate or a developer account. It downloads nothing, leaves permissions alone and stops if another copy is already there.

Want to mix voices? The [optional Kokoro setup](docs/kokoro.md) uses your own local model and runtime files on Apple silicon. You can try Direct without Skydive or screen access.

<details>
<summary>Terminal alternative, updates and removal</summary>

If Finder won’t launch the downloaded command, review the scripts and open Terminal in the extracted folder. To build a copy inside that folder and open it, run the following commands.

```sh
/bin/bash ./build.sh
open build/0.7.0/ReadAloud.app
```

To install into your home Applications folder from Terminal, use `/bin/bash ./Install.command` instead. Add `--no-open` to leave the installed copy closed.

To update, quit Read Aloud, move the previous app out of `~/Applications` and run the new version’s installer. To remove it, quit and move the app to Trash. Saved preferences and any separately imported Kokoro model remain. You can remove an imported model from **Voice & Models → Models** before quitting.

</details>

## Choose what to hear

| Mode | Good for | What gets read |
| --- | --- | --- |
| **Direct** | A paragraph you want to hear exactly as entered | The text in the editor when you press Speak |
| **Screen OCR** | A fixed panel where new replies appear | Visible text inside a rectangle you select |
| **Follow** | Skydive notes that appear in different places | A single supported annotation in the verified Skydive overlay |

**Screen OCR** uses optical character recognition to turn visible words into speech. Click **Select area…**, drag around just the text and click **Start reading**. The rectangle stays put. A notification or another window covering that area can be read aloud. Stop before switching tasks.

## Voice & Models

Click the gear in any mode or press **⌘,**. Pick a voice once and use it across Direct, Screen OCR and Follow. Stop a watch or preview before editing.

| Tab | What you can do |
| --- | --- |
| **Voice** | Choose an installed English voice, set the speed from 0.70× to 1.40× and preview a sample. Choose when Follow should start speaking. |
| **Blends** | With Kokoro, mix two of 27 English voices. Adjust the balance, preview it and save the result under a name. |
| **Models** | Refresh Apple voices, verify local Kokoro files, see the model size and disable or re-enable it. The runtime build also supports importing and removing the model. |

<p align="center"><img src="docs/blends.png" width="544" alt="Voice mixer with the Evening preset set to 35% Emma and 65% Heart, alongside the built-in Fable and George mix"></p>

**Try a blend.** In the [optional Kokoro build](docs/kokoro.md), open **Blends** and click **Use** beside **Fable + George**. Move the slider, click **Preview voice**, then **Save as preset…**. The original 50/50 mix stays available. Use the preset’s **…** menu to rename it, replace its mix or delete it.

Changes save automatically on this Mac. **Reset defaults…** keeps your named blends and model files. The Apple-only build works without extra files. For Kokoro, choose between a bundled model and an [offline import](docs/kokoro.md#manage-a-local-copy).

## Follow Skydive

Follow looks for one visible note each time it scans. It supports white text on a transparent background and light text on a dark card. You can move the note without drawing another rectangle or adding a code to each reply.

1. Choose **Follow** and select your voice. Use **Test** to check the volume.
2. For your first run, turn off **Speak on first scan**. This waits for three matching reads and reduces interruptions while a note is appearing.
3. Click **Start following**. If macOS screen access is missing, see [Screen access](#screen-access).
4. Show a short, harmless Skydive note. Replace it with a different sentence in another spot. Both should be read without restarting. Unchanged text should stay quiet.
5. Minimize the window to keep listening. Use **Stop following** or the menu bar’s **Stop watch** to end the session.

> [!IMPORTANT]
> **Speak on first scan** is experimental and enabled by default. It starts on the first clear sentence and can begin a growing line with words that appear complete. You may hear a fragment, a repeated word or a correction. Once audio starts, the app cannot take back what you heard.

Follow identifies a Skydive window by its owner and appearance. It cannot tell a reply from another annotation in the same style. Multiple notes, clipped text and future overlay designs may be skipped. Recognition is tuned for US English. Check important names, numbers and code visually.

## Privacy

- **Direct** reads the editor only when you ask. The app does not monitor the clipboard.
- **Follow** checks the Skydive process and captures its matching overlay window. It never switches to a full desktop capture if that check fails.
- **Screen OCR** requests your selected rectangle. It cannot identify the app underneath.
- Images and recognized text are processed in memory. Read Aloud does not save screenshots, transcripts or speech recordings, send text to a server, or record your microphone or system audio.
- Each build variant remembers its own engine, voice choices, speed, blends, model toggle, first-scan and prewarm options. Preferences exclude replies, selected screen areas and watch history. The app always opens idle.

Stop clears the watch’s history and pending speech. Restarting may read a note that is still visible. The Direct editor keeps its text until you clear it, replace it or quit.

### Screen access

For either OCR mode, open **System Settings → Privacy & Security → Screen & System Audio Recording**. Add the exact app you plan to use if you choose to allow access, then quit and reopen it. The macOS permission is broader than the content each mode requests. A new install or local rebuild may need a separate grant.

## Timing

On one Mac, the median time to the first speech sample in a warm, generated short-note test went from **1.52 s to 0.64 s** with first-scan Kokoro. This measures the player signal. Live recognition and the time you hear sound can differ. [Test conditions and known errors](docs/testing.md#timing-and-reliability)

## Troubleshooting

| Symptom | Try this |
| --- | --- |
| No sound | Open **Voice**, select an installed English voice and press **Test**. Check Direct before trying OCR. |
| Follow is preparing | The first Vision startup can take 30–60 seconds. Leave the note visible and wait for the status to change. |
| Nothing gets read | Check screen access for the current build. Try one short note with no other annotations. Use Direct or Screen OCR if the overlay is unsupported. |
| Speech repeats or starts too soon | Run just one watch. Stop, turn off **Speak on first scan** and start again. |
| A repeated answer stays silent | Follow remembers the same words even after movement. To hear them again, restart the watch or paste them into Direct. |

## Contributing

Start with [the contributor guide](CONTRIBUTING.md) and [local tests](docs/testing.md). Please use invented examples in reports. See [security and privacy reporting](SECURITY.md) for sensitive issues.

## License and credit

Created by **[Mike Gemza (@mikegemza)](https://github.com/mikegemza)**. The code, documentation and original icon are available under the [MIT License](LICENSE). Keep the copyright and permission notices with copies or substantial portions of the software. See [NOTICE](NOTICE).

Read Aloud is an independent project. It is not affiliated with or endorsed by OpenAI or Apple.
