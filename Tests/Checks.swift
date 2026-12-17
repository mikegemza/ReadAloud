import AppKit
import AVFoundation

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

func check(_ value: Bool, _ title: String) throws {
    guard value else { throw Failure(title) }
    print("PASS  \(title)")
}

/// Synchronize on the event being tested. The deadline only bounds a stalled test.
@MainActor
func until(_ condition: () async -> Bool, file: StaticString = #fileID, line: UInt = #line) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !(await condition()) {
        guard ContinuousClock.now < deadline else { throw Failure("Timed out at \(file):\(line)") }
        try await Task.sleep(for: .milliseconds(4))
    }
}

private func filterChecks() throws {
    var filter = ReplyFilter()
    func twice(_ text: String) -> String? {
        _ = filter.observe(text)
        return filter.observe(text)
    }
    try check(filter.observe("Partial") == nil && filter.observe("Hello, world!") == nil,
              "Transient text is silent")
    try check(filter.observe("Hello, world!") == "Hello, world!", "Stable text keeps punctuation")
    try check(filter.observe("HELLO  world.") == nil && twice("hello\nworld") == nil,
              "Changes to case, whitespace and outer punctuation are silent")
    try check(twice("Hello world, here are the details.") == "here are the details.", "Speak growth only")
    try check(twice("Hello world, here") == nil, "Suppress shrinking prefix")
    try check(twice("are the details. Check the box.") == "Check the box.", "Match scrolling overlap")
    try check(twice("Check the box.") == nil, "Suppress a cropped ending")
    try check(twice("") == nil && twice("... !") == nil && twice("Hello world") == nil,
              "Blank frames and returning content do not replay")
    try check(twice("Meet at 12") == "Meet at 12" && twice("Meet at 13") == "Meet at 13",
              "A new number is significant")
    filter = ReplyFilter()
    try check(twice("Hello world") == "Hello world", "A fresh session reads current text")
    for n in 0..<12 { _ = twice("Reply \(n)") }
    try check(twice("Hello world") == "Hello world", "Recent history is bounded")
}

private func regionChecks() throws -> Region {
    func area(_ drag: CGRect) -> Region? {
        Region(displayID: 1, displayName: "Synthetic",
               frame: CGRect(x: -1200, y: 80, width: 1200, height: 800),
               bounds: CGRect(x: -1200, y: 200, width: 1200, height: 800), scale: 2, drag: drag)
    }
    guard let region = area(CGRect(x: 430, y: 790, width: -400, height: -180)) else {
        throw Failure("Valid reverse drag rejected")
    }
    try check(region.captureRect == CGRect(x: -1170, y: 210, width: 400, height: 180),
              "Global top-left capture rect on offset display")
    try check(region.desktopRect == CGRect(x: -1170, y: 690, width: 400, height: 180),
              "Bottom-left AppKit area")
    try check(area(CGRect(x: -5, y: 20, width: 105, height: 80))?.selection.width == 100,
              "Clip at display edge")
    try check(area(.zero) == nil && area(CGRect(x: -81, y: -200, width: 50, height: 50)) == nil,
              "Reject tiny and out-of-bounds rectangles")
    let panel = CGRect(x: -1190, y: 390, width: 435, height: 400)
    let move = region.placement(for: panel, within: region.frame)
    try check(move == CGPoint(x: -1190, y: 278), "Place reader below a top-edge reply")
    try check(region.placement(for: region.frame, within: region.frame) == nil,
              "Do not push a window offscreen when no placement fits")
    let config = Capture.configuration(for: region)
    try check(config.width == 800 && config.height == 360 && config.fileURL == nil && !config.showsCursor,
              "Retina output, no cursor and no screenshot file")
    return region
}

private actor FakeInput {
    var calls = 0
    func read() async -> String {
        calls += 1
        return "Local test"
    }
    private var delayed: CheckedContinuation<String, Never>?
    func delayedRead() async -> String {
        calls += 1
        if calls == 1 { return "Late reply" }
        return await withCheckedContinuation { delayed = $0 }
    }
    func release() { delayed?.resume(returning: "Late reply"); delayed = nil }
}

@MainActor
private func monitorChecks(_ region: Region) async throws {
    let fake = FakeInput()
    var allowed = false
    var blocked: Monitor.Issue?
    var phrases = [String]()
    var silenced = 0
    let monitor = Monitor(input: .init(allowed: { allowed }, valid: { _ in nil },
        read: { _ in await fake.read() }), interval: .milliseconds(5), silence: { silenced += 1 })
    func start() { monitor.start(region, speak: { phrases.append($0) }, failed: { blocked = $0 }) }
    start()
    let calls = await fake.calls
    try check(calls == 0 && blocked == .permission, "No reads if mock permission is absent")
    allowed = true
    blocked = nil
    start()
    try await until { await fake.calls > 3 }
    try check(phrases == ["Local test"], "Repeated mock input yields one utterance")
    let initial = silenced
    allowed = false
    try await until { blocked != nil }
    try check(blocked == .permission && silenced > initial, "Access loss ends speech and polling")
    let late = FakeInput()
    let second = Monitor(input: .init(allowed: { true }, valid: { _ in nil },
        read: { _ in await late.delayedRead() }), interval: .milliseconds(5), silence: { silenced += 1 })
    second.start(region, speak: { phrases.append($0) }, failed: { _ in })
    try await until { await late.calls == 2 }
    let before = silenced
    second.stop()
    await late.release()
    try await Task.sleep(for: .milliseconds(40))
    let end = await late.calls
    try check(end == 2 && phrases.count == 1 && silenced > before, "Stop discards a late result")
}

private func visionChecks() throws {
    // Render our own test card entirely in memory. Never read a screen.
    guard let ctx = CGContext(data: nil, width: 980, height: 260, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw Failure("Could not create test image") }
    let canvas = CGRect(x: 0, y: 0, width: 980, height: 260)
    for dark in [false, true] {
        ctx.setFillColor(gray: dark ? 0.07 : 1, alpha: 1)
        ctx.fill(canvas)
        for (index, text) in ["The answer is ready.", "Read the next line."].enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: 58),
                .foregroundColor: dark ? NSColor.white : NSColor.black
            ]))
            ctx.textPosition = CGPoint(x: 50, y: 160 - index * 96)
            CTLineDraw(line, ctx)
        }
        guard let image = ctx.makeImage() else { throw Failure("Could not draw test image") }
        let recognized = try OCR.recognize(image)
        var filter = ReplyFilter()
        _ = filter.observe(recognized)
        let words = filter.observe(recognized)?.lowercased().filter { $0.isLetter }
        try check(words == "theanswerisreadyreadthenextline",
                  "Vision reads a synthetic \(dark ? "dark" : "light") two-line reply in order")
    }
}

@MainActor
private func speechCheck() async throws {
    let voices = Speech.voices()
    let id = Speech.preferredID(in: voices)
    guard let voice = voices.first(where: { $0.identifier == id }) else {
        throw Failure("No installed Apple English voice available")
    }
    let utterance = Speech.utterance("Local test.", voice: voice, rate: 1)
    try check(utterance.voice?.identifier == id, "Apple voice selection (\(voice.name))")
    let synth = AVSpeechSynthesizer()
    let (stream, continuation) = AsyncStream<Bool>.makeStream()
    // Generate audio to buffers only. No playback or file output.
    synth.write(utterance) { buffer in
        if let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 {
            continuation.yield(true)
            continuation.finish()
        }
    }
    let timer = Task {
        try await Task.sleep(for: .seconds(12))
        continuation.finish()
    }
    var ok = false
    for await value in stream { ok = value }
    timer.cancel()
    synth.stopSpeaking(at: .immediate)
    try check(ok, "Local synthesis produced a nonempty PCM buffer without playback")
}

private func blendChecks() throws {
    let fm = FileManager.default
    let assets = URL(fileURLWithPath: "build/0.7.0/ReadAloud-Kokoro.app/Contents/Resources/Kokoro", isDirectory: true)
    let source = assets.appendingPathComponent("voices.bin")
    let model = try FileHandle(forReadingFrom: assets.appendingPathComponent("model.onnx"))
    defer { try? model.close() }
    let length = try model.seekToEnd()
    guard length > 16384 else { throw Failure("No model metadata") }
    try model.seek(toOffset: length - 16384)
    let metadata = String(decoding: try model.readToEnd() ?? Data(), as: UTF8.self)
    try check(Speaker.allCases.allSatisfy { speaker in
        let locale = speaker.region == "US" ? "a" : "b"
        let gender = speaker.rawValue < 11 || (20...23).contains(speaker.rawValue) ? "f" : "m"
        return metadata.contains("\(speaker.rawValue)->\(locale)\(gender)_\(speaker.name.lowercased()),")
    }, "All 27 selectable English voices match the model's speaker IDs")
    try check(metadata.contains("25->bm_fable,26->bm_george,27->bm_lewis") &&
              metadata.contains("bm_fable->25,bm_george->26") && metadata.contains("510,1,256"),
              "Local ONNX metadata confirms the two source IDs, spare slot and shape")
    let sourceData = try Data(contentsOf: source)
    let n = 510 * 256
    let stride = n * MemoryLayout<Float>.size
    try check(sourceData.count == 54 * stride, "54 full Float32 tensors")
    var staged: URL?
    let table = try VoiceTable.withPreparedFile(source: source) { file in
        staged = file
        return try Data(contentsOf: file)
    }
    try check(staged.map { !fm.fileExists(atPath: $0.deletingLastPathComponent().path) } == true,
              "Temporary voice table removed after load")
    try check(table.count == sourceData.count && table.prefix(27 * stride) == sourceData.prefix(27 * stride)
              && table.dropFirst(28 * stride) == sourceData.dropFirst(28 * stride),
              "Other 53 tensors including Heart, Michael, Fable and George unchanged")
    let original = sourceData.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    let mix = table.subdata(in: (27 * stride)..<(28 * stride))
    let result = mix.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    for index in 0..<n {
        let left = Double(original[25 * n + index])
        let right = Double(original[26 * n + index])
        let expected = Float((left + right) / 2)
        guard result[index].isFinite && result[index].bitPattern == expected.bitPattern else {
            throw Failure("Blend mismatch at element \(index)")
        }
    }
    try check(result.count == n, "All 130,560 coefficients match the independent 50/50 average")
    try check(VoiceTable.digest(mix) == "6b15378ce8053cceaab6764172bfba4b8b95807d9ce5fdbd499119541244651c",
              "Blended tensor matches the external Float32 reference digest")
    for percent in [0, 35, 100] {
        let blend = VoiceBlend(first:.emma, second:.heart, percent:percent)
        let custom = try VoiceTable.prepare(sourceData, blend:blend)
        try check(custom.prefix(27 * stride) == sourceData.prefix(27 * stride) &&
                  custom.dropFirst(28 * stride) == sourceData.dropFirst(28 * stride), "Custom mix preserves the other 53 slots")
        let output = custom.subdata(in: (27*stride)..<(28*stride)).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let weight = Double(percent) / 100
        for index in 0..<n {
            let expected = weight * Double(original[21 * n + index]) + (1 - weight) * Double(original[3 * n + index])
            guard abs(Double(output[index]) - expected) <= 0.000001 * max(1, abs(expected)) else {
                throw Failure("Custom mix mismatch at \(index)")
            }
        }
        try check(true, "All 130,560 weights match Emma \(percent)% + Heart \(100-percent)%")
    }
    try check((try? VoiceTable.prepare(sourceData, blend:VoiceBlend(percent:-1))) == nil &&
              (try? VoiceTable.prepare(sourceData, blend:VoiceBlend(first:.emma,second:.emma))) == nil,
              "Reject invalid blend weights and identical sources")
    var corrupted = sourceData
    corrupted[25 * stride] ^= 1
    try check((try? VoiceTable.prepare(corrupted)) == nil && (try? VoiceTable.prepare(Data())) == nil,
              "Reject modified and truncated input tables")
    do {
        try VoiceTable.withPreparedFile(source: source) { file -> Void in
            staged = file
            throw CancellationError()
        }
        throw Failure("Cancelled table load unexpectedly completed")
    } catch is CancellationError {}
    try check(staged.map { !fm.fileExists(atPath: $0.deletingLastPathComponent().path) } == true,
              "Temporary voice table removed on cancellation")
    try check(try Data(contentsOf: source) == sourceData, "Installed voice table remains byte-identical")
}

private func voiceSettingsChecks() throws {
    try check(Speaker.allCases.count == 27 && Speaker.fable.rawValue == 25 &&
              Speaker.george.rawValue == 26 && Speaker.heart.rawValue == 3 &&
              Speaker.allCases.allSatisfy { $0.rawValue != VoiceTable.mix },
              "Kokoro choices exclude the temporary mix slot")
    let mix = VoiceBlend(first:.michael,second:.alice,percent:63)
    var settings = VoiceSettings(engine:.kokoro, appleID:"com.apple.test", voice:.mix(mix),rate:1.25,
        firstScan:false,prewarm:false,presets:[BlendPreset(name:"Library",blend:mix)],lastMix:mix)
    let data = try JSONEncoder().encode(settings)
    try check(try JSONDecoder().decode(VoiceSettings.self, from:data) == settings,
              "Voice, mixer, speed, Follow options and named presets round-trip")
    settings.rate = 52
    settings.kokoroEnabled = false
    settings.voice = .mix(VoiceBlend(percent:110))
    settings.appleID = "unexpected"
    settings.presets += [BlendPreset(name:" LIBRARY ",blend:mix), BlendPreset(name:"  ",blend:mix),
                         BlendPreset(name:"bad",blend:VoiceBlend(percent:-1))]
    settings.normalize()
    try check(settings.voice == .fableGeorge && settings.engine == .apple && settings.appleID.isEmpty &&
              settings.rate == 1 && settings.presets.map(\.name) == ["Library"],
              "Invalid or duplicate preferences are discarded safely")
}

@main
enum Checks {
    @MainActor static func main() async {
        do {
            try voiceSettingsChecks()
            if CommandLine.arguments.contains("--blend") { try blendChecks() }
            try filterChecks()
            let region = try regionChecks()
            try await monitorChecks(region)
            try await markedChecks()
            try await followChecks()
            if !CommandLine.arguments.contains("--logic-only") {
                try visionChecks()
                try markedVisionChecks()
                try followVisionChecks()
                try await speechCheck()
            }
            print("All selected checks passed.")
        } catch {
            print("FAIL  \(error)")
            exit(1)
        }
    }
}
