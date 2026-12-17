import Foundation

/// The UI owns one monitor. All decisions to start, speak, or stop are
/// serialized on the main actor. The screenshot and Vision work run off it.
@MainActor
final class Monitor {
    enum Issue: Equatable {
        case permission, display, overlap, capture, voice
    }

    struct Input {
        var allowed: () -> Bool
        var valid: (Region) -> Issue?
        var read: @Sendable (Region) async throws -> String
    }

    private var job: Task<Void, Never>?
    private let input: Input
    private let interval: Duration
    private let silence: () -> Void

    init(input: Input, interval: Duration = .milliseconds(850), silence: @escaping () -> Void) {
        self.input = input
        self.interval = interval
        self.silence = silence
    }

    func start(_ region: Region, speak: @escaping (String) -> Void,
               failed: @escaping (Issue) -> Void) {
        stop()
        if let issue = problem(region) { failed(issue); return }
        job = Task { [weak self] in
            guard let self else { return }
            var filter = ReplyFilter()
            while !Task.isCancelled {
                if let issue = problem(region) { stop(); failed(issue); return }
                do {
                    let result = try await input.read(region)
                    // A previous screenshot may complete after Stop or even a restart.
                    guard !Task.isCancelled else { return }
                    if let issue = problem(region) { stop(); failed(issue); return }
                    if let phrase = filter.observe(result) { speak(phrase) }
                    try await Task.sleep(for: interval)
                } catch {
                    guard !Task.isCancelled else { return }
                    let issue = problem(region) ?? .capture
                    stop()
                    failed(issue)
                    return
                }
            }
        }
    }

    private func problem(_ region: Region) -> Issue? {
        if let issue = input.valid(region) { return issue }
        return input.allowed() ? nil : .permission
    }

    func stop() {
        job?.cancel()
        job = nil
        silence()
    }
}
