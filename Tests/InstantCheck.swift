import AppKit
import AVFoundation
import Synchronization

extension LatencyCheck {
    // Only this executable can instrument its own player. No microphone,
    // system loopback, file recording or retained samples. The tap runs
    // before the muted mixer. The audible test is synthetic-only.
    static var audible = false
    static var played = [String]()
    static func measure(_ node: AVAudioPlayerNode, mixer: AVAudioMixerNode) {
        if !audible { mixer.outputVolume = 0 }
        let reference = now()
        let host = AVAudioTime.seconds(forHostTime: mach_absolute_time())
        node.installTap(onBus: 0, bufferSize: 512, format: nil) { @Sendable pcm, time in
            guard time.isHostTimeValid, let samples = pcm.floatChannelData?[0] else { return }
            let buffer = UnsafeBufferPointer(start: samples, count: Int(pcm.frameLength))
            guard let first = buffer.firstIndex(where: { abs($0) > 300.0 / 32768.0 }) else { return }
            let stamp = reference + 1000 * (AVAudioTime.seconds(forHostTime: time.hostTime) - host +
                Double(first) / pcm.format.sampleRate)
            trace.withLock { events in
                if !events.contains(where: { $0.0 == .signal }) { events.append((.signal, stamp)) }
            }
        }
    }

    static func finished(_ text: String) {
        mark(.finished)
        played.append(text)
    }

    static func reset() {
        played.removeAll()
        trace.withLock { $0.removeAll() }
    }
    static func wait(_ seconds: Double = 15, until: () -> Bool) async throws {
        let deadline = now() + seconds * 1000
        while !until() {
            guard now() < deadline else {
                log("timeout events " + trace.withLock { $0.suffix(14).map { String(describing: $0.0) }.joined(separator:" ") })
                throw FollowProblem.timeout(.recognition)
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
    nonisolated static func key(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }
    static func count(_ event: Event) -> Int { trace.withLock { $0.filter { $0.0 == event }.count } }

    // Generate fixtures in memory. Changes use actual Vision reads as well.
    private actor Sequence {
        let before: CGImage?
        let after: CGImage
        let dark: Bool
        var settled = [String]()
        var started = false
        let visible: Double
        let late: Bool
        init(dark: Bool, long: Bool, phase: Int, early: String?, final: String?, late: Bool) {
            self.dark = dark
            self.late = late
            before = early.map { fixture(dark, long:false, custom:[$0]) }
            after = fixture(dark, long:long, custom:final.map { [$0] })
            visible = now() + Double(phase)
        }

        func read() throws -> FollowSample {
            guard now() >= visible else { return FollowSample(process:1, result:.empty) }
            let changed = before == nil || (started && (!late || trace.withLock { $0.contains { $0.0 == .signal } }))
            started = true
            mark(.scan)
            let result = try AnnotationOCR.read(changed ? after : before!, points:CGSize(width:1920,height:1080))
            mark(.result)
            guard case let .reply(text,_,style) = result, style == dark else {
                throw FollowProblem.capture
            }
            if changed { settled.append(text) }
            return FollowSample(process:1, result:result)
        }
    }

    private static func fastTrial(_ reader: Reader, dark: Bool, phase: Int = 0, long: Bool = false,
                                  early: String? = nil, final: String? = nil,
                                  mismatch: Bool = false) async throws {
        reset()
        let feed = Sequence(dark:dark, long:long, phase:phase, early:early, final:final, late:mismatch)
        let visible = feed.visible
        let input = FollowWatch.Input(allowed:{true},read:{ _,_ in try await feed.read() })
        reader.startFollowing(input:input, firstRead:true)
        defer { reader.stop() }
        try await wait(30) {
            !reader.follow.active || (count(.result) >= 4 && !reader.speaking && count(.finished) > 0)
        }
        let observations = await feed.settled
        guard reader.follow.active, reader.engine == .kokoro, observations.count >= 3,
              let settled = observations.last, observations.suffix(3).allSatisfy({ key($0) == key(settled) }) else {
            log("FAIL fixture did not settle, dark=\(dark) phase=\(phase) early=\(early != nil)")
            throw FollowProblem.capture
        }
        let expected = final ?? (long ? "The garden is green and the birds are singing today. There is a little path between the trees by the river. The sun is rising over the mountains in the distance." :
            (dark ? "The orange boat is ready." : "The green balloon is rising."))
        let events = trace.withLock { $0 }
        func at(_ e: Event) -> Double { events.first { $0.0 == e }?.1 ?? .nan }
        let spoken = key(played.joined(separator:" "))
        let matches = spoken == key(settled)
        let correction = early != nil && dark && final == "The boat is red."
        let label = early != nil ? (mismatch ? "late-change" : correction ? "early-change" : "growth") : (long ? "long" : "short")
        let values:[(String,Double)] = [("wait",at(.scan)-visible),("vision",at(.recognized)-at(.vision)),
            ("submit",at(.submitted)-visible),("generate",at(.rendered)-at(.generation)),
            ("player",at(.play)-at(.rendered)),("toSignal",at(.signal)-at(.play)),("total",at(.signal)-visible)]
        log("\(dark ? "dark" : "plain") \(label) phase=\(phase) chunks=\(played.count) submitted=\(reader.follow.count) words=\(spoken.count)/\(key(settled).count) match=\(matches) truth=\(key(settled) == key(expected)) " +
            values.map { "\($0.0)=\(String(format:"%.1f",$0.1))" }.joined(separator:" "))
        guard matches != mismatch, key(settled) == key(expected),
              reader.follow.count == (mismatch ? 2 : 1),
              events.prefix(while: {$0.0 != .submitted}).filter({ $0.0 == .result }).count == 1,
              at(.signal) > at(.rendered), at(.signal) < at(.finished),
              count(.play) == played.count, count(.generation) == played.count + (early != nil && !mismatch ? 1 : 0) else {
            throw FollowProblem.capture
        }
        if played.count > 1 {
            let second = events.filter { $0.0 == .generation }[1].1
            guard second < at(.finished) else { throw FollowProblem.capture }
        }
    }

    private actor MovingNote {
        private var value: OverlayResult = .empty
        func set(_ text: String, x: Int = 30) {
            value = text.isEmpty ? .empty : .reply(text, CGRect(x:x,y:50,width:210,height:24), platter:x>500)
        }
        func read() -> FollowSample {
            mark(.scan)
            return FollowSample(process:42,result:value)
        }
    }

    static func stopChecks(_ reader: Reader) async throws {
        let feed = MovingNote()
        let input = FollowWatch.Input(allowed:{true},read:{_,_ in await feed.read()})
        let long = "One morning in the garden, the birds sang together in the apple tree. " +
                   "The sky was blue and the sun was shining through the clouds."
        precondition(SpeechStream.chunks(long).joined(separator:" ") == long)
        precondition(SpeechStream.chunks("The orange boat is ready.").count == 1)
        precondition(SpeechStream.chunks(String(repeating:"a",count:990)).allSatisfy { $0.count <= 260 })
        reset()
        await feed.set(long)
        reader.startFollowing(input:input, firstRead:true)
        try await wait { count(.generation) == 1 }
        reader.stop()
        await feed.set("")
        reader.startFollowing(input:input, firstRead:true)
        try await Task.sleep(for:.milliseconds(950))
        precondition(count(.play) == 0 && count(.signal) == 0 && reader.follow.count == 0)
        log("PASS Stop during generation and immediate restart, zero scheduled or rendered signals")

        await feed.set("The river is blue.")
        try await wait { count(.finished) == 1 }
        await feed.set("")
        try await Task.sleep(for:.milliseconds(420))
        await feed.set("THE river\nis blue!", x:1500)
        try await Task.sleep(for:.milliseconds(750))
        for line in ["The river is blue. |", "The river — is blue.", "“The river is blue.”", "The river is blue"] {
            await feed.set(line)
            try await Task.sleep(for:.milliseconds(420))
        }
        precondition(reader.follow.count == 1 && count(.play) == 1 && count(.generation) == 2)
        log("PASS blank, movement, style, reflow, cursor, punctuation and casing changes, single playback")
        reset()
        await feed.set(long)
        try await wait { reader.bufferedChunks == 2 && count(.signal) > 0 }
        await feed.set("This queued sentence should remain silent.")
        try await wait { reader.follow.count == 3 }
        let plays = count(.play), completed = count(.finished)
        let stop = now()
        reader.stop()
        let elapsed = now() - stop
        await feed.set("A change after Stop.")
        try await Task.sleep(for:.seconds(2))
        precondition(!reader.speaking && !reader.kokoroPlaying && reader.bufferedChunks == 0 &&
            !reader.follow.active && reader.follow.count == 0 && count(.play) == plays &&
            count(.finished) == completed)
        log("PASS Stop with scheduled audio and queued reply in \(Int(elapsed)) ms, no later playback")
    }

    static func instant(_ reader: Reader) async throws {
        let start = now()
        reader.prewarm()
        try await wait(30) { !reader.warmingVoice }
        log("Voice warmup ms \(Int(now()-start))")
        if CommandLine.arguments.contains("--live") {
            guard !CommandLine.arguments.contains("--audible"), CGPreflightScreenCaptureAccess() else {
                log("Live test requires existing access and muted playback.")
                throw FollowProblem.access
            }
            try await liveInstant(reader)
            return
        }
        if CommandLine.arguments.contains("--stop") {
            try await stopChecks(reader)
            return
        }
        if CommandLine.arguments.contains("--audible") {
            audible = true
            defer { audible = false }
            for dark in [false,true] { try await fastTrial(reader,dark:dark) }
            return
        }
        if !CommandLine.arguments.contains("--changes") {
            for phase in [0,80,220,400] {
                for dark in [false,true] { try await fastTrial(reader,dark:dark,phase:phase) }
            }
            for dark in [false,true] { try await fastTrial(reader,dark:dark,long:true) }
        }
        try await fastTrial(reader,dark:false,early:"The green balloon is r",final:"The green balloon is rising.")
        try await fastTrial(reader,dark:true,early:"The orange boa",final:"The orange boat is ready.")
        try await fastTrial(reader,dark:true,early:"The boat is blue.",final:"The boat is red.")
        try await fastTrial(reader,dark:true,early:"The boat is blue.",final:"The boat is red.",mismatch:true)
    }

    // Coordinated benign fixtures only. Use a vocabulary check before admitting
    // any observation. Skip unexpected words. Never print recognized text.
    private actor BenignPair {
        var last: [String] = []
        var consecutive = 0
        var settled = [[String]]()
        var skipped = 0
        var partial = 0
        var valid = 0
        func counts() -> String { "valid=\(valid) partial=\(partial) skipped=\(skipped)" }
        func admit(_ sample: FollowSample) throws -> FollowSample {
            guard case let .reply(text,_,dark) = sample.result else {
                consecutive = 0
                return sample
            }
            let words = key(text)
            let fixture = key(dark ? "The orange boat is ready." : "The green balloon is rising.")
            guard !words.isEmpty, words.allSatisfy({ token in fixture.contains { $0.hasPrefix(token) } }) else {
                skipped += 1
                consecutive = 0
                return FollowSample(process:sample.process,result:.uncertain)
            }
            valid += 1
            if words != fixture { partial += 1 }
            consecutive = last == words ? consecutive + 1 : 1
            last = words
            if consecutive >= 3 && words == fixture && dark == (settled.count == 1) && settled.count < 2 {
                settled.append(words)
            }
            return sample
        }
    }

    static func liveInstant(_ reader: Reader) async throws {
        let pair = BenignPair()
        let start = now(), epoch = Date().timeIntervalSince1970
        let input = FollowWatch.Input(allowed: { CGPreflightScreenCaptureAccess() }, read: { pinned, progress in
            mark(.scan)
            let sample = try await FollowCapture.read(pinned:pinned) { stage in
                if stage == .capture { mark(.capture) }
                if stage == .recognition { mark(.image) }
                progress(stage)
            }
            mark(.result)
            return try await pair.admit(sample)
        })
        reset()
        reader.startFollowing(input:input, firstRead:true)
        defer { reader.stop(); reset() }
        var index = 0, ready = false, lastReport = start, bothMatched = true
        while reader.follow.active && now() - start < 150000 {
            if !ready && count(.result) >= 2 {
                log("READY clock=\(now()/1000)")
                ready = true
            }
            let settled = await pair.settled
            if now() - lastReport > 8000 {
                log("observations " + (await pair.counts()) + " submitted=\(reader.follow.count) finished=\(played.count)")
                lastReport = now()
            }
            if !reader.speaking && played.count > 0 && settled.count > index {
                let events = trace.withLock { $0 }
                guard let submit = events.first(where: { $0.0 == .submitted })?.1,
                      let signal = events.first(where: { $0.0 == .signal })?.1 else { throw FollowProblem.capture }
                func prior(_ event: Event) -> Double { events.last { $0.0 == event && $0.1 <= submit }?.1 ?? .nan }
                let beforePlayback = events.prefix { $0.0 != .play }
                let generated = beforePlayback.last { $0.0 == .rendered }?.1 ?? .nan
                let began = beforePlayback.last { $0.0 == .generation }?.1 ?? .nan
                let metrics = [("capture",prior(.image)-prior(.capture)), ("vision",prior(.recognized)-prior(.vision)),
                               ("generation",generated-began), ("audio",signal-generated),
                               ("scanToSignal",signal-prior(.scan))]
                let match = key(played.joined(separator:" ")) == settled[index]
                let truth = settled[index] == key(index == 0 ? "The green balloon is rising." : "The orange boat is ready.")
                log("note=\(index+1) chunks=\(played.count) count=\(reader.follow.count) match=\(match) truth=\(truth) signalClock=\(signal/1000) signalEpoch=\(epoch+(signal-start)/1000) " +
                    metrics.map { "\($0.0)=\(String(format:"%.1f",$0.1))" }.joined(separator:" "))
                log(await pair.counts())
                bothMatched = bothMatched && match && truth
                if index == 1 {
                    let submissions = reader.follow.count
                    let finishedCount = played.count
                    try await Task.sleep(for:.seconds(3))
                    guard reader.follow.active && reader.follow.count == submissions && played.count == finishedCount else { throw FollowProblem.capture }
                    guard bothMatched else {
                        log("FAIL played words differ from settled text")
                        throw FollowProblem.capture
                    }
                    log("PASS both isolated notes match settled text, no replay")
                    return
                }
                index += 1
                reset()
            }
            try await Task.sleep(for:.milliseconds(30))
        }
        log("Ended after \(Int(now()-start))ms active=\(reader.follow.active) " + (await pair.counts()) + " \(reader.follow.status)")
        throw FollowProblem.capture
    }
}
