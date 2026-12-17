import Foundation
import CryptoKit
import Observation

struct FollowSample: Sendable {
    let process: Int32
    let result: OverlayResult
}

enum FollowStage: String, Sendable {
    case preparation = "Preparing local text recognition"
    case discovery = "Finding the Skydive overlay"
    case capture = "Capturing the isolated overlay"
    case recognition = "Reading the captured overlay"
}

enum FollowProblem: Error {
    case owner, access, capture, display, preparation, timeout(FollowStage)
    var message: String {
        switch self {
        case .owner: "Open Skydive and try again. A single verified Skydive process is required."
        case .access: "Screen recording access is off for Read Aloud. Direct text still works."
        case .capture: "Couldn’t read the isolated overlay. Check screen access and restart following."
        case .display: "Display setup changed. Restart following."
        case .preparation: "Local text recognition couldn’t start. Quit and reopen Read Aloud."
        case .timeout(let stage): "\(stage.rawValue) timed out. Following stopped. Try again."
        }
    }
}

/// A typewriter animation can expose the start of a word as a confident
/// recognition. A space proves the preceding word is complete. When there
/// is no sentence terminator, let only the trailing fragment settle.
struct FirstScanWords {
    private var line = ""
    private var changed = ContinuousClock.now

    mutating func readable(_ result: OverlayResult, at time: ContinuousClock.Instant = .now) -> OverlayResult {
        guard case let .reply(text, box, platter) = result else {
            line = ""
            return result
        }
        if text != line { line = text; changed = time }
        let end = text.trimmingCharacters(in: CharacterSet(charactersIn: "”’\"')]}"))
        if let final = end.last, ".!?。！？".contains(final) { return result }
        guard changed.duration(to: time) < .milliseconds(310) else { return result }
        let words = text.split(whereSeparator: \.isWhitespace)
        var safe = words.dropLast()
        // Keep a dangling article or linking verb with the next word.
        if let last = safe.last, ["the","an","a","is","are","was","were","to"].contains(last.lowercased()) {
            safe = safe.dropLast()
        }
        guard !safe.isEmpty else { return .empty }
        return .reply(safe.joined(separator: " "), box, platter: platter)
    }
}

/// Geometry is deliberately absent from the history key. Keep only digests
/// for older passages, and discard the entire history on Stop.
struct FollowFilter {
    let firstRead: Bool
    init(firstRead: Bool = false) { self.firstRead = firstRead }

    private var pending: [String] = []
    private var repeats = 0
    private var last: [String] = []
    private var lastWasWhole = false
    private var seen: Set<SHA256.Digest> = []
    private(set) var draft: String?
    var confirmations: Int { repeats }

    mutating func observe(_ result: OverlayResult, retractOpening: () -> Bool = { false }) -> String? {
        draft = nil
        guard case .reply(let text, _, _) = result else {
            pending = []
            repeats = 0
            return nil
        }
        // Keep original indices for the suffix. A cursor or standalone dash
        // can otherwise break the alignment and replay the entire sentence.
        let words = firstRead ? text.split { !$0.isLetter && !$0.isNumber }
                              : text.split(whereSeparator: \.isWhitespace)
        let tokens = firstRead ? words.map { $0.lowercased() } :
            words.map { $0.lowercased().trimmingCharacters(
                in: CharacterSet(charactersIn: ".,!?;:…“”\"")) }.filter { !$0.isEmpty }
        guard !tokens.isEmpty else { pending = []; repeats = 0; return nil }
        let consecutive = !pending.isEmpty
        if pending != tokens {
            pending = tokens
            repeats = 1
        } else {
            repeats += 1
        }
        let commit = firstRead ? 1 : 3
        guard repeats == commit || (!firstRead && repeats == 2) else { return nil }
        let hash = SHA256.hash(data: Data(tokens.joined(separator: " ").utf8))
        guard !seen.contains(hash) else { return nil }
        // Even a suppressed shrinking prefix stays suppressed after another reply.
        if repeats == commit { seen.insert(hash) }
        // The first frame may contain just one or two words of a growing note.
        let prefix = last.count >= (firstRead ? 1 : 3)
        if prefix && last.starts(with: tokens) { return nil }
        var skip = prefix && tokens.starts(with: last) ? last.count : 0
        if firstRead, let tail = last.last, tokens.count >= last.count,
           tokens.starts(with: last.dropLast()), tokens[last.count - 1].hasPrefix(tail) {
            // The last token may have been only the beginning of a word.
            // Retain completed words if the player has already started.
            let midWord = tokens[last.count - 1] != tail
            if midWord { skip = last.count - 1 }
            if consecutive && lastWasWhole && (midWord || last.count <= 3) && retractOpening() {
                skip = 0
            }
        } else if firstRead && consecutive && lastWasWhole && last.count >= 3 && last.count == tokens.count &&
            zip(last, tokens).filter({ $0 != $1 }).count == 1 && retractOpening() {
            // A one-word revision replaced an unscheduled opening. Allow the
            // original to be read later if the text changes back.
            seen.remove(SHA256.hash(data: Data(last.joined(separator: " ").utf8)))
        }
        let phrase: String
        if skip > 0 && words.count == tokens.count {
            phrase = firstRead ? String(text[words[skip].startIndex...]) :
                words.dropFirst(skip).joined(separator: " ")
        } else {
            phrase = text
        }
        if repeats == 2 { draft = phrase; return nil }
        last = tokens
        lastWasWhole = phrase == text
        return phrase
    }
}

@MainActor @Observable
final class FollowWatch {
    typealias Progress = @MainActor @Sendable (FollowStage) -> Void
    struct Input {
        let allowed: () -> Bool
        var prepare: @Sendable () async throws -> Void = {}
        let read: @Sendable (Int32?, Progress) async throws -> FollowSample
    }
    private(set) var active = false
    private(set) var count = 0
    private(set) var status = ""
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var stage = FollowStage.preparation
    @ObservationIgnored private var started: ContinuousClock.Instant?
    @ObservationIgnored private var onEnd: (() -> Void)?

    func start(input: Input, interval: Duration = .milliseconds(550), timeout: Duration = .seconds(60),
               firstRead: Bool = false,
               retractOpening: @escaping () -> Bool = { false },
               prepareSpeech: @escaping (String?) -> Void = { _ in },
               speak: @escaping (String) -> Void, ended: @escaping () -> Void) {
        guard !active else { return }
        onEnd = ended
        active = true
        guard input.allowed() else { stop(.access); return }
        stage = .preparation
        started = .now
        status = "\(stage.rawValue)…"
        // Do not wait on an uncooperative native call to surface a timeout.
        // Cancellation prevents a delayed callback from reviving an old watch.
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: min(.seconds(1), timeout)) }
                catch { return }
                guard let self else { return }
                guard input.allowed() else { stop(.access); return }
                guard let started else { continue }
                let elapsed = started.duration(to: .now)
                if elapsed >= timeout { stop(.timeout(stage)); return }
                if elapsed >= .seconds(1) {
                    let hint = stage == .preparation ? "First use may take 30–60 seconds. Leave Follow on." : "Please wait."
                    status = "\(stage.rawValue)… \(elapsed.components.seconds) s. \(hint)"
                }
            }
        }
        job = Task { [weak self] in
            var filter = FollowFilter(firstRead: firstRead)
            var boundary = FirstScanWords()
            var pinned: Int32?
            var firstScan = ContinuousClock.now
            do {
                try Task.checkCancellation()
                try await input.prepare()
                try Task.checkCancellation()
                guard let self else { return }
                status = "\(FollowStage.discovery.rawValue)…"
                while !Task.isCancelled {
                    guard input.allowed() else { throw FollowProblem.access }
                    stage = .discovery
                    let scanStart = ContinuousClock.now
                    started = scanStart
                    let sample = try await input.read(pinned) { [weak self] step in
                        guard !Task.isCancelled else { return }
                        self?.stage = step
                    }
                    try Task.checkCancellation()
                    started = nil
                    guard input.allowed() else { throw FollowProblem.access }
                    guard sample.process > 0, pinned == nil || sample.process == pinned else {
                        throw FollowProblem.owner
                    }
                    pinned = sample.process
                    // Delayed results must never finish a partially stable reply.
                    if scanStart.duration(to: .now) > .seconds(4) {
                        boundary = FirstScanWords()
                        _ = filter.observe(.uncertain)
                        prepareSpeech(nil)
                        status = "Slow scan. Checking the current overlay again…"
                        try await Task.sleep(for: interval)
                        continue
                    }
                    switch sample.result {
                    case .noOverlay: status = "Waiting for a supported Skydive overlay."
                    case .empty: status = "Waiting for a Skydive annotation."
                    case .uncertain: status = "Can’t isolate one clear annotation. Skipping this view."
                    case .reply: status = "Following Skydive annotations."
                    }
                    let readable = firstRead ? boundary.readable(sample.result) : sample.result
                    var replaced = false
                    let phrase = filter.observe(readable) {
                        replaced = retractOpening()
                        return replaced
                    }
                    if let phrase {
                        #if LATENCY_CHECK
                        LatencyCheck.mark(.submitted)
                        #endif
                        if !replaced { count += 1 }
                        speak(phrase)
                    } else {
                        prepareSpeech(filter.draft)
                    }
                    if firstRead {
                        // Bound capture load. Never queue concurrent scans or catch up
                        // with a burst after a slow Vision or ScreenCaptureKit call.
                        // Recheck a new fragment while the first buffer renders.
                        // This never delays first-scan speech.
                        let recheck: Bool
                        if case .reply(let text, _, _) = sample.result, let end = text.last {
                            recheck = filter.confirmations == 1 && !".!?".contains(end)
                        } else { recheck = false }
                        let next = scanStart + min(interval, .milliseconds(recheck ? 120 : 200))
                        try await Task.sleep(until: max(next, .now + min(interval, .milliseconds(40))),
                                             clock: .continuous)
                        continue
                    }
                    // Overlap inference with confirmation. Preserve three independent
                    // accurate reads spanning at least 2 * interval (1.1 s normally).
                    // Time scans from their starts, without back-to-back catch-up.
                    let poll = filter.confirmations >= 3 ? interval : min(interval, .milliseconds(360))
                    // Measure from completion, not the start of a possibly slow
                    // first read. The final image is always captured after this.
                    if filter.confirmations == 1 { firstScan = .now }
                    let next = filter.confirmations == 2 ? firstScan + interval * 2 : scanStart + poll
                    try await Task.sleep(until: max(next, .now + min(interval, .milliseconds(70))),
                                         clock: .continuous)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.stop(error as? FollowProblem ?? .capture)
            }
        }
    }

    func stop(_ problem: FollowProblem? = nil) {
        timer?.cancel()
        timer = nil
        started = nil
        job?.cancel()
        job = nil
        active = false
        status = problem?.message ?? ""
        count = 0
        let ended = onEnd
        onEnd = nil
        ended?()
    }
}
