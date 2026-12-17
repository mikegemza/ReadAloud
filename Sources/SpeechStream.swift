import AVFoundation

/// Kokoro returns whole utterances. Keep a short opening phrase and a bounded
/// look-ahead on a single player timeline. No speech audio goes to disk.
@MainActor
final class SpeechStream {
    static func chunks(_ text: String) -> [String] {
        var words = text.split(whereSeparator: \.isWhitespace)[...]
        var result: [String] = []
        while !words.isEmpty {
            let opening = result.isEmpty
            let limit = opening ? 6 : 12
            let room = opening ? 42 : 88
            var count = 0, length = 0
            for word in words.prefix(limit) {
                if count > 0 && length + word.count > room { break }
                if opening && words.count > limit && count >= 3 &&
                    ["and", "but", "so", "because", "while", "when"].contains(word.lowercased()) { break }
                length += word.count + 1
                count += 1
                if let last = word.last, ".!?;:".contains(last) || (last == "," && count >= 2) { break }
            }
            if words.count == count + 1, let last = words.last, last.count + length <= room + 10 { count += 1 }
            let part = words.prefix(count).joined(separator: " ")
            // Match the existing upper bound even for an unbroken word.
            var tail = part[...]
            while !tail.isEmpty {
                let piece = tail.prefix(260)
                result.append(String(piece))
                tail = tail[piece.endIndex...]
            }
            words = words.dropFirst(count)
        }
        return result
    }

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private(set) var outstanding = 0
    private var stopped = false
    var playing: Bool { !stopped && node.isPlaying && outstanding > 0 }

    init(rate: Double) throws {
        guard let mono = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else {
            throw Kokoro.Failure.noAudio
        }
        format = mono
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: mono)
        #if LATENCY_CHECK
        LatencyCheck.measure(node, mixer: engine.mainMixerNode)
        #else
        if DirectCheck.enabled { engine.mainMixerNode.outputVolume = 0 }
        #endif
        engine.prepare()
        try engine.start()
    }

    // Only for Kokoro.render's own fixed 44-byte little-endian mono PCM header.
    nonisolated static func rate(_ wav: Data) throws -> Double {
        guard wav.count > 44, wav.count.isMultiple(of: 2) else { throw Kokoro.Failure.noAudio }
        return wav.withUnsafeBytes { Double($0.loadUnaligned(fromByteOffset: 24, as: UInt32.self)) }
    }

    func enqueue(_ wav: Data, text: String) throws {
        guard !stopped, engine.isRunning, try Self.rate(wav) == format.sampleRate else {
            throw Kokoro.Failure.noAudio
        }
        let frames = AVAudioFrameCount((wav.count - 44) / 2)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let samples = buffer.floatChannelData?[0] else { throw Kokoro.Failure.noAudio }
        buffer.frameLength = frames
        wav.dropFirst(44).withUnsafeBytes { data in
            let pcm = data.bindMemory(to: Int16.self)
            for i in pcm.indices { samples[i] = Float(pcm[i]) / 32768 }
        }
        outstanding += 1
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
            Task { @MainActor in
                guard let self, !self.stopped else { return }
                self.outstanding -= 1
                #if LATENCY_CHECK
                LatencyCheck.finished(text)
                #endif
            }
        }
        if !node.isPlaying { node.play() }
        #if LATENCY_CHECK
        LatencyCheck.mark(.play)
        #endif
    }

    func waitForRoom(limit: Int) async throws {
        while outstanding >= limit { try await waitForProgress() }
        try Task.checkCancellation()
    }

    func waitForProgress() async throws {
        try await Task.sleep(for: .milliseconds(12))
        guard engine.isRunning && node.isPlaying else { throw Kokoro.Failure.noAudio }
    }

    func stop() {
        stopped = true
        node.stop()
        engine.stop()
        #if LATENCY_CHECK
        node.removeTap(onBus: 0)
        #endif
        outstanding = 0
    }
}
