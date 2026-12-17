# Contributing to Read Aloud

An especially helpful report is a short, invented example that reproduces a missed word or false repeat. Describe what changed between frames, which voice you used and whether the note was still being drawn. Leave real conversations out of issues and pull requests.

## Start locally

1. Use macOS 26 or newer with a Swift 6 toolchain and the macOS 26 SDK or newer.
2. Run `./build.sh` and `./test.sh --logic-only`. Neither step needs screen access, Skydive or third-party models.
3. In a logged-in Mac session, run `./test.sh` for generated Vision and speech-buffer checks.
4. For UI changes, use the [packaged checks](docs/testing.md) and try both a narrow Direct window and a full Follow window.

## Where to work

| Concern | Source |
| --- | --- |
| Window lifecycle, menu bar and cancellation | [App.swift](Sources/App.swift), [Reader.swift](Sources/Reader.swift) |
| Visible controls and area selection | [ReaderView.swift](Sources/ReaderView.swift), [Picker.swift](Sources/Picker.swift) |
| Voice settings, preferences and presets | [VoiceSettingsView.swift](Sources/VoiceSettingsView.swift), [VoiceSettings.swift](Sources/VoiceSettings.swift) |
| Local model verification and blending | [VoiceModel.swift](Sources/VoiceModel.swift), [VoiceTable.swift](Sources/VoiceTable.swift) |
| Skydive ownership and recognition | [FollowCapture.swift](Sources/FollowCapture.swift) |
| Partial words, stability and repeat suppression | [FollowWatch.swift](Sources/FollowWatch.swift) |
| Manual region recognition | [Capture.swift](Sources/Capture.swift), [OCR.swift](Sources/OCR.swift), [Monitor.swift](Sources/Monitor.swift) |
| Speech and streaming | [Speech.swift](Sources/Speech.swift), [Kokoro.swift](Sources/Kokoro.swift), [SpeechStream.swift](Sources/SpeechStream.swift) |
| Fixtures and regression checks | [Tests](Tests) |
| Installation and public source archives | [Install.command](Install.command), [installer check](Tools/check-install.sh), [release guide](docs/releasing.md) |

## Changes worth testing

- If recognition changes, include an unrelated-window case, an ambiguous overlay and the same words at two positions. Keep the owner check and the isolated-window capture. Never fall back to reading the desktop.
- If playback changes, trigger Stop during preparation, synthesis and queued playback. A late callback must stay silent after restart.
- For a latency improvement, compare the words attached to played buffers with the final text. State where timing starts and ends. A submitted sentence is not evidence that sound reached a speaker.
- Keep screenshots, recordings, private paths, credentials, models and built apps out of the repository. Use generated test inputs. For a privacy concern, read [SECURITY.md](SECURITY.md).

Keep pull requests focused on one change. Include the test commands you ran and identify checks that require hardware or permissions you did not have. Contributions use the project’s [MIT License](LICENSE).
