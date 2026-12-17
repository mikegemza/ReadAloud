import Foundation
import Observation

/// Public window metadata identifies an owner, never the semantic role of text.
/// Require a visible per-session marker, a confirmed window and two stable samples.
struct ReplySource: Hashable, Sendable {
    let app: String
    let bundle: String
    let process: Int32
    let window: UInt32

    var eligible: Bool {
        app == "Skydive" && !bundle.isEmpty && process > 0 && window != 0
    }
}

struct MarkedFrame: Sendable {
    struct Line: Sendable {
        let text: String
        let confidence: Float
        init(_ text: String, confidence: Float = 1) {
            self.text = text
            self.confidence = confidence
        }
    }
    let source: ReplySource
    let lines: [Line]
}

struct MarkerFilter {
    let code: String
    private var previous: Match?
    private var emitted: Match?
    struct Match: Equatable {
        let source: ReplySource
        let body: String
    }

    init(code: String) { self.code = code }

    /// Never join OCR observations. This avoids pulling unrelated lines between
    /// an opening tag and a closing tag. Wrapping therefore fails closed.
    fileprivate func extract(_ line: MarkedFrame.Line) -> String? {
        guard line.confidence >= 0.85, line.text.count <= 240,
              !line.text.contains(where: \.isNewline) else { return nil }
        let words = line.text.split(whereSeparator: \.isWhitespace)
        guard words.count >= 5, words[0].lowercased() == "read", words[1] == code,
              words[words.count - 2].lowercased() == "end", words[words.count - 1] == code else { return nil }
        let body = words.dropFirst(2).dropLast(2).joined(separator: " ")
        guard !body.contains(code), body.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        let payload = words.dropFirst(2).dropLast(2)
        for (word, next) in zip(payload, payload.dropFirst()) {
            if ["read", "end"].contains(word.lowercased()), next.count == 6, next.allSatisfy(\.isNumber) {
                return nil
            }
        }
        return body
    }

    mutating func observe(_ frames: [MarkedFrame], pinned: ReplySource?) -> Match? {
        let trusted = frames.filter { $0.source.eligible && (pinned == nil || $0.source == pinned) }
        let matches = trusted.flatMap { frame in
            frame.lines.compactMap { line in
                extract(line).map { Match(source: frame.source, body: $0) }
            }
        }
        guard matches.count == 1, let current = matches.first else {
            previous = nil
            emitted = nil
            return nil
        }
        defer { previous = current }
        guard previous == current, emitted != current else { return nil }
        emitted = current
        return current
    }
}

/// Shared only for an explicitly started session. Preserve intentional repeats
/// of direct speech outside it. Significant digits and internal punctuation stay.
struct PassageHistory {
    private var recent: [[String]] = []
    mutating func accept(_ text: String) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace)
        let tokens = words.map { $0.lowercased().trimmingCharacters(
            in: CharacterSet(charactersIn: ".,!?;:…“”\"")) }.filter { !$0.isEmpty }
        guard !tokens.isEmpty, !recent.contains(tokens) else { return nil }
        let old = recent.last ?? []
        guard !(old.count >= 3 && old.starts(with: tokens)) else { return nil }
        recent.append(tokens)
        if recent.count > 24 { recent.removeFirst() }
        if old.count >= 3 && tokens.starts(with: old) && words.count == tokens.count {
            return words.dropFirst(old.count).joined(separator: " ")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor @Observable
final class MarkedWatch {
    enum Phase: Equatable { case idle, checking, confirm, watching, failed(String) }
    enum Problem: Error {
        case noAccess, noSource, ambiguous, displayChanged, lost, timeOut, capture
        var message: String {
            switch self {
            case .noAccess: "No existing screen access. Direct text is still available."
            case .noSource: "No matching window shared under the name Skydive. Direct text is still available."
            case .ambiguous: "Multiple possible sources. Watching stopped."
            case .displayChanged: "Display changed. Start a new check."
            case .lost: "The confirmed window is gone. Start a new check."
            case .timeOut: "No confirmed test line. Skydive may be invisible to capture."
            case .capture: "Could not read the selected source. Watching stopped."
            }
        }
    }
    struct Input {
        let allowed: () -> Bool
        let read: @Sendable (ReplySource?) async throws -> [MarkedFrame]
    }

    private(set) var phase: Phase = .idle
    private(set) var code = ""
    private(set) var spokenCount = 0
    var active: Bool { phase == .checking || phase == .confirm || phase == .watching }
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var history = PassageHistory()
    @ObservationIgnored private var onSpeech: ((String) -> Void)?
    @ObservationIgnored private var onEnd: (() -> Void)?

    func start(input: Input, code: String = String(Int.random(in: 100000...999999)),
               interval: Duration = .milliseconds(850), timeout: Duration = .seconds(60),
               speak: @escaping (String) -> Void, ended: @escaping () -> Void) {
        guard !active else { return }
        onSpeech = speak
        onEnd = ended
        phase = .checking
        self.code = code
        guard input.allowed() else { stop(.noAccess); return }
        job = Task { [weak self] in
            guard let self else { return }
            var filter = MarkerFilter(code: code)
            var pinned: ReplySource?
            let deadline = ContinuousClock.now + timeout
            do {
                while !Task.isCancelled {
                    guard input.allowed() else { throw Problem.noAccess }
                    if phase != .watching && ContinuousClock.now >= deadline { throw Problem.timeOut }
                    // No more capture while waiting for explicit human confirmation.
                    if phase != .confirm {
                        let frames = try await input.read(pinned)
                        try Task.checkCancellation()
                        guard input.allowed() else { throw Problem.noAccess }
                        if phase == .checking && ContinuousClock.now >= deadline { throw Problem.timeOut }
                        if let match = filter.observe(frames, pinned: pinned) {
                            let ready = match.body.lowercased().trimmingCharacters(in: .punctuationCharacters) == "ready"
                            if phase == .checking && match.body.lowercased() == "ready" {
                                pinned = match.source
                                phase = .confirm
                                filter = MarkerFilter(code: code)
                            } else if phase == .watching && !ready {
                                submit(match.body)
                            }
                        }
                    }
                    try await Task.sleep(for: interval)
                }
            } catch {
                guard !Task.isCancelled else { return }
                stop(error as? Problem ?? .capture)
            }
        }
    }

    func confirm() {
        if phase == .confirm { phase = .watching }
    }

    func submit(_ text: String) {
        guard active else { return }
        // A direct submission can contain the same framing as the screen line.
        let framed = MarkerFilter(code: code).extract(.init(text))
        guard let fresh = history.accept(framed ?? text) else { return }
        spokenCount += 1
        onSpeech?(fresh)
    }

    func stop(_ problem: Problem? = nil) {
        job?.cancel()
        job = nil
        history = PassageHistory()
        phase = problem.map { .failed($0.message) } ?? .idle
        code = ""
        spokenCount = 0
        let ended = onEnd
        onSpeech = nil
        onEnd = nil
        ended?()
    }
}
