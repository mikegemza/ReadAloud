import AppKit
import AVFoundation
import Synchronization

/// Standalone developer binary. Monotonic timing only. The packaged app has
/// none of these hooks. Keep real capture opt-in and mute the test player.
@main @MainActor
enum LatencyCheck {
    enum Event: Sendable { case scan, capture, image, vision, recognized, result, submitted, generation, rendered, play, moving, boat, balloon, signal, finished }
    nonisolated static let trace = Mutex<[(Event, Double)]>([])
    nonisolated static func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
    nonisolated static func mark(_ event: Event) {
        trace.withLock { $0.append((event, now())) }
    }
    static var onset: Double?
    static func log(_ value: String) { FileHandle.standardOutput.write(Data((value + "\n").utf8)) }

    static func started(_ player: AVAudioPlayer, wav: Data) {
        precondition(player.volume == 0)
        mark(.play)
        let lead = wav.dropFirst(44).withUnsafeBytes { data -> Double in
            let pcm = data.bindMemory(to: Int16.self)
            let i = pcm.firstIndex(where: { abs(Int($0)) > 300 }) ?? pcm.count
            return Double(i) / Double(pcm.count) * player.duration
        }
        Task {
            while player.isPlaying && player.currentTime <= 0 { try? await Task.sleep(for: .milliseconds(2)) }
            mark(.moving)
            while player.isPlaying && player.currentTime < lead { try? await Task.sleep(for: .milliseconds(2)) }
            onset = now()
        }
    }

    nonisolated static func fixture(_ dark: Bool, long: Bool, custom: [String]? = nil) -> CGImage {
        let ctx = CGContext(data:nil, width:1920, height:1080, bitsPerComponent:8, bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceRGB(), bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        let lines = custom ?? (long ? ["The garden is green and the birds are singing today.",
                            "There is a little path between the trees by the river.",
                            "The sun is rising over the mountains in the distance."] :
                    [dark ? "The orange boat is ready." : "The green balloon is rising."])
        let x = dark ? 1150 : 220, y = dark ? 240 : 750
        let rows = lines.map { CTLineCreateWithAttributedString(NSAttributedString(string:$0,attributes:[
            .font:NSFont.systemFont(ofSize:20), .foregroundColor:NSColor.white])) }
        let width = Int(rows.map { CTLineGetTypographicBounds($0,nil,nil,nil) }.max()!)
        if dark {
            ctx.setFillColor(gray:0.1,alpha:1)
            ctx.addPath(CGPath(roundedRect:CGRect(x:x-16,y:y-14,width:width+32,height:44+26*(rows.count-1)),
                               cornerWidth:12,cornerHeight:12,transform:nil))
            ctx.fillPath()
        }
        for (i,row) in rows.reversed().enumerated() {
            ctx.textPosition=CGPoint(x:x,y:y+i*26)
            CTLineDraw(row,ctx)
        }
        return ctx.makeImage()!
    }

    static func trial(_ reader: Reader, dark: Bool, long: Bool, live: Bool, cold: Bool, phase: Int) async throws {
        let tile = fixture(dark,long:long)
        let delay = Double(phase)
        let start = now()
        let visible = start + delay
        onset = nil
        trace.withLock { $0.removeAll() }
        let input = FollowWatch.Input(allowed: { !live || CGPreflightScreenCaptureAccess() }, read: { pid, progress in
            guard now() >= visible else { return FollowSample(process:pid ?? 1,result:.empty) }
            mark(.scan)
            let result: FollowSample
            if live {
                result = try await FollowCapture.read(pinned:pid) { step in
                    if step == .capture { mark(.capture) }
                    if step == .recognition { mark(.image) }
                    progress(step)
                }
            } else {
                mark(.capture)
                mark(.image)
                result = try FollowSample(process:1, result:AnnotationOCR.read(tile,points:CGSize(width:1920,height:1080)))
            }
            mark(.result)
            guard case .reply(let text,_,let style) = result.result, style == dark else { throw FollowProblem.capture }
            let expected = dark ? "theorangeboatisready" : "thegreenballoonisrising"
            guard long ? text.count > 125 : text.lowercased().filter(\.isLetter) == expected else { throw FollowProblem.capture }
            return result
        })
        reader.startFollowing(input:input)
        while onset == nil && reader.follow.active && now()-start < 30000 {
            try await Task.sleep(for:.milliseconds(5))
        }
        guard let onset, reader.follow.count == 1, reader.engine == .kokoro else {
            log("FAIL fixture was not spoken via Kokoro, dark=\(dark), long=\(long)")
            exit(1)
        }
        let events=trace.withLock { $0 }
        reader.stop()
        func at(_ event:Event) -> Double { events.first { $0.0 == event }!.1 }
        func total(_ a:Event,_ b:Event) -> Double {
            let t=events.prefix {$0.0 != .submitted}
            return zip(t.filter{$0.0==a},t.filter{$0.0==b}).reduce(0) {$0+($1.1.1-$1.0.1)}
        }
        func ms(_ n:Double) -> String { String(format:"%.1f",n) }
        precondition(events.prefix{$0.0 != .submitted}.filter{$0.0 == .recognized}.count == 3)
        let values:[(String,Double)] = [("wait",at(.scan)-visible),("discovery",total(.scan,.capture)),
            ("shot",total(.capture,.image)),("crop",total(.image,.vision)),("vision",total(.vision,.recognized)),
            ("toSubmit",at(.submitted)-visible),("headStart",at(.submitted)-at(.generation)),
            ("render",at(.rendered)-at(.generation)),("remaining",max(0,at(.rendered)-at(.submitted))),("play",at(.play)-max(at(.rendered),at(.submitted))),
            ("clock",at(.moving)-at(.play)),("lead",onset-at(.moving)),("total",onset-visible)]
        log("\(live ? "window" : "generated") \(cold ? "first" : "warm") \(dark ? "dark" : "plain") \(long ? "long" : "short") phase=\(phase) " + values.map {"\($0.0)=\(ms($0.1))"}.joined(separator:" "))
        try await Task.sleep(for:.milliseconds(110))
    }

    // Only these two test notes are allowed to reach the muted test queue.
    // Ignore the existing balloon until the initial change to a boat.
    private actor Pair {
        var boatSeen = false
        var balloonSeen = false
        func check(_ sample: FollowSample) throws -> FollowSample {
            guard case let .reply(text,_,dark) = sample.result else { return sample }
            let key = text.lowercased().filter(\.isLetter)
            if dark && key == "theorangeboatisready" {
                if !boatSeen { mark(.boat) }
                boatSeen = true
            } else if !dark && key == "thegreenballoonisrising" {
                guard boatSeen else { return FollowSample(process:sample.process,result:.empty) }
                if !balloonSeen { mark(.balloon) }
                balloonSeen = true
            } else { throw FollowProblem.capture }
            return sample
        }
    }

    static func transitions(_ reader:Reader) async throws {
        let pair = Pair()
        trace.withLock { $0.removeAll() }
        let origin = now()
        let epoch = Date().timeIntervalSince1970
        let input = FollowWatch.Input(allowed: { CGPreflightScreenCaptureAccess() }, read: { pid, progress in
            mark(.scan)
            let sample = try await FollowCapture.read(pinned:pid) { step in
                if step == .capture { mark(.capture) }
                if step == .recognition { mark(.image) }
                progress(step)
            }
            mark(.result)
            return try await pair.check(sample)
        })
        onset = nil
        reader.startFollowing(input:input)
        defer { reader.stop() }
        var observed = 0, announced = false
        while reader.follow.active && now()-origin < 150000 {
            if !announced && now()-origin > 1700 {
                log("READY epoch=\(epoch)"); announced = true
            }
            if let moment=onset {
                onset=nil
                observed += 1
                let events=trace.withLock { $0 }
                let summary=events.filter { $0.0 == .boat || $0.0 == .balloon || $0.0 == .submitted ||
                    $0.0 == .generation || $0.0 == .rendered || $0.0 == .play || $0.0 == .moving }
                log("onsetEpoch=\(epoch+(moment-origin)/1000) count=\(reader.follow.count) " +
                    summary.map { "\($0.0)=\(Int($0.1-origin))" }.joined(separator:" "))
                if observed == 2 {
                    try await Task.sleep(for:.seconds(4))
                    guard reader.follow.active, reader.follow.count == 2 && onset == nil else {throw FollowProblem.capture}
                    log("PASS two submissions, no replay")
                    return
                }
            }
            try await Task.sleep(for:.milliseconds(25))
        }
        throw FollowProblem.capture
    }

    private actor Feed {
        var value: OverlayResult = .empty
        func set(_ text:String) { value = text.isEmpty ? .empty : .reply(text,.zero,platter:false) }
        func sample() -> FollowSample { FollowSample(process:1,result:value) }
    }

    static func exercise(_ reader:Reader) async throws {
        let feed = Feed()
        let input = FollowWatch.Input(allowed: { true }, read: { _,_ in await feed.sample() })
        func until(_ ready: () -> Bool) async throws {
            let end = now() + 12000
            while !ready() {
                guard now() < end else { throw FollowProblem.timeout(.recognition) }
                try await Task.sleep(for:.milliseconds(10))
            }
        }
        func plays() -> Int { trace.withLock { $0.filter { $0.0 == .play }.count } }
        trace.withLock { $0.removeAll() }
        await feed.set("A draft that should never play.")
        reader.startFollowing(input:input)
        try await until { reader.preparingDraft }
        reader.stop()
        try await Task.sleep(for:.milliseconds(1200))
        precondition(plays() == 0 && !reader.kokoroPlaying && !reader.preparingDraft)
        log("PASS Stop during speculative generation stays silent")

        reader.startFollowing(input:input)
        try await until { reader.preparingDraft }
        await feed.set("")
        try await until { !reader.preparingDraft }
        precondition(plays() == 0 && reader.follow.count == 0)
        log("PASS disappearing draft makes no player")
        let long = "The first sentence is ready to hear. " +
            "The second sentence should play after it in full, without skipping a single word or starting twice."
        precondition(reader.chunks(long).count == 2 && reader.chunks(long).joined(separator:" ") == long)
        await feed.set(long)
        try await until { plays() == 2 }
        try await until { !reader.speaking }
        precondition(reader.follow.count == 1 && plays() == 2)
        log("PASS two ordered chunks, one submission, unchanged text stays silent")
        await feed.set("A different reply should play only once.")
        try await until { reader.kokoroPlaying }
        await feed.set("A queued message should not reach playback.")
        try await until { reader.follow.count == 3 }
        let before = plays()
        reader.stop()
        try await Task.sleep(for:.seconds(1))
        precondition(plays() == before && !reader.kokoroPlaying && !reader.follow.active && !reader.speaking)
        log("PASS Stop cancels current playback and queued reply")
    }

    static func main() async {
        do { try await run() }
        catch { log("Timing check incomplete. Check local Vision, voice and expected fixture."); exit(1) }
    }

    static func run() async throws {
        _ = NSApplication.shared
        precondition(DirectCheck.enabled)
        if CommandLine.arguments.contains("--settings") {
            try await SettingsChecks.run()
            await Kokoro.shared.shutdown()
            return
        }
        let live = CommandLine.arguments.contains("--live")
        let reader=Reader()
        while reader.checkingEngines {try await Task.sleep(for:.milliseconds(25))}
        guard reader.kokoroAvailable else {exit(1)}
        reader.chooseEngine(.kokoro)
        reader.kokoroVoice = .fableGeorge
        reader.rate = 1.25
        reader.mode = .follow
        let t=now()
        try await FollowPreparation.shared.prepare()
        log("Vision preparation ms \(Int(now()-t))")
        if CommandLine.arguments.contains("--instant") {
            try await instant(reader)
            await Kokoro.shared.shutdown()
            return
        }
        try await trial(reader,dark:false,long:false,live:false,cold:true,phase:0)
        if CommandLine.arguments.contains("--exercise") {
            try await exercise(reader)
            await Kokoro.shared.shutdown()
            return
        }
        if CommandLine.arguments.contains("--transitions") {
            try await transitions(reader)
            await Kokoro.shared.shutdown()
            return
        }
        for phase in (live ? [0,0,0] : [0,80,220,400]) {
            for dark in (live ? [CommandLine.arguments.contains("--dark")] : [false,true]) {
                try await trial(reader,dark:dark,long:false,live:live,cold:false,phase:phase)
            }
        }
        if !live {
            for dark in [false,true] { try await trial(reader,dark:dark,long:true,live:false,cold:false,phase:0) }
        }
        await Kokoro.shared.shutdown()
    }
}
