import Foundation

/// Offline bridge compiled only when the user supplies the pinned archives.
/// No executable discovery, subprocess, library search path or model download.
actor Kokoro {
    static let shared = Kokoro()
    enum Failure: Error { case unavailable, noAudio, blendUnavailable }

    #if LOCAL_KOKORO
    private let files = VoiceModel.current
    private var runtime: Runtime?
    private var activeBlend: VoiceBlend?
    private var handle: UnsafeMutableRawPointer?
    private var shuttingDown = false

    // Types come from the hash-checked 1.12.20 public C header at build time.
    // Only the actor touches the engine. Keep the native library loaded for the
    // process lifetime so its worker threads never outlive the code they use.
    private final class Runtime {
        typealias Create = @convention(c) (UnsafePointer<SherpaOnnxOfflineTtsConfig>) -> OpaquePointer?
        typealias Destroy = @convention(c) (OpaquePointer) -> Void
        typealias Audio = UnsafePointer<SherpaOnnxGeneratedAudio>
        typealias Generate = @convention(c) (OpaquePointer, UnsafePointer<CChar>, Int32, Float,
                                            SherpaOnnxGeneratedAudioProgressCallbackWithArg?, UnsafeMutableRawPointer?) -> Audio?
        typealias FreeAudio = @convention(c) (Audio) -> Void
        let engine: OpaquePointer
        let destroy: Destroy
        let generate: Generate
        let free: FreeAudio

        init(handle: UnsafeMutableRawPointer, assets: URL, prepared: URL? = nil) throws {
            func symbol<T>(_ name: String, as: T.Type) throws -> T {
                guard let ptr = dlsym(handle, name) else { throw Failure.unavailable }
                return unsafeBitCast(ptr, to: T.self)
            }
            let create = try symbol("SherpaOnnxCreateOfflineTts", as: Create.self)
            destroy = try symbol("SherpaOnnxDestroyOfflineTts", as: Destroy.self)
            generate = try symbol("SherpaOnnxOfflineTtsGenerateWithProgressCallbackWithArg", as: Generate.self)
            free = try symbol("SherpaOnnxDestroyOfflineTtsGeneratedAudio", as: FreeAudio.self)
            let voices = prepared ?? assets.appendingPathComponent("voices.bin")
            let paths = [assets.appendingPathComponent("model.onnx").path, voices.path,
                         assets.appendingPathComponent("tokens.txt").path,
                         assets.appendingPathComponent("espeak-ng-data").path,
                         assets.appendingPathComponent("lexicon-us-en.txt").path, "en-us", "cpu"]
            let strings = paths.map { strdup($0) }
            defer { strings.forEach { Darwin.free($0) } }
            guard strings.allSatisfy({ $0 != nil }) else { throw Failure.unavailable }
            let p = strings.map { UnsafePointer($0!) }
            var config = SherpaOnnxOfflineTtsConfig()
            config.model.kokoro.model = p[0]
            config.model.kokoro.voices = p[1]
            config.model.kokoro.tokens = p[2]
            config.model.kokoro.data_dir = p[3]
            config.model.kokoro.lexicon = p[4]
            config.model.kokoro.lang = p[5]
            config.model.kokoro.length_scale = 1
            config.model.provider = p[6]
            config.model.num_threads = 4
            config.max_num_sentences = 1
            guard let loaded = create(&config) else { throw Failure.unavailable }
            engine = loaded
            typealias Count = @convention(c) (OpaquePointer) -> Int32
            let speakers = try symbol("SherpaOnnxOfflineTtsNumSpeakers", as: Count.self)
            guard speakers(loaded) == VoiceTable.count else { throw Failure.unavailable }
        }

        deinit { destroy(engine) }
    }
    #endif

    func inspect() -> ModelState {
        #if LOCAL_KOKORO
        return files.inspect()
        #else
        return .appleOnly
        #endif
    }

    func unload() {
        warmVoice = nil
        #if LOCAL_KOKORO
        runtime = nil
        activeBlend = nil
        #endif
    }

    func install(from source: URL) throws {
        #if LOCAL_MODEL_STORE
        unload()
        try files.install(from: source)
        #else
        throw Failure.unavailable
        #endif
    }

    func remove() throws {
        #if LOCAL_MODEL_STORE
        unload()
        try files.remove()
        #else
        throw Failure.unavailable
        #endif
    }

    // This actor serializes native calls. A cancelled sentence may still be in
    // ONNX until the next callback. Wait for that call before process teardown.
    func shutdown() {
        #if LOCAL_KOKORO
        shuttingDown = true
        unload()
        #endif
    }

    private var warmVoice: (KokoroVoice, Double)?
    func prewarm(voice: KokoroVoice, rate: Float) throws -> Double {
        if let warmVoice, warmVoice.0 == voice { return warmVoice.1 }
        let wav = try render("Ready.", voice: voice, rate: rate)
        let hz = try SpeechStream.rate(wav)
        warmVoice = (voice, hz)
        return hz
    }

    /// Mono signed 16-bit WAV held only in memory for playback.
    func render(_ text: String, voice: KokoroVoice, rate: Float) throws -> Data {
        #if LOCAL_KOKORO
        try Task.checkCancellation()
        guard !shuttingDown else { throw CancellationError() }
        if let blend = voice.blend, blend != activeBlend { unload() }
        if runtime == nil {
            _ = try files.verify()
            if handle == nil {
                handle = dlopen(files.library.path, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST)
            }
            guard let handle else { throw Failure.unavailable }
            let assets = files.assets
            if let blend = voice.blend {
                do {
                    runtime = try VoiceTable.withPreparedFile(
                        source: assets.appendingPathComponent("voices.bin"), blend: blend
                    ) { file in
                        try Runtime(handle: handle, assets: assets, prepared: file)
                    }
                    activeBlend = blend
                } catch {
                    try Task.checkCancellation()
                    throw Failure.blendUnavailable
                }
            } else {
                runtime = try Runtime(handle: handle, assets: assets)
            }
        }
        try Task.checkCancellation()
        guard let runtime else { throw Failure.unavailable }
        if let blend = voice.blend, blend != activeBlend { throw Failure.blendUnavailable }
        guard let audio = runtime.generate(runtime.engine, text, voice.speakerID, rate,
                  { _, _, _, _ in Task.isCancelled ? 0 : 1 }, nil) else { throw Failure.noAudio }
        defer { runtime.free(audio) }
        try Task.checkCancellation()
        let out = audio.pointee
        guard let samples = out.samples, out.n > 0, out.sample_rate > 0 else { throw Failure.noAudio }
        let hz = UInt32(out.sample_rate), size = UInt32(out.n) * 2
        var wave = Data(capacity: Int(size) + 44)
        func tag(_ string: String) { wave.append(contentsOf: string.utf8) }
        func number<T: FixedWidthInteger>(_ n: T) {
            withUnsafeBytes(of: n.littleEndian) { wave.append(contentsOf: $0) }
        }
        tag("RIFF"); number(size + 36); tag("WAVEfmt "); number(UInt32(16))
        number(UInt16(1)); number(UInt16(1)); number(hz); number(hz * 2)
        number(UInt16(2)); number(UInt16(16)); tag("data"); number(size)
        var pcm = [Int16]()
        pcm.reserveCapacity(Int(out.n))
        for sample in UnsafeBufferPointer(start: samples, count: Int(out.n)) {
            guard sample.isFinite else { throw Failure.noAudio }
            pcm.append(Int16(max(-1, min(1, sample)) * 32767).littleEndian)
        }
        guard pcm.contains(where: { $0 > 4 || $0 < -4 }) else { throw Failure.noAudio }
        pcm.withUnsafeBytes { wave.append(contentsOf: $0) }
        return wave
        #else
        throw Failure.unavailable
        #endif
    }
}
