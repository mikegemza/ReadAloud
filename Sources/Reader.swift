import AppKit
import AVFoundation
import Observation

@MainActor @Observable
final class Reader {
    static let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.7.0"
    enum Mode { case direct, ocr, follow }
    var mode: Mode = .direct {
        willSet { if newValue != mode { stop() } }
        didSet {
            if mode == .follow && !DirectCheck.enabled && !PickerCheck.enabled {
                // Synthetic only. Start still checks permission before any scan.
                Task { try? await FollowPreparation.shared.prepare() }
                prewarm()
            }
        }
    }
    var reply = ""
    var showVoice = false
    var showMarked = false
    let marked = MarkedWatch()
    let follow = FollowWatch()
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored var openSettings: (() -> Void)?
    private(set) var preferences: VoiceSettings {
        didSet { if preferences != oldValue { preferences.save(to: defaults) } }
    }
    var speakOnFirstScan: Bool {
        get { preferences.firstScan }
        set { guard !settingsLocked else { return }; preferences.firstScan = newValue; prewarm() }
    }
    var prewarmEnabled: Bool {
        get { preferences.prewarm }
        set { guard !settingsLocked else { return }; preferences.prewarm = newValue; prewarm() }
    }
    @ObservationIgnored private var streaming = false
    @ObservationIgnored private var stream: SpeechStream?
    @ObservationIgnored private var warmup: Task<Void, Never>?
    @ObservationIgnored private var warmRate: Double?
    @ObservationIgnored private var unplayedOpening = false
    private(set) var warmingVoice = false
    @ObservationIgnored private var waiting: [String] = []
    var monitoring: Bool { running || marked.active || follow.active }
    private(set) var model: ModelState = .appleOnly
    private(set) var modelMessage: String?
    private(set) var checkingEngines = false
    private var runtimeFailed = false
    var kokoroAvailable: Bool { model.ready && preferences.kokoroEnabled && !runtimeFailed }
    var settingsLocked: Bool { monitoring || speaking || previewing || checkingEngines }
    private(set) var fallbackNote: String?
    private(set) var engine = SpeechEngine.apple
    private(set) var blendAvailable = true
    // Key-path bindings avoid a Swift 6.3 compiler crash when adapting a
    // main-actor setter to SwiftUI's generic Binding initializer.
    var selectedEngine: SpeechEngine {
        get { engine }
        set { chooseEngine(newValue) }
    }
    var kokoroEnabled: Bool {
        get { preferences.kokoroEnabled }
        set { enableKokoro(newValue) }
    }
    var mixerBlend: VoiceBlend {
        get { preferences.lastMix }
        set { useBlend(newValue) }
    }
    var mixerBalance: Double {
        get { Double(100 - mixerBlend.percent) }
        set { mixerBlend.percent = 100 - Int(newValue.rounded()) }
    }
    var kokoroVoice: KokoroVoice {
        get { preferences.voice }
        set {
            guard !settingsLocked, newValue.blend?.valid != false else { return }
            preferences.voice = newValue
            if let mix = newValue.blend { preferences.lastMix = mix }
            fallbackNote = nil
            issue = hasVoice ? nil : .voice
            prewarm(debounce:true)
        }
    }
    var hasVoice: Bool {
        guard !checkingEngines else { return false }
        return engine == .kokoro ? kokoroAvailable && (kokoroVoice.blend == nil || blendAvailable) : voice != nil
    }
    private(set) var generating = false
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var pending: [String] = []
    private struct Draft {
        let text: String
        let voice: KokoroVoice
        let speed: Float
        let job: Task<Data, Error>
    }
    @ObservationIgnored private var draft: Draft?
    @ObservationIgnored private var rendering: Task<Data, Error>?
    #if LATENCY_CHECK
    var preparingDraft: Bool { draft != nil }
    var bufferedChunks: Int { stream?.outstanding ?? 0 }
    #endif
    var kokoroPlaying: Bool { player?.isPlaying == true || stream?.playing == true }
    var renderedDuration: Double { player?.duration ?? 0 }

    func chooseEngine(_ choice: SpeechEngine) {
        guard choice == .apple || kokoroAvailable, !settingsLocked else { return }
        preferences.engine = choice
        fallbackNote = nil
        guard choice != engine else { return }
        stopPlayback()
        engine = choice
        prewarm()
        issue = hasVoice ? nil : .voice
    }

    // Warm only the chosen local voice, with synthetic input. Starting a watch
    // never waits on this task before beginning capture. The actor serializes
    // any cold model load with real requests.
    func prewarm(debounce: Bool = false) {
        warmup?.cancel()
        warmingVoice = false
        warmRate = nil
        guard prewarmEnabled, mode == .follow, speakOnFirstScan, engine == .kokoro, hasVoice else { return }
        let speaker = kokoroVoice, speed = rate
        warmingVoice = true
        warmup = Task { [weak self] in
            if debounce {
                do { try await Task.sleep(for:.milliseconds(300)) } catch { return }
            }
            let hz = try? await Kokoro.shared.prewarm(voice: speaker, rate: speed)
            guard !Task.isCancelled else { return }
            self?.warmRate = hz
            self?.warmingVoice = false
        }
    }

    private(set) var speaking = false
    var canSpeak: Bool {
        mode == .direct && hasVoice && !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private(set) var voices = [AVSpeechSynthesisVoice]()
    var selectedID: String {
        get { preferences.appleID }
        set {
            guard !settingsLocked, voices.contains(where: { $0.identifier == newValue }) else { return }
            preferences.appleID = newValue
        }
    }
    var rate: Float {
        get { preferences.rate }
        set {
            guard !settingsLocked, newValue.isFinite else { return }
            preferences.rate = max(0.7, min(1.4, (newValue * 20).rounded()/20))
        }
    }
    private(set) var region: Region?
    private(set) var running = false
    private(set) var issue: Monitor.Issue?
    private(set) var count = 0
    private(set) var previewing = false

    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored weak var settingsWindow: NSWindow?

    func obscures(_ rectangle: CGRect) -> Bool {
        [window, settingsWindow].compactMap { $0 }.contains {
            $0.isVisible && !$0.isMiniaturized && $0.frame.intersects(rectangle)
        }
    }
    @ObservationIgnored private let picker = RegionPicker()
    @ObservationIgnored private let synth = AVSpeechSynthesizer()
    @ObservationIgnored private var playbackJob: Task<Void, Never>?
    @ObservationIgnored var didChangeRunning: ((Bool) -> Void)?
    @ObservationIgnored private lazy var monitor = Monitor(input: Monitor.Input(
        allowed: { CGPreflightScreenCaptureAccess() },
        valid: { [weak self] area in
            guard area.currentScreen != nil else { return .display }
            if self?.obscures(area.desktopRect) == true { return .overlap }
            return nil
        }, read: { area in try await Capture.read(area) }
    ), silence: { [weak self] in self?.synth.stopSpeaking(at: .immediate) })

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        preferences = VoiceSettings.load(from: defaults)
        manageModel(.verify)
    }

    enum ModelAction { case verify, install(URL), remove }

    func manageModel(_ action: ModelAction) {
        guard !settingsLocked else { return }
        checkingEngines = true
        warmup?.cancel()
        modelMessage = nil
        voices = Speech.voices()
        if voice == nil { preferences.appleID = Speech.preferredID(in: voices) }
        Task { [weak self] in
            let service = Kokoro.shared
            var message: String?
            var installed = false
            do {
                switch action {
                case .verify: await service.unload()
                case .install(let url):
                    try await service.install(from:url)
                    installed = true
                    message = "Kokoro is ready. Select it in Voice to listen."
                case .remove:
                    try await service.remove()
                    message = "Moved the local model to Trash."
                }
            } catch {
                message = "Couldn’t update the model. Check the archive version and available disk space."
            }
            let state = await service.inspect()
            guard let self else { return }
            model = state
            modelMessage = message
            runtimeFailed = false
            blendAvailable = true
            checkingEngines = false
            if installed && state.ready { preferences.kokoroEnabled = true }
            engine = kokoroAvailable && (preferences.engine == .kokoro || voice == nil) ? .kokoro : .apple
            if preferences.engine == .kokoro && !kokoroAvailable {
                fallbackNote = voice == nil ? "Speech unavailable" : "Kokoro unavailable. Using Apple Speech."
            } else { fallbackNote = nil }
            issue = hasVoice ? nil : .voice
            prewarm()
        }
    }

    func enableKokoro(_ enabled: Bool) {
        guard !settingsLocked, model.ready else { return }
        preferences.kokoroEnabled = enabled
        if !enabled {
            chooseEngine(.apple)
            Task { await Kokoro.shared.unload() }
        } else if voice == nil { chooseEngine(.kokoro) }
    }

    var currentPreset: BlendPreset? {
        preferences.presets.first { $0.blend == kokoroVoice.blend }
    }

    func useBlend(_ blend: VoiceBlend) {
        guard !settingsLocked, kokoroAvailable, blendAvailable, blend.valid else { return }
        chooseEngine(.kokoro)
        kokoroVoice = .mix(blend)
    }

    @discardableResult func savePreset(_ name: String, replacing id: UUID? = nil, renaming: Bool = false) -> Bool {
        let label = BlendPreset.clean(name)
        let blend = renaming ? preferences.presets.first(where: { $0.id == id })?.blend : kokoroVoice.blend
        guard !settingsLocked, let blend, !label.isEmpty,
              !preferences.presets.contains(where: {
                  $0.id != id && $0.name.caseInsensitiveCompare(label) == .orderedSame
              }) else { return false }
        if let id {
            guard let index = preferences.presets.firstIndex(where:{ $0.id == id }) else { return false }
            preferences.presets[index] = BlendPreset(id:id, name:label, blend:blend)
        } else {
            preferences.presets.append(BlendPreset(name:label, blend:blend))
        }
        return true
    }

    func deletePreset(_ id: UUID) {
        guard !settingsLocked else { return }
        preferences.presets.removeAll { $0.id == id }
    }

    func resetVoiceSettings() {
        guard !settingsLocked else { return }
        preferences = VoiceSettings(appleID:Speech.preferredID(in:voices),
                                    kokoroEnabled:preferences.kokoroEnabled, presets:preferences.presets)
        engine = voice == nil && kokoroAvailable ? .kokoro : .apple
        fallbackNote = nil
        issue = hasVoice ? nil : .voice
        prewarm()
    }

    var voice: AVSpeechSynthesisVoice? { voices.first { $0.identifier == selectedID } }

    func selectArea() {
        guard mode == .ocr, !running, let window else { return }
        stop()
        window.orderOut(nil)
        picker.present { [weak self, weak window] selected in
            if let self, let selected {
                region = selected
                if let window, let screen = selected.currentScreen,
                   let point = selected.placement(for: window.frame, within: screen.visibleFrame) {
                    window.setFrameOrigin(point)
                }
                issue = hasVoice ? nil : .voice
            }
            window?.makeKeyAndOrderFront(nil)
        }
    }

    func cancelPicking() { picker.finish() }

    func start() {
        guard mode == .ocr, !PickerCheck.enabled, !DirectCheck.enabled else { return }
        guard !running, let region else { return }
        stopPlayback()
        guard hasVoice else { issue = .voice; return }
        issue = nil
        running = true
        didChangeRunning?(true)
        monitor.start(region) { [weak self] phrase in
            guard let self else { return }
            if engine == .kokoro {
                queueKokoro(phrase)
            } else if let voice {
                synth.speak(Speech.utterance(phrase, voice: voice, rate: rate))
            }
            count += 1
        } failed: { [weak self] reason in
            self?.stop(because: reason)
        }
    }

    func startFollowing() {
        guard !DirectCheck.enabled, !PickerCheck.enabled else { return }
        startFollowing(input: .init(allowed: { CGPreflightScreenCaptureAccess() },
                                    prepare: { try await FollowPreparation.shared.prepare() },
                                    read: { try await FollowCapture.read(pinned: $0, progress: $1) }),
                       firstRead: speakOnFirstScan)
    }

    func startFollowing(input: FollowWatch.Input, interval: Duration = .milliseconds(550),
                        firstRead: Bool = false) {
        guard mode == .follow, !monitoring, hasVoice else { return }
        stopPlayback()
        issue = nil
        streaming = firstRead && engine == .kokoro
        if streaming && !warmingVoice { prewarm() }
        follow.start(input: input, interval: interval, firstRead: firstRead, retractOpening: { [weak self] in
            guard let self, unplayedOpening else { return false }
            stopPlayback()
            return true
        }, prepareSpeech: { [weak self] phrase in
            self?.prepareDraft(phrase)
        }, speak: { [weak self] phrase in
            guard let self else { return }
            if streaming && engine == .kokoro {
                unplayedOpening = playbackJob == nil
                speaking = true
                queueKokoro(phrase)
                return
            }
            waiting.append(phrase)
            playNext()
        }, ended: { [weak self] in
            self?.streaming = false
            self?.stopPlayback()
            self?.didChangeRunning?(false)
        })
        didChangeRunning?(follow.active)
    }

    func stop(because reason: Monitor.Issue? = nil) {
        warmup?.cancel()
        warmup = nil
        warmingVoice = false
        follow.stop()
        marked.stop()
        showMarked = false
        monitor.stop()
        stopPlayback()
        running = false
        didChangeRunning?(false)
        count = 0
        issue = reason
        if reason == .display { region = nil }
    }

    func speak() {
        guard canSpeak else { return }
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if marked.active { marked.submit(text) }
        else { play(text, sample: false) }
    }

    func openMarked() {
        guard mode == .direct else { return }
        showVoice = false
        showMarked = true
        window?.makeKeyAndOrderFront(nil)
    }

    func checkMarked() {
        guard !PickerCheck.enabled, !monitoring else { return }
        if DirectCheck.enabled {
            startMarked(DirectCheck.fixtureInput, code: "746253", interval: .milliseconds(40))
            return
        }
        guard let display = window?.screen?.displayID else {
            marked.stop(.displayChanged)
            return
        }
        startMarked(.init(allowed: { CGPreflightScreenCaptureAccess() }, read: { pinned in
            try await MarkedCapture.frames(displayID: display, pinned: pinned)
        }))
    }

    func startMarked(_ input: MarkedWatch.Input, code: String = String(Int.random(in: 100000...999999)),
                     interval: Duration = .milliseconds(850)) {
        guard mode == .direct, !monitoring, hasVoice else { return }
        stopPlayback()
        showMarked = true
        showVoice = false
        marked.start(input: input, code: code, interval: interval, speak: { [weak self] phrase in
            guard let self else { return }
            waiting.append(phrase)
            playNext()
        }, ended: { [weak self] in
            self?.stopPlayback()
            self?.didChangeRunning?(false)
        })
        didChangeRunning?(marked.active)
    }

    private func playNext() {
        guard marked.active || follow.active, !speaking, !previewing, !waiting.isEmpty else { return }
        let next = waiting.removeFirst()
        play(next, sample: false)
    }

    func preview() {
        guard !monitoring else { return }
        if previewing { stopPlayback(); return }
        play("This is how I’ll read your replies.", sample: true)
    }

    private func play(_ text: String, sample: Bool) {
        guard !running, hasVoice else { return }
        let confirmed: Task<Data, Error>?
        if follow.active, !sample, engine == .kokoro, let draft, draft.voice == kokoroVoice,
           draft.speed == rate, draft.text == text {
            confirmed = draft.job
            self.draft = nil
        } else { confirmed = nil }
        stopPlayback(clearWaiting: false)
        previewing = sample
        speaking = !sample
        if engine == .kokoro {
            queueKokoro(text, confirmed: confirmed)
            return
        }
        guard let voice else { return }
        let utterance = Speech.utterance(text, voice: voice, rate: rate)
        if DirectCheck.enabled { DirectCheck.inspectAndMute(utterance) }
        synth.speak(utterance)
        playbackJob = Task { [weak self] in
            repeat {
                do { try await Task.sleep(for: .milliseconds(250)) }
                catch { return }
            } while self?.synth.isSpeaking == true
            self?.previewing = false
            self?.speaking = false
            self?.playNext()
        }
    }

    // No player exists for a draft. Only play() can promote an exact match
    // after the filter commits, including matching punctuation, voice and speed.
    private func prepareDraft(_ text: String?) {
        draft?.job.cancel()
        draft = nil
        guard let text, follow.active, engine == .kokoro, !speaking, !previewing,
              waiting.isEmpty, let part = chunks(text).first else { return }
        draft = Draft(text: text, voice: kokoroVoice, speed: rate, job: render(part))
    }

    private func render(_ phrase: String) -> Task<Data, Error> {
        let speaker = kokoroVoice, speed = rate
        return Task {
            try Task.checkCancellation()
            #if LATENCY_CHECK
            LatencyCheck.mark(.generation)
            #endif
            let data = try await Kokoro.shared.render(phrase, voice: speaker, rate: speed)
            #if LATENCY_CHECK
            LatencyCheck.mark(.rendered)
            #endif
            return data
        }
    }

    func chunks(_ text: String) -> [String] {
        var parts = [String]()
        var remaining = text[...]
        // A complete opening sentence can play while the next part renders.
        // Keep short replies and all existing non-Follow voices unchanged.
        if follow.active, text.count > 110 {
            text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) {
                sentence, range, _, stop in
                stop = true
                guard let sentence, (28...110).contains(sentence.count),
                      range.lowerBound == text.startIndex, range.upperBound < text.endIndex else { return }
                parts.append(sentence.trimmingCharacters(in: .whitespacesAndNewlines))
                remaining = text[range.upperBound...].drop(while: { $0.isWhitespace })
            }
        }
        while !remaining.isEmpty {
            let part = remaining.prefix(260)
            var end = part.endIndex
            if end != remaining.endIndex,
               let space = part.lastIndex(where: { $0.isWhitespace }), space > part.startIndex {
                end = space
            }
            let phrase = remaining[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if !phrase.isEmpty { parts.append(phrase) }
            remaining = remaining[end...].drop(while: { $0.isWhitespace })
        }
        return parts
    }

    private func queueKokoro(_ text: String, confirmed: Task<Data, Error>? = nil) {
        pending.append(contentsOf: streaming ? SpeechStream.chunks(text) : chunks(text))
        guard playbackJob == nil else { return }
        rendering = confirmed
        playbackJob = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                if pending.isEmpty {
                    guard let stream, stream.outstanding > 0 else { break }
                    do { try await stream.waitForProgress() }
                    catch {
                        if !Task.isCancelled { stop(because: .voice) }
                        return
                    }
                    continue
                }
                let phrase = pending.removeFirst()
                generating = true
                do {
                    if let stream { try await stream.waitForRoom(limit: 2) }
                    let job = rendering ?? render(phrase)
                    rendering = job
                    if streaming && stream == nil, let warmRate {
                        // Open the output device during inference. Leave it idle
                        // between replies, even if the user keeps following.
                        await Task.yield()
                        try Task.checkCancellation()
                        stream = try SpeechStream(rate: warmRate)
                    }
                    let wav = try await job.value
                    try Task.checkCancellation()
                    rendering = nil
                    if streaming {
                        let output = try stream ?? SpeechStream(rate: SpeechStream.rate(wav))
                        stream = output
                        try output.enqueue(wav, text: phrase)
                        unplayedOpening = false
                        generating = false
                        continue
                    }
                    let audio = try AVAudioPlayer(data: wav, fileTypeHint: AVFileType.wav.rawValue)
                    if DirectCheck.enabled { audio.volume = 0 }
                    player = audio
                    generating = false
                    guard audio.play() else { throw Kokoro.Failure.noAudio }
                    #if LATENCY_CHECK
                    LatencyCheck.started(audio, wav: wav)
                    #endif
                    if follow.active, let next = pending.first { rendering = render(next) }
                    while audio.isPlaying { try await Task.sleep(for: .milliseconds(50)) }
                    try Task.checkCancellation()
                    player = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    let rest = ([phrase] + pending).joined(separator: " ")
                    let sample = previewing
                    stopPlayback(clearWaiting: false)
                    if case Kokoro.Failure.blendUnavailable = error {
                        if monitoring { stop() }
                        blendAvailable = false
                        showVoice = true
                        fallbackNote = "Blend unavailable. Choose another voice."
                        return
                    }
                    engine = .apple
                    streaming = false
                    runtimeFailed = true
                    showVoice = true
                    fallbackNote = voice == nil ? "Speech unavailable" : "Kokoro failed. Using Apple speech."
                    guard let voice else { stop(because: .voice); return }
                    if running {
                        synth.speak(Speech.utterance(rest, voice: voice, rate: rate))
                    } else {
                        play(rest, sample: sample)
                    }
                    return
                }
            }
            guard !Task.isCancelled else { return }
            stream?.stop()
            stream = nil
            playbackJob = nil
            speaking = false
            previewing = false
            playNext()
        }
    }

    var speechEngineActive: Bool { synth.isSpeaking }

    func stopPlayback(clearWaiting: Bool = true) {
        if clearWaiting { waiting.removeAll() }
        draft?.job.cancel()
        draft = nil
        rendering?.cancel()
        rendering = nil
        playbackJob?.cancel()
        playbackJob = nil
        pending.removeAll()
        unplayedOpening = false
        stream?.stop()
        stream = nil
        player?.stop()
        player = nil
        generating = false
        if previewing || speaking { synth.stopSpeaking(at: .immediate) }
        speaking = false
        previewing = false
    }

    func displayChanged() {
        cancelPicking()
        if follow.active { follow.stop(.display) }
        if marked.active { marked.stop(.displayChanged) }
        if mode != .ocr { region = nil }
        else if region != nil { stop(because: .display) }
    }
}
