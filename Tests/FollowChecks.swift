import AppKit
import ScreenCaptureKit

private func note(_ text: String, x: CGFloat = 100) -> OverlayResult {
    .reply(text, CGRect(x: x, y: 100, width: 220, height: 24), platter: false)
}

private actor DelayedOverlay {
    var calls = 0
    private var hold: CheckedContinuation<Void, Never>?
    func read(_ pid: Int32?) async -> FollowSample {
        calls += 1
        if calls == 3 { await withCheckedContinuation { hold = $0 } }
        return FollowSample(process: 500, result: note("A paused result"))
    }
    func release() { hold?.resume(); hold = nil }
}

private actor SlowStartup {
    private var held: CheckedContinuation<Void, Never>?
    var waiting: Bool { held != nil }
    func wait() async { await withCheckedContinuation { held = $0 } }
    func release() { held?.resume(); held = nil }
}

@MainActor
func followChecks() async throws {
    let display = CGRect(x: -1920, y: 20, width: 1920, height: 1080)
    func allowed(app: String = "Skydive", id: String = FollowCapture.bundle, pid: Int32 = 42,
                 layer: Int = 102, visible: Bool = true, titled: Bool = false,
                 frame: CGRect? = nil, window: UInt32 = 17) -> Bool {
        let owner = ReplySource(app: app, bundle: id, process: pid, window: window)
        return FollowCapture.Surface(owner: owner, layer: layer, untitled: !titled, onScreen: visible,
            frame: frame ?? display).eligible(process: 42, displays: [display, CGRect(origin: .zero, size: display.size)])
    }
    try check(allowed() && allowed(frame: CGRect(origin: .zero, size: display.size), window: 21),
              "Recreated Skydive overlay on another display is eligible")
    try check(!allowed(app: "Finder") && !allowed(id: "org.lookalike") && !allowed(pid: 43) &&
              !allowed(visible: false) && !allowed(titled: true) && !allowed(layer: 104) &&
              !allowed(layer: 106) && !allowed(frame: display.insetBy(dx: 24, dy: 20)),
              "Exclude other apps, PID changes, hidden windows, controls, cursor and non-overlay panels")
    let config = FollowCapture.configuration()
    try check(config.fileURL == nil && !config.showsCursor && !config.includeChildWindows && config.ignoreShadows,
              "Follow requests no cursor, children, shadows or saved screenshots")

    var filter = FollowFilter()
    func stable(_ text: String) -> String? {
        _ = filter.observe(note(text))
        _ = filter.observe(note(text))
        return filter.observe(note(text))
    }
    try check(filter.observe(note("One")) == nil && filter.observe(note("One")) == nil &&
              filter.observe(.uncertain) == nil && filter.observe(note("One")) == nil,
              "An uncertain frame interrupts stability")
    try check(stable("The next stop is 12.") == "The next stop is 12." &&
              filter.observe(note("THE next stop is 12", x: 1400)) == nil &&
              filter.observe(.noOverlay) == nil && stable("the next\nstop is 12") == nil,
              "Movement, reflow and overlay recreation do not repeat speech")
    try check(stable("The next stop is 12 tomorrow") == "tomorrow" &&
              stable("The next stop is 13.") == "The next stop is 13.", "Growth and meaningful number changes")
    for n in 0..<30 { _ = stable("Another ordinary note \(n)") }
    try check(stable("THE NEXT STOP IS 12!") == nil, "Duplicates stay suppressed past 24 distinct replies")
    var fast = FollowFilter(firstRead: true)
    try check(fast.observe(.uncertain) == nil && fast.observe(.empty) == nil &&
              fast.observe(note("The green")) == "The green" && fast.draft == nil &&
              fast.observe(note("The green balloon is rising.")) == "balloon is rising." &&
              fast.observe(note("THE GREEN")) == nil && fast.observe(.noOverlay) == nil &&
              fast.observe(note("The green\nballoon is rising!", x: 1400)) == nil,
              "First scan, growth from two words, movement and duplicate suppression")
    var retracted = false
    fast = FollowFilter(firstRead: true)
    try check(fast.observe(note("The green balloon is rising.")) != nil &&
              fast.observe(note("The blue balloon is rising."), retractOpening: {
                retracted = true; return true
              }) == "The blue balloon is rising." && retracted &&
              fast.observe(note("The green balloon is rising.")) == "The green balloon is rising." &&
              fast.observe(note("The blue balloon is rising.")) == nil,
              "Only an unscheduled correction releases a digest for future playback")
    var fragments = FollowFilter(firstRead:true)
    try check(fragments.observe(note("The ora")) == "The ora" &&
              fragments.observe(note("The orange boa"), retractOpening:{ true }) == "The orange boa" &&
              fragments.observe(note("The orange boat is ready."), retractOpening:{ true }) == "The orange boat is ready." &&
              fragments.observe(note("The orange boat is ready.")) == nil,
              "Unscheduled partial tokens can be replaced, settled text stays silent")
    var boundary = FirstScanWords()
    var growing = FollowFilter(firstRead:true)
    let first = ContinuousClock.now
    func scan(_ text: String, _ ms: Int) -> String? {
        growing.observe(boundary.readable(note(text), at:first + .milliseconds(ms)))
    }
    try check(scan("Th",0) == nil && scan("The gr",100) == nil &&
              scan("The green balloon is r",200) == "The green balloon" &&
              scan("The green balloon is ris",330) == nil &&
              scan("The green balloon is rising.",455) == "is rising." &&
              scan("The green balloon is rising.",800) == nil &&
              scan("Welcome",900) == nil && scan("Welcome",1250) == "Welcome" &&
              scan("Hello!",1300) == "Hello!",
              "Speak complete words on scan one, hold an unfinished tail, release unpunctuated notes")
    var cursor = FollowFilter(firstRead:true)
    try check(cursor.observe(note("The green balloon")) == "The green balloon" &&
              cursor.observe(note("The green balloon — is rising.")) == "is rising." &&
              cursor.observe(note("The green balloon is rising.|")) == nil &&
              cursor.observe(note("“The green balloon is rising.”")) == nil &&
              cursor.observe(note("The green balloon is rising… ▍")) == nil &&
              cursor.observe(note("The green balloon is rising at 12.")) == "at 12." &&
              cursor.observe(note("The green balloon is rising at 13.")) != nil,
              "No prefix replay with cursor, quotes or isolated punctuation, keep changed numbers")
    // Exercise both sides of the scheduling race, with an animated line
    // whose normalized words are identical on every frame.
    for retract in [false, true] {
        var edges = FirstScanWords()
        var history = FollowFilter(firstRead:true)
        var output = [String]()
        for (i, text) in ["The green balloon is rising", "The green balloon is rising. |",
                          "“The green balloon is rising.”", "The green balloon is rising.",
                          "The green balloon is rising ▍", "The green balloon is rising!"].enumerated() {
            let result = edges.readable(note(text, x: CGFloat(i * 100)), at:first + .milliseconds(150 * i))
            if let phrase = history.observe(result, retractOpening: {
                guard retract && !output.isEmpty else { return false }
                output.removeLast()
                return true
            }) { output.append(phrase) }
        }
        let words = output.joined(separator:" ").lowercased().split(whereSeparator:{ !$0.isLetter })
        try check(words == ["the","green","balloon","is","rising"],
                  "Moving balloon with punctuation changes reads exactly five words, retraction=\(retract)")
    }
    var changed = FollowFilter()
    _ = changed.observe(note("Early draft"))
    try check(changed.observe(note("Early draft")) == nil && changed.draft == "Early draft" &&
              changed.observe(.uncertain) == nil && changed.draft == nil,
              "A draft is silent and invalidated on an uncertain frame")
    _ = changed.observe(note("Early draft"))
    _ = changed.observe(note("Early draft"))
    try check(changed.observe(note("Final answer")) == nil && changed.draft == nil &&
              changed.observe(note("Final answer")) == nil && changed.draft == "Final answer" &&
              changed.observe(note("Final answer")) == "Final answer" && changed.draft == nil,
              "Replacement needs its own three consecutive accurate reads")
    _ = changed.observe(.empty)
    _ = changed.observe(note("Final answer"))
    try check(changed.observe(note("Final answer")) == nil && changed.draft == nil &&
              changed.observe(note("Final answer")) == nil, "Duplicates never start speculative synthesis")

    let watch = FollowWatch()
    let delayed = DelayedOverlay()
    var spoken: [String] = []
    var endings = 0
    var access = false
    let input = FollowWatch.Input(allowed: { access }, read: { pid, _ in await delayed.read(pid) })
    func start(_ feed: FollowWatch.Input) {
        watch.start(input: feed, interval: .milliseconds(4), speak: { spoken.append($0) }, ended: { endings += 1 })
    }
    start(input)
    try check(await delayed.calls == 0 && !watch.active && endings == 1, "Follow preflight denial blocks all capture")
    access = true
    start(input)
    for _ in 0..<100 {
        if await delayed.calls >= 3 { break }
        try await Task.sleep(for: .milliseconds(4))
    }
    watch.stop()
    start(.init(allowed: { access }, read: { _, _ in FollowSample(process: 600, result: note("New session")) }))
    await delayed.release()
    try await Task.sleep(for: .milliseconds(70))
    try check(await delayed.calls == 3 && spoken == ["New session"] && watch.active && watch.count == 1,
              "Stop drops a late stable result even across immediate restart")
    access = false
    try await Task.sleep(for: .milliseconds(45))
    try check(!watch.active && watch.count == 0 && endings == 3, "Revocation cancels the session and playback")
    start(.init(allowed: { true }, read: { pinned, _ in
        FollowSample(process: pinned == nil ? 7 : 8, result: note("Unexpected replacement"))
    }))
    try await Task.sleep(for: .milliseconds(50))
    try check(!watch.active && watch.status == FollowProblem.owner.message && spoken.count == 1,
              "A process change cannot inherit a live session")
    let warmup = SlowStartup()
    let source = DelayedOverlay()
    start(.init(allowed: { true }, prepare: { await warmup.wait() },
                read: { pid, _ in await source.read(pid) }))
    for _ in 0..<100 {
        if await warmup.waiting { break }
        try await Task.sleep(for: .milliseconds(4))
    }
    try check(await warmup.waiting && watch.status.hasPrefix(FollowStage.preparation.rawValue),
              "Slow model preparation has a distinct status")
    watch.stop()
    await warmup.release()
    try await Task.sleep(for: .milliseconds(40))
    try check(await source.calls == 0 && !watch.active, "Stop during preparation prevents even the first live frame")

    let hung = SlowStartup()
    watch.start(input: .init(allowed: { true }, read: { _, progress in
        await progress(.recognition)
        await hung.wait()
        return FollowSample(process: 3, result: note("Late recognition"))
    }), timeout: .milliseconds(50), speak: { spoken.append($0) }, ended: { endings += 1 })
    for _ in 0..<100 {
        if !watch.active { break }
        try await Task.sleep(for: .milliseconds(4))
    }
    try check(!watch.active && watch.status == FollowProblem.timeout(.recognition).message,
              "Watchdog reports the stalled step without waiting on the native call")
    let before = endings
    await hung.release()
    try await Task.sleep(for: .milliseconds(30))
    try check(endings == before && spoken == ["New session"], "Timed-out OCR cannot deliver a late result")
}

func followVisionChecks() throws {
    func render(x: Int, y: Int, platter: Bool = false, opaque: Bool = false, extra: Bool = false,
                scale: Int = 1, solid: Bool = false, lines: [String] = ["The river is blue."]) throws -> OverlayResult {
        let frame = CGRect(x: 0, y: 0, width: 1200, height: 640)
        guard let ctx = CGContext(data: nil, width: 1200*scale, height: 640*scale, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure("Canvas") }
        ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        if opaque { ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(frame) }
        func draw(_ lines: [String], _ x: Int, _ y: Int) {
            let items = lines.map { CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: [
                .font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.white
            ])) }
            if platter {
                let width = items.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0
                let box = CGRect(x: x-16, y: y-14, width: Int(width)+32, height: 44+26*(items.count-1))
                ctx.setFillColor(gray: 0.12, alpha: solid ? 1 : 0.92)
                ctx.addPath(CGPath(roundedRect: box, cornerWidth: 12, cornerHeight: 12, transform: nil))
                ctx.fillPath()
            }
            for (i, line) in items.reversed().enumerated() {
                ctx.textPosition = CGPoint(x: x, y: y + i * 26)
                CTLineDraw(line, ctx)
            }
        }
        draw(lines, x, y)
        if extra { draw(["An unrelated label"], 800, 550) }
        guard let image = ctx.makeImage() else { throw Failure("Synthetic image") }
        return try AnnotationOCR.read(image, points: frame.size)
    }
    var filter = FollowFilter()
    var fast = FollowFilter(firstRead:true)
    var instant: [String] = []
    var phrases: [String] = []
    for (x, y, platter, scale, solid) in [(50, 570, false, 1, false), (930, 60, false, 1, false), (480, 290, true, 2, false), (780, 310, true, 1, true)] {
        let result = try render(x: x, y: y, platter: platter, scale: scale, solid: solid)
        guard case .reply(let text, _, let style) = result, style == platter,
              text.lowercased().filter(\.isLetter) == "theriverisblue" else { throw Failure("Fixture at \(x) missed") }
        for _ in 0..<4 {
            if let phrase = filter.observe(result) { phrases.append(phrase) }
            if let phrase = fast.observe(result) { instant.append(phrase) }
        }
    }
    try check(instant == phrases, "First scan speaks the same words once across positions and backgrounds")
    try check(phrases.count == 1, "Vision finds ordinary text1 and translucent and solid platter notes at four positions and speaks once")
    for style in [false, true] {
        let changed = try render(x: 325, y: 120, platter: style, lines: ["Here is the answer.", "The garden is green."])
        guard case .reply(let text, _, _) = changed else { throw Failure("Wrapped note missed") }
        try check(text.lowercased().filter(\.isLetter) == "hereistheanswerthegardenisgreen",
                  "Ordered multiline \(style ? "platter" : "backgroundless") text")
    }
    for result in try [render(x: 40, y: 80, opaque: true), render(x: 40, y: 80, extra: true),
                       render(x: 40, y: 80, platter: true, extra: true), render(x: 40, y: 80, lines: []),
                       render(x: -40, y: 200, platter: true)] {
        if case .reply = result { throw Failure("Unexpected text from a rejected surface") }
    }
    try check(true, "Opaque desktop, disjoint annotations, blank and clipped overlays stay silent")
}
