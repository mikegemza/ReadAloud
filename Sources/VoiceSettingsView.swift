import SwiftUI
import AppKit


// Use the property wrapper available in the standalone Apple developer tools.
private typealias ViewState<Value> = SwiftUI.State<Value>
struct KokoroPicker: View {
    @Bindable var reader: Reader
    private var mixes: [VoiceBlend] {
        var values = [VoiceBlend()]
        for mix in reader.preferences.presets.map(\.blend) + [reader.preferences.lastMix] {
            if !values.contains(mix) { values.append(mix) }
        }
        return values
    }

    var body: some View {
        Picker("Kokoro voice", selection: $reader.kokoroVoice) {
            Section("Blends") {
                ForEach(mixes, id:\.self) { mix in
                    let name = reader.preferences.presets.first { $0.blend == mix }?.name
                    Text(mix == VoiceBlend() ? mix.title : name ?? mix.title)
                        .tag(KokoroVoice.mix(mix)).disabled(!reader.blendAvailable)
                }
            }
            ForEach(["US","UK"], id:\.self) { region in
                Section(region == "US" ? "American English" : "British English") {
                    ForEach(Speaker.allCases.filter { $0.region == region }) { speaker in
                        Text(speaker.name).tag(KokoroVoice.solo(speaker))
                    }
                }
            }
        }
    }
}

struct VoiceSettingsView: View {
    enum Tab: String, CaseIterable {
        case voice = "Voice", blends = "Blends", models = "Models"
    }

    @Bindable var reader: Reader
    @ViewState private var tab: Tab
    @ViewState private var name = ""
    @ViewState private var editing: BlendPreset?
    @ViewState private var naming = false
    @ViewState private var deleting: BlendPreset?
    @ViewState private var confirmRemoval = false
    @ViewState private var reset = false
    @Environment(\.colorScheme) private var scheme
    let close: () -> Void

    init(reader: Reader, start: Tab = .voice, close: @escaping () -> Void) {
        self.reader = reader
        _tab = State(initialValue:start)
        self.close = close
    }

    private var accent: Color { scheme == .dark ? Color(red:0.65,green:0.64,blue:1) : Color(red:0.30,green:0.28,blue:0.79) }
    private var other: Color { scheme == .dark ? .mint : Color(red:0,green:0.46,blue:0.46) }
    private var mix: VoiceBlend { reader.preferences.lastMix }
    private var activeMix: Bool { reader.engine == .kokoro && reader.kokoroVoice == .mix(mix) }
    private var footer: String {
        if reader.monitoring { return "Stop watching to change voice settings." }
        if reader.checkingEngines { return "Checking local voices and files…" }
        if reader.speaking { return "Settings unlock when speech ends." }
        if let note = reader.fallbackNote { return note }
        if reader.warmingVoice { return "Warming the local voice…" }
        if reader.previewing { return reader.generating ? "Preparing the sample…" : "Playing a sample…" }
        return "Changes are saved on this Mac."
    }

    var body: some View {
        VStack(spacing:0) {
            Picker("Settings section", selection:$tab) {
                ForEach(Tab.allCases, id:\.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).controlSize(.large)
            .frame(width:340).padding(.vertical,17)
            ScrollView {
                VStack(alignment:.leading, spacing:14) {
                    switch tab {
                    case .voice: voicePage
                    case .blends: blendPage
                    case .models: modelsPage
                    }
                }
                .frame(maxWidth:.infinity,alignment:.leading)
                .padding(.horizontal,24).padding(.bottom,14)
            }
            Divider()
            HStack(spacing:10) {
                Text(footer).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:2)
                if tab != .models || reader.previewing {
                    Button { reader.preview() } label: {
                        Label(reader.previewing ? "Stop" : "Preview voice",
                              systemImage:reader.previewing ? "stop.fill" : "play.fill")
                    }
                    .disabled(reader.monitoring || reader.speaking || !reader.hasVoice ||
                              (tab == .blends && !activeMix && !reader.previewing))
                }
                Button("Done", action:close).buttonStyle(.borderedProminent).keyboardShortcut(.cancelAction)
            }
            .controlSize(.large).padding(.horizontal,24).frame(height:62)
        }
        .frame(width:544,height:548)
        .background(Color(nsColor:.windowBackgroundColor))
        .tint(accent)
        .sheet(isPresented:$naming) { nameSheet }
        .alert("Delete this preset?", isPresented:Binding(get:{ deleting != nil },
                    set:{ if !$0 { deleting = nil } }), presenting:deleting) { item in
            Button("Delete",role:.destructive) { reader.deletePreset(item.id) }
            Button("Cancel",role:.cancel) {}
        } message: { item in
            Text("“\(item.name)” will leave your preset list. The current voice will stay the same.")
        }
        .alert("Reset voice settings?",isPresented:$reset) {
            Button("Reset") { reader.resetVoiceSettings() }
            Button("Cancel",role:.cancel) {}
        } message: { Text("Restore the default voice, speed and Follow options. Keep your models and saved blends.") }
        .alert("Move the imported model to Trash?",isPresented:$confirmRemoval) {
            Button("Move to Trash",role:.destructive) { reader.manageModel(.remove) }
            Button("Cancel",role:.cancel) {}
        } message: { Text("This removes only Read Aloud’s imported copy. Your archive and presets stay intact.") }
    }

    private func heading(_ title:String, _ subtitle:String, icon:String) -> some View {
        HStack(spacing:12) {
            Image(systemName:icon).font(.system(size:21,weight:.medium)).foregroundStyle(accent)
                .frame(width:44,height:44).background(accent.opacity(0.10),in:RoundedRectangle(cornerRadius:13))
            VStack(alignment:.leading,spacing:3) {
                Text(title).font(.system(size:18,weight:.semibold,design:.rounded))
                Text(subtitle).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment:.leading,spacing:12,content:content)
            .padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(scheme == .dark ? Color.white.opacity(0.06) : .white.opacity(0.9),
                        in:RoundedRectangle(cornerRadius:15))
            .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(.secondary.opacity(0.12)))
    }

    @ViewBuilder private var voicePage: some View {
        heading("Reading voice","One voice for Direct, Screen OCR and Follow.",icon:"waveform")
        card {
            HStack {
                Text("Engine")
                Spacer()
                Picker("Engine", selection:Binding(get:{ reader.engine },set:reader.chooseEngine)) {
                    Text("Apple Speech").tag(SpeechEngine.apple).disabled(reader.voices.isEmpty)
                    Text("Kokoro v1.0").tag(SpeechEngine.kokoro).disabled(!reader.kokoroAvailable)
                }.labelsHidden().pickerStyle(.segmented).frame(width:280)
            }
            Divider()
            HStack {
                Text("Voice")
                Spacer()
                if reader.engine == .kokoro {
                    KokoroPicker(reader:reader).labelsHidden().frame(width:280)
                } else {
                    Picker("Apple voice",selection:$reader.selectedID) {
                        if reader.voices.isEmpty { Text("No English voices").tag("") }
                        ForEach(reader.voices,id:\.identifier) { item in
                            let quality = item.quality == .premium ? " · Premium" : item.quality == .enhanced ? " · Enhanced" : ""
                            Text("\(item.name) · \(item.language.dropFirst(3))\(quality)").tag(item.identifier)
                        }
                    }.labelsHidden().frame(width:280)
                }
            }
            HStack {
                Text("Speed").frame(width:72,alignment:.leading)
                Slider(value:$reader.rate,in:0.7...1.4,step:0.05).accessibilityLabel("Reading speed")
                Text(String(format:"%.2f×",reader.rate)).monospacedDigit().frame(width:52,alignment:.trailing)
            }
        }.disabled(reader.settingsLocked)

        card {
            Text("Follow").font(.headline)
            HStack {
                Text("Speak on first scan")
                Spacer()
                Toggle("Speak on first scan",isOn:$reader.speakOnFirstScan).labelsHidden()
                    .help("May speak incomplete words. Turn off for three matching scans.")
            }
            if reader.model.ready {
                HStack {
                    Text("Prewarm Kokoro for first-scan speech")
                    Spacer()
                    Toggle("Prewarm Kokoro",isOn:$reader.prewarmEnabled).labelsHidden()
                }.disabled(!reader.speakOnFirstScan || !reader.kokoroAvailable)
            }
            Text(reader.speakOnFirstScan ? "Faster starts can include unfinished words or corrections." :
                 "Waits for three matching reads before speaking.").font(.caption).foregroundStyle(.secondary)
        }.toggleStyle(.switch).disabled(reader.settingsLocked)
        HStack {
            Button("Reset defaults…") { reset = true }.disabled(reader.settingsLocked)
            Spacer()
            Button(reader.kokoroAvailable ? "Mix two voices" : "Manage models") {
                tab = reader.kokoroAvailable ? .blends : .models
            }.buttonStyle(.link)
        }
    }

    private func speaker(_ first: Bool) -> some View {
        let choice = first ? mix.first : mix.second
        return VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(first ? "Voice A" : "Voice B").foregroundStyle(.secondary)
                Spacer()
                Text("\(first ? mix.percent : 100 - mix.percent)%").monospacedDigit().fontWeight(.semibold)
                    .foregroundStyle(first ? accent : other)
            }
            Picker(first ? "Voice A" : "Voice B",selection:Binding(get:{ choice },set:{ selected in
                var next = mix
                if first { next.first = selected } else { next.second = selected }
                reader.useBlend(next)
            })) {
                ForEach(Speaker.allCases) { s in
                    Text(s.label).tag(s).disabled(s == (first ? mix.second : mix.first))
                }
            }.labelsHidden().frame(maxWidth:.infinity)
        }
    }

    @ViewBuilder private var blendPage: some View {
        heading("Voice mixer","Blend two English voices from Kokoro v1.0.",icon:"slider.horizontal.3")
        if !reader.kokoroAvailable || !reader.blendAvailable {
            card {
                Text("Kokoro is required for voice blending.").font(.headline)
                Text("Apple voices work individually. To mix voices, enable a verified Kokoro model.")
                    .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Button("Manage models") { tab = .models }
            }
        } else {
            card {
                HStack(alignment:.bottom,spacing:12) {
                    speaker(true)
                    Button {
                        reader.useBlend(VoiceBlend(first:mix.second,second:mix.first,percent:100-mix.percent))
                    } label: { Image(systemName:"arrow.left.arrow.right") }.help("Swap voices and their weights")
                    speaker(false)
                }
                HStack(spacing:12) {
                    Slider(value:Binding(get:{ Double(100-mix.percent) },set:{ value in
                        var next = mix
                        next.percent = 100 - Int(value.rounded())
                        reader.useBlend(next)
                    }),in:0...100)
                    .accessibilityLabel("Voice B percentage")
                    .accessibilityValue("\(100-mix.percent)% \(mix.second.name)")
                    Button("50 / 50") { var next = mix; next.percent = 50; reader.useBlend(next) }
                }
                Divider()
                HStack {
                    if activeMix {
                        Label(reader.currentPreset?.name ?? "Active blend",systemImage:"checkmark.circle.fill")
                            .lineLimit(1).foregroundStyle(other)
                    } else {
                        Button("Use this blend") { reader.useBlend(mix) }.buttonStyle(.borderedProminent)
                    }
                    Spacer()
                    Button("Save as preset…") { beginNaming(nil) }.disabled(!activeMix)
                }
            }.disabled(reader.settingsLocked)
        }

        card {
            Text("Presets").font(.headline)
            presetRow("Fable + George", blend:VoiceBlend(), saved:nil)
            ForEach(reader.preferences.presets) { item in
                Divider()
                presetRow(item.name, blend:item.blend, saved:item)
            }
        }.disabled(reader.settingsLocked || !reader.kokoroAvailable || !reader.blendAvailable)
    }

    private func presetRow(_ title:String, blend:VoiceBlend, saved:BlendPreset?) -> some View {
        HStack {
            VStack(alignment:.leading,spacing:2) {
                Text(title).fontWeight(.medium).lineLimit(1)
                Text("\(blend.first.name) \(blend.percent)% · \(blend.second.name) \(100-blend.percent)%")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if activeMix && mix == blend {
                Image(systemName:"checkmark.circle.fill").foregroundStyle(accent).accessibilityLabel("Selected")
            } else {
                Button("Use") { reader.useBlend(blend) }.accessibilityLabel("Use \(title)")
            }
            if let saved {
                Menu {
                    Button("Rename…") { beginNaming(saved) }
                    Button("Replace with current blend") { reader.savePreset(saved.name,replacing:saved.id) }
                        .disabled(!activeMix || mix == saved.blend)
                    Divider()
                    Button("Delete…",role:.destructive) { deleting = saved }
                } label: { Image(systemName:"ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Edit \(title)")
            }
        }
    }

    private func beginNaming(_ item: BlendPreset?) {
        editing = item
        name = item?.name ?? ""
        naming = true
    }

    private var nameSheet: some View {
        let cleaned = BlendPreset.clean(name)
        let exists = reader.preferences.presets.contains {
            $0.id != editing?.id && $0.name.caseInsensitiveCompare(cleaned) == .orderedSame
        }
        return VStack(alignment:.leading,spacing:14) {
            Text(editing == nil ? "Save a voice preset" : "Rename preset").font(.headline)
            Text((editing?.blend ?? mix).title).foregroundStyle(.secondary)
            TextField("Preset name",text:$name)
                .onChange(of:name) { _,value in name = String(value.prefix(36)) }
            if exists { Text("Choose a unique name.").foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Cancel") { naming = false }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if reader.savePreset(cleaned,replacing:editing?.id, renaming:editing != nil) { naming = false }
                }.keyboardShortcut(.defaultAction).disabled(cleaned.isEmpty || exists || reader.settingsLocked)
            }
        }.padding(22).frame(width:350)
    }

    @ViewBuilder private var modelsPage: some View {
        heading("Local models","Speech stays on this Mac.",icon:"externaldrive")
        card {
            HStack {
                Text("Apple Speech").font(.headline)
                Spacer()
                Text("\(reader.voices.count) installed English voices").foregroundStyle(.secondary)
            }
            Text("macOS manages these voices. Refresh after adding a system voice.")
                .font(.callout).foregroundStyle(.secondary)
        }
        card {
            HStack {
                Text("Kokoro v1.0").font(.headline)
                Spacer()
                if reader.checkingEngines { ProgressView().controlSize(.small) }
                else if reader.model.ready {
                    Toggle("Enabled",isOn:Binding(get:{ reader.preferences.kokoroEnabled },
                                                 set:reader.enableKokoro)).toggleStyle(.switch)
                }
            }
            if reader.checkingEngines {
                Text("Checking model files…").foregroundStyle(.secondary)
            } else {
                switch reader.model {
                case .appleOnly:
                    Text("This build includes Apple Speech only. Use the Kokoro build for custom blends.")
                        .fixedSize(horizontal:false,vertical:true)
                    Text("Build on Apple silicon with ./build.sh --kokoro followed by your local archive folder.")
                        .font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                case .missing:
                    Text("Choose the 350 MB kokoro.tar.bz2 archive. Read Aloud verifies it and imports a local copy.")
                        .fixedSize(horizontal:false,vertical:true)
                    Button("Import local model…", action:importArchive)
                case .verified(let bytes):
                    Label("Verified · \(ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file)) of model data",
                          systemImage:"checkmark.shield.fill").foregroundStyle(other)
                    Text(VoiceModel.current.managedRoot == nil ?
                         "Included with the app. Disable to unload it without changing the signed bundle." :
                         "Imported into Application Support. The original archive is unchanged.")
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    HStack {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([VoiceModel.current.assets]) }
                        Spacer()
                        if reader.engine == .kokoro {
                            Label("In use",systemImage:"waveform").foregroundStyle(other)
                        } else if reader.kokoroAvailable {
                            Button("Use Kokoro") { reader.chooseEngine(.kokoro); tab = .voice }
                        }
                    }
                case .damaged:
                    Label("Verification failed. Kokoro is unavailable.",systemImage:"exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Text(VoiceModel.current.managedRoot == nil ? "Rebuild with the verified local archives." :
                          "Remove the damaged copy and import the verified archive again.")
                }
                if VoiceModel.current.managedRoot != nil && reader.model != .missing {
                    Button("Remove local copy…",role:.destructive) { confirmRemoval = true }
                }
                if let message = reader.modelMessage {
                    Text(message).font(.callout).fixedSize(horizontal:false,vertical:true)
                }
            }
        }.disabled(reader.settingsLocked)
        HStack {
            Button("Refresh & verify") { reader.manageModel(.verify) }.disabled(reader.settingsLocked)
            Spacer()
            Text("Read Aloud " + Reader.version).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func importArchive() {
        let panel = NSOpenPanel()
        panel.title = "Choose Kokoro v1.0"
        panel.message = "Select the local kokoro.tar.bz2 file. Only the verified v1.0 archive is supported."
        panel.prompt = "Import"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { reader.manageModel(.install(url)) }
    }
}
