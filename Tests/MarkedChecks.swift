import Foundation
import AppKit

private let owner = ReplySource(app: "Skydive", bundle: "test.fixture", process: 234, window: 789)
private let code = "746253"
private let ready = "Read 746253 ready End 746253"
private let answer = "Read 746253 The answer is 42 End 746253"

private func frame(_ text: String, _ source: ReplySource = owner, confidence: Float = 1) -> MarkedFrame {
    MarkedFrame(source: source, lines: [.init(text, confidence: confidence)])
}

private actor FakePanels {
    private(set) var calls = 0
    private var sample = [frame(ready)]
    private var suspended: CheckedContinuation<[MarkedFrame], Never>?
    private var holdAt: Int?
    private(set) var cancelledOnReturn: Bool?
    func set(_ input: [MarkedFrame]) { sample = input }
    func holdSecondRead(of input: [MarkedFrame]) {
        sample = input
        holdAt = calls + 2
    }
    var waiting: Bool { suspended != nil }
    func release() {
        suspended?.resume(returning: sample)
        suspended = nil
    }
    func read(_ pinned: ReplySource?) async throws -> [MarkedFrame] {
        calls += 1
        if let pinned, pinned != owner { throw MarkedWatch.Problem.lost }
        if calls == holdAt {
            let result = await withCheckedContinuation { suspended = $0 }
            cancelledOnReturn = Task.isCancelled
            return result
        }
        return sample
    }
}

@MainActor
func markedChecks() async throws {
    let other = ReplySource(app: "Finder", bundle: "test.finder", process: 2, window: 4)
    let otherPanel = ReplySource(app: owner.app, bundle: owner.bundle, process: owner.process, window: 790)
    let restarted = ReplySource(app: owner.app, bundle: owner.bundle, process: 235, window: owner.window)
    try check((try? MarkedCapture.validate([owner], pinned: owner)) != nil,
              "Confirmed source passes the capture gate")
    try check((try? MarkedCapture.validate([], pinned: nil)) == nil &&
              (try? MarkedCapture.validate([other], pinned: nil)) == nil &&
              (try? MarkedCapture.validate([owner, restarted], pinned: nil)) == nil &&
              (try? MarkedCapture.validate([otherPanel], pinned: owner)) == nil,
              "No screen fallback on absent, unrelated, ambiguous or replaced source")
    let samples: [(String, [MarkedFrame])] = [
        ("Finder label", [frame("Documents", other)]),
        ("Marked text in a different app", [frame(answer, other)]),
        ("Matching app with the wrong window", [frame(answer, otherPanel)]),
        ("Changed source process", [frame(answer, restarted)]),
        ("Unmarked bubble-shaped text", [frame("The answer is 42")]),
        ("Empty or hidden content", []),
        ("Wrong code", [frame("Read 111111 The answer is 42 End 111111")]),
        ("Missing end marker", [frame("Read 746253 Private text")]),
        ("Marker inside instructions", [frame("Please reply with " + answer)]),
        ("Low confidence", [frame(answer, confidence: 0.4)]),
        ("Multiple candidates", [frame(answer), frame(ready)]),
        ("Split observations", [MarkedFrame(source: owner, lines: [.init("Read 746253"), .init("Other content"), .init("End 746253")])]),
        ("Multiline observation", [frame("Read 746253 first\nsecret End 746253")]),
        ("A different tag nested in a reply", [frame("Read 746253 Read 123456 text End 123456 End 746253")]),
        ("Nested tags", [frame("Read 746253 " + answer + " End 746253")])
    ]
    for (name, frames) in samples {
        var filter = MarkerFilter(code: code)
        try check((0..<3).allSatisfy { _ in filter.observe(frames, pinned: owner) == nil }, name + " remains silent")
    }
    var filter = MarkerFilter(code: code)
    let valid = [frame(answer)]
    try check(filter.observe(valid, pinned: owner) == nil &&
              filter.observe([], pinned: owner) == nil &&
              filter.observe(valid, pinned: owner) == nil &&
              filter.observe(valid, pinned: owner)?.body == "The answer is 42", "Two uninterrupted matching samples required")

    let watch = MarkedWatch()
    let fake = FakePanels()
    var allowed = false
    var spoken: [String] = []
    var stopped = 0
    let input = MarkedWatch.Input(allowed: { allowed }, read: { try await fake.read($0) })
    func start(timeout: Duration = .seconds(4)) {
        watch.start(input: input, code: code, interval: .milliseconds(6), timeout: timeout,
                    speak: { spoken.append($0) }, ended: { stopped += 1 })
    }
    start()
    try check(await fake.calls == 0 && !watch.active, "Denied access never reads a frame")
    allowed = true
    await fake.set(valid)
    start(timeout: .milliseconds(60))
    watch.confirm()
    try await until { !watch.active }
    try check(spoken.isEmpty && watch.phase == .failed(MarkedWatch.Problem.timeOut.message),
              "No test reply means no activation or speech")
    await fake.set([frame(ready)])
    start()
    try await until { watch.phase == .confirm }
    let count = await fake.calls
    await fake.set(valid)
    try await Task.sleep(for: .milliseconds(40))
    try check(await fake.calls == count && spoken.isEmpty, "Calibration pauses capture until explicit confirmation")
    watch.confirm()
    try await until { spoken.count == 1 }
    watch.submit("THE  answer\nis 42.")
    watch.submit(answer)
    try check(spoken == ["The answer is 42"], "Marked reply followed by direct text speaks once")
    watch.submit("Meeting at 10.")
    await fake.set([frame("Read 746253 Meeting at 10 End 746253")])
    let previousCalls = await fake.calls
    // A third poll proves the watcher has processed two matching frames.
    try await until { await fake.calls >= previousCalls + 3 }
    try check(spoken.count == 2, "Direct text followed by marked reply speaks once")
    await fake.set([frame("Read 746253 Meeting at 11 End 746253")])
    try await until { spoken.count == 3 }
    try check(spoken.last == "Meeting at 11", "Changed numbers remain distinct")
    watch.submit("Meeting at 11 tomorrow")
    try check(spoken.last == "tomorrow", "Cross-input extension speaks only the added words")
    allowed = false
    try await until { !watch.active }
    try check(stopped == 3 && watch.code.isEmpty, "Access loss stops polling and clears session")
    allowed = true
    await fake.set([frame(ready)])
    start()
    try await until { watch.phase == .confirm }
    watch.submit("Meeting at 10.")
    try check(spoken.count == 5, "A fresh session can repeat text")
    // Arm the second matching read while capture is paused. Polling after
    // confirm() can miss both reads on a busy runner and stop after speech.
    let before = await fake.calls
    await fake.holdSecondRead(of: valid)
    watch.confirm()
    try await until { await fake.waiting }
    try check(await fake.calls == before + 2 && spoken.count == 5 && watch.phase == .watching,
              "Stop fixture holds the confirming read before speech")
    watch.stop()
    await fake.release()
    try await until { await fake.cancelledOnReturn != nil }
    try check(await fake.cancelledOnReturn == true && stopped == 4 && spoken.count == 5 && !watch.active,
              "Stop discards a late read")
}

/// Vision sees generated fixture images only. No window or screenshot APIs.
func markedVisionChecks() throws {
    for dark in [false, true] {
        guard let ctx = CGContext(data: nil, width: 1600, height: 500, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure("Synthetic frame allocation failed")
        }
        ctx.setFillColor(gray: 0.5, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 1600, height: 500))
        for (i, line) in ["Finder label", answer, "Other text"].enumerated() {
            let box = CGRect(x: i == 1 ? 160 : 35, y: 30 + i * 155, width: 1400, height: 120)
            ctx.setFillColor(gray: dark ? 0.08 : 1, alpha: 1)
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: 28, cornerHeight: 28, transform: nil))
            ctx.fillPath()
            ctx.textPosition = CGPoint(x: box.minX + 30, y: box.minY + 43)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: [
                .font: NSFont.systemFont(ofSize: 50), .foregroundColor: dark ? NSColor.white : NSColor.black
            ])), ctx)
        }
        guard let image = ctx.makeImage() else { throw Failure("No synthetic frame") }
        let lines = try MarkedCapture.lines(in: image)
        var filter = MarkerFilter(code: code)
        let source = [MarkedFrame(source: owner, lines: lines)]
        _ = filter.observe(source, pinned: owner)
        try check(lines.count >= 3 && filter.observe(source, pinned: owner)?.body == "The answer is 42",
                  "Vision isolates the coded line among decoys on a synthetic " + (dark ? "dark" : "light") + " surface")
    }
}
