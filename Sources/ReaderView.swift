import SwiftUI
import AVFoundation

struct ReaderView: View {
    @Bindable var reader: Reader
    @FocusState private var editing: Bool
    @Environment(\.colorScheme) private var scheme
    private var accent: Color {
        scheme == .dark ? Color(red: 0.62, green: 0.66, blue: 1) : Color(red: 0.29, green: 0.28, blue: 0.80)
    }
    private var card: Color { scheme == .dark ? .white.opacity(0.055) : .white.opacity(0.90) }

    var body: some View {
        Group {
            if reader.mode == .direct { compact } else { screenOCR }
        }
        .onAppear { editing = reader.mode == .direct }
        .onChange(of: reader.mode) { _, mode in
            editing = mode == .direct
            reader.showVoice = false
            reader.window?.titleVisibility = mode == .direct ? .visible : .hidden
        }
        .tint(accent)
    }

    private var modes: some View {
        Picker("Input mode", selection: $reader.mode) {
            Text(reader.mode == .direct ? "Direct" : "Direct text").tag(Reader.Mode.direct)
            Text(reader.mode == .direct ? "OCR" : "Screen OCR").tag(Reader.Mode.ocr)
            Text("Follow").tag(Reader.Mode.follow)
        }.pickerStyle(.segmented).labelsHidden()
            .controlSize(reader.mode == .direct ? .small : .regular)
    }

    private var compact: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                modes.frame(width: 188)
                Spacer(minLength: 0)
                settingsButton
                Button { reader.showVoice.toggle() } label: {
                    HStack(spacing: 4) {
                        Text("Voice")
                        Image(systemName: reader.showVoice ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                }
                .buttonStyle(.borderless)
                .help("Speech settings · " + reader.engine.rawValue)
                .accessibilityLabel("Voice and speed")
                .accessibilityValue(reader.showVoice ? "Expanded" : "Collapsed")
            }.frame(height: 24)
            editor
            directControl
            if reader.showMarked {
                Divider()
                MarkedPanel(reader: reader)
            }
            if reader.showVoice {
                Divider()
                sound
            }
        }
        .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 9)
        .frame(width: 300)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var screenOCR: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            modes
            VStack(spacing: 0) {
                if reader.mode == .follow {
                    HStack(spacing: 12) {
                        Image(systemName: "text.viewfinder").font(.title).foregroundStyle(accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Follow Skydive").fontWeight(.semibold)
                            Text("One visible note at a time, with or without a background.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }.padding(16)
                } else { areaRow }
                Divider().padding(.horizontal, 16)
                sound
            }
            .background(card, in: RoundedRectangle(cornerRadius: 17))
            .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.primary.opacity(0.08)))
            VStack(spacing: 10) {
                if reader.mode == .follow { followControls }
                else { notice; mainControl }
            }
            HStack(spacing: 5) {
                Image(systemName: "lock.fill")
                Text("On this Mac only  ·  No saved replies")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 22).padding(.top, 10).padding(.bottom, 19)
        .frame(width: 428)
        .background {
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                LinearGradient(colors: [accent.opacity(0.09), .clear], startPoint: .topLeading, endPoint: .center)
            }.ignoresSafeArea()
        }
    }

    private var settingsButton: some View {
        Button { reader.openSettings?() } label: {
            Image(systemName:"gearshape").frame(width:22, height:22)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Voice & Models")
        .help("Voice & Models  ⌘,")
    }

    private var header: some View {
        HStack(spacing: 9) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().interpolation(.high).frame(width: 56, height: 56)
                .padding(.leading, -5).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Read Aloud").font(.system(size: 22, weight: .bold, design: .rounded))
                Text(reader.mode == .follow ? "Skydive · " + Reader.version : "Screen OCR").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                Circle().fill((reader.monitoring || reader.speaking) ? Color.green : Color.secondary).frame(width: 7, height: 7)
                Text(reader.monitoring ? "Watching" : reader.speaking ? "Speaking" : "Idle").font(.system(size: 12, weight: .medium))
            }
            .padding(.vertical, 5).padding(.horizontal, 10)
            .background(((reader.monitoring || reader.speaking) ? Color.green : Color.secondary).opacity(0.11), in: Capsule())
            settingsButton
        }
    }

    @ViewBuilder private var followControls: some View {
        let watch = reader.follow
        Toggle("Speak on first scan · Experimental", isOn: $reader.speakOnFirstScan)
            .disabled(reader.settingsLocked)
        Text(reader.speakOnFirstScan ? "May speak partial or incorrect text before it settles." :
                "Waits for three matching scans before speaking.")
            .font(.caption).foregroundStyle(.secondary)
        let hint = reader.warmingVoice ? "Warming the local voice…" :
            "Reads visible Skydive notes anywhere on screen. Other Skydive annotations can also be spoken."
        Text(watch.status.isEmpty ? hint : watch.status + (watch.active ? "  \(watch.count) sent to speech." : ""))
            .font(.system(size: 12)).lineSpacing(2)
            .foregroundStyle(!watch.active && !watch.status.isEmpty ? Color.orange : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        Button {
            if watch.active { reader.stop() } else { reader.startFollowing() }
        } label: {
            Label(watch.active ? "Stop following" : "Start following",
                  systemImage: watch.active ? "stop.fill" : "play.fill")
                .font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 30)
        }.buttonStyle(.borderedProminent).controlSize(.large)
            .tint(watch.active ? Color.red : Color(red: 0.30, green: 0.29, blue: 0.81))
            .disabled(!watch.active && !reader.hasVoice)
    }

    private var editor: some View {
        TextEditor(text: $reader.reply)
            .font(.system(size: 14))
            .autocorrectionDisabled()
            .focused($editing)
            .accessibilityLabel("Reply")
            .scrollContentBackground(.hidden)
            .padding(4)
            .frame(height: 66)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(editing ? accent.opacity(0.7) : .secondary.opacity(0.28)))
            .overlay(alignment: .topLeading) {
                if reader.reply.isEmpty {
                    Text(reader.checkingEngines ? "Checking local voices…" :
                         !reader.hasVoice ? "No speech voice available" : "Enter reply…")
                        .font(.system(size: 14)).foregroundStyle(.secondary)
                        .padding(.horizontal, 10).padding(.top, 4)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }

    private var directControl: some View {
        HStack(spacing: 8) {
            Button("Clear") {
                reader.stopPlayback()
                reader.reply = ""
                editing = true
            }.buttonStyle(.link).disabled(reader.reply.isEmpty).frame(width: 45)
            Button {
                if reader.marked.active { reader.marked.stop() }
                else { reader.stopPlayback() }
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }.disabled(!reader.speaking && !reader.previewing && !reader.marked.active)
            Button { reader.speak() } label: {
                Label(reader.generating ? "Preparing…" : "Speak  ⌘↩",
                      systemImage: reader.generating ? "hourglass" : "speaker.wave.2.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent)
                .accessibilityLabel("Speak")
                .tint(Color(red: 0.30, green: 0.29, blue: 0.81))
                .disabled(!reader.canSpeak)
        }
        .frame(height: 28)
    }

    private var areaRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "viewfinder")
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(accent)
                .frame(width: 36, height: 36)
                .background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text("Manual reading area").fontWeight(.semibold)
                if let area = reader.region {
                    Text("\(Int(area.selection.width)) × \(Int(area.selection.height)) pt  ·  \(area.displayName)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                } else {
                    Text("No area selected").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button(reader.region == nil ? "Select area…" : "Change…") { reader.selectArea() }
                .controlSize(.regular).disabled(reader.running)
                .keyboardShortcut("r", modifiers: [.command])
        }.padding(16)
    }

    private var sound: some View {
        VStack(spacing: reader.mode == .direct ? 8 : 14) {
            if let note = reader.fallbackNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Text("Engine").fontWeight(.medium).frame(width: 46, alignment: .leading)
                Picker("Speech engine", selection: Binding(get: { reader.engine }, set: reader.chooseEngine)) {
                    Text("Apple Speech").tag(SpeechEngine.apple)
                    if reader.kokoroAvailable { Text("Kokoro v1.0").tag(SpeechEngine.kokoro) }
                }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading).disabled(reader.settingsLocked)
            }
            HStack(spacing: 8) {
                Text("Voice").fontWeight(.medium).frame(width: 46, alignment: .leading)
                Group {
                    if reader.engine == .kokoro {
                        KokoroPicker(reader: reader)
                    } else {
                        Picker("Voice", selection: $reader.selectedID) {
                            if reader.voices.isEmpty { Text("Unavailable").tag("") }
                            ForEach(reader.voices, id: \.identifier) { voice in
                                Text(voiceLabel(voice)).tag(voice.identifier)
                            }
                        }
                    }
                }.labelsHidden().frame(minWidth: 0, maxWidth: .infinity).disabled(reader.settingsLocked)
                Button { reader.preview() } label: {
                    if reader.engine == .kokoro && reader.mode == .direct {
                        Text(reader.previewing ? "Stop" : "Test")
                    } else {
                        Label(reader.previewing ? "Stop" : "Test", systemImage: reader.previewing ? "stop.fill" : "speaker.wave.2.fill")
                            .frame(minWidth: 58)
                    }
                }
                .help("Hear a sample without screen access")
                .disabled(reader.monitoring || reader.speaking || !reader.hasVoice)
            }
            HStack(spacing: 10) {
                Text("Speed").fontWeight(.medium).frame(width: 46, alignment: .leading)
                Slider(value: $reader.rate, in: 0.7...1.4, step: 0.05) {
                    Text("Speech speed")
                }.labelsHidden().disabled(reader.settingsLocked)
                Text(String(format: "%.2f×", reader.rate))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
            }
        }.padding(reader.mode == .direct ? 2 : 16)
    }

    private func voiceLabel(_ voice: AVSpeechSynthesisVoice) -> String {
        let quality = voice.quality == .premium ? "Premium" : (voice.quality == .enhanced ? "Enhanced" : "")
        let suffix = quality.isEmpty || voice.name.localizedCaseInsensitiveContains(quality) ? "" : " \(quality)"
        return "\(voice.name)\(suffix) · \(voice.language.dropFirst(3))"
    }

    private var notice: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: reader.issue != nil ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(reader.issue != nil ? .orange : accent)
            Text(message).font(.system(size: 12)).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.foregroundStyle(.secondary).frame(height: 52, alignment: .center)
    }

    private var message: String {
        switch reader.issue {
        case .permission:
            return "Screen access is off. In System Settings → Privacy & Security → Screen & System Audio Recording, add Read Aloud. Then reopen the app."
        case .display:
            return "Your displays changed. Select the reply area again before starting."
        case .overlap:
            return "Move the reader and Voice & Models windows away from the selected area, then start again."
        case .capture:
            return "Reading stopped. Check screen access, make the reply visible and try selecting the area again."
        case .voice:
            return "No supported voice is available on this Mac."
        case nil:
            if reader.running {
                let summary = reader.count == 0 ? "Waiting for steady text." :
                    "\(reader.count) \(reader.count == 1 ? "passage" : "passages") sent to speech."
                return "\(summary) Stop here or click the stop icon in the menu bar."
            }
            if reader.region == nil {
                return "Select only the reply text. Anything that appears in the box could be read aloud."
            }
            return "Screen recording access is required. Start reads the text already visible, then watches for changes."
        }
    }

    private var mainControl: some View {
        Button {
            if reader.running { reader.stop() } else { reader.start() }
        } label: {
            Label(reader.running ? "Stop reading" : "Start reading",
                  systemImage: reader.running ? "stop.fill" : "play.fill")
                .font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 30)
        }.buttonStyle(.borderedProminent).controlSize(.large)
            .tint(reader.running ? Color.red : Color(red: 0.30, green: 0.29, blue: 0.81))
            .disabled(!reader.running && (reader.region == nil || !reader.hasVoice))

    }
}
