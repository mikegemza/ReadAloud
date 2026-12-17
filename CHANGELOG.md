# Release notes

## 0.7.0 · Voice & Models

- Double-click [Install.command](Install.command) to build and open Read Aloud in your home Applications folder. Existing copies stay intact. You can also [install the voice mixer](docs/kokoro.md#install-with-the-voice-mixer) with matching local archives on Apple silicon.
- Open **Voice & Models** from the gear or **⌘,**. Preview a voice and set the speed for all three reading modes.
- Mix two of 27 English Kokoro voices in 1% increments. Save, rename, update or delete presets. Fable + George 50/50 remains built in.
- Refresh system voices, verify local files and unload Kokoro. The optional runtime build can import a verified Kokoro v1.0 archive and move its own copy to Trash with confirmation.
- Voice and Follow preferences persist locally. The app starts idle with no previous text or capture region.

The [source build](README.md#quick-start) uses Apple Speech by default. [Kokoro builds](docs/kokoro.md) require compatible local archives on Apple silicon. This version builds into a separate folder with new app identifiers. Previous preferences and screen grants may be unavailable. First-scan speech is still experimental.

## 0.6.3 · Source preview

Read Aloud is a native macOS utility for listening to pasted text, a selected region of the screen or a moving Skydive annotation. The default build uses installed Apple English voices. Start with [the quick start](README.md#quick-start).

### Included

- Compact Direct editor with ⌘ Return to speak, a voice preview and speed controls.
- Manual reading area with automatic updates and a menu bar Stop control.
- Follow for backgroundless and dark-backed Skydive notes, with a choice between first-scan speech and three matching reads.
- Optional local Kokoro build with a 50/50 Fable + George voice blend, silent preparation and streamed phrases.
- Generated OCR fixtures, cancellation and duplicate checks, a local source archive script and macOS CI configuration.

### Before using Follow

First-scan speech is experimental. It can read unfinished or repeated words. Turn it off for three matching reads. Overlay appearance can change between Skydive versions. See [testing and known limitations](docs/testing.md#timing-and-reliability).

This release is source only. It requires macOS 26 or newer and Apple developer tools. No installer, model files or third-party libraries are attached.

Created by [Mike Gemza](https://github.com/mikegemza). See the [MIT License](LICENSE) and [attribution notice](NOTICE).
