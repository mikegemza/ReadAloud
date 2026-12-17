import AppKit
import AVFoundation

/// Explicit, opt-in integration check. Run only with benign test notes visible.
/// The fixture comparison is AFTER the production detector and watch. Never
/// log live text or pass an unexpected phrase to speech.
@main @MainActor
enum LiveFollow {
    static let first = "testingaskydivereply"
    static let second = "theriverisblue"
    static func key(_ text: String) -> String { text.lowercased().filter(\.isLetter) }

    static func log(_ message: String) {
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }

    @MainActor private final class Run {
        var start: CGRect?
        var card: CGRect?
        var moved = 0
        var changed = 0
        var observed = 0
        var submissions = 0
        var failed = false
        var calls = 0
        func record(_ sample: FollowSample) {
            calls += 1
            guard case .reply(let text, let box, let platter) = sample.result else { return }
            if key(text) == LiveFollow.first && !platter {
                if start == nil {
                    start = box
                    LiveFollow.log("Matched initial backgroundless fixture")
                }
                if let start, hypot(start.midX-box.midX, start.midY-box.midY) > 120 {
                    moved += 1
                    if moved == 3 { LiveFollow.log("Matched backgroundless fixture at a different position three times") }
                } else { observed += 1 }
            } else if key(text) == LiveFollow.second && platter {
                card = box
                changed += 1
                if changed == 3 { LiveFollow.log("Matched changed platter fixture three times") }
            }
        }
    }

    static func main() {
        let app = NSApplication.shared
        guard CGPreflightScreenCaptureAccess() else { log("No existing screen access"); exit(1) }
        app.setActivationPolicy(.accessory)
        Task { await runCheck() }
        app.run()
    }

    static func runCheck() async {
        let panel = NSPanel(contentRect: CGRect(x: 60, y: 60, width: 330, height: 60),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let label = NSTextField(labelWithString: "An unrelated window is visible.")
        label.font = .systemFont(ofSize: 19)
        label.textColor = .white
        label.frame = CGRect(x: 14, y: 14, width: 310, height: 30)
        panel.backgroundColor = .darkGray
        panel.contentView?.addSubview(label)
        panel.level = .floating
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        let run = Run()
        let synth = AVSpeechSynthesizer()
        let watch = FollowWatch()
        let reverse = CommandLine.arguments.contains("--platter-first")
        let voices = Speech.voices()
        guard let voice = voices.first else { log("No voice"); exit(1) }
        let input = FollowWatch.Input(allowed: { CGPreflightScreenCaptureAccess() }, prepare: {
            try await FollowPreparation.shared.prepare()
        }, read: { pinned, progress in
            let sample = try await FollowCapture.read(pinned: pinned, progress: progress)
            await run.record(sample)
            return sample
        })
        watch.start(input: input, speak: { phrase in
            let expected = (run.submissions == 0) != reverse ? first : second
            guard run.submissions < 2, key(phrase) == expected else {
                log("FAIL unexpected or duplicate submission")
                run.failed = true
                return
            }
            run.submissions += 1
            let utterance = Speech.utterance(phrase, voice: voice, rate: 1)
            utterance.volume = 0
            synth.speak(utterance)
            log("Fixture sent to muted Apple speech, count \(run.submissions)")
        }, ended: { synth.stopSpeaking(at: .immediate) })
        let one = CommandLine.arguments.contains("--single-note")
        let end = ContinuousClock.now + .seconds(one ? 30 : 180)
        var visible = false
        while watch.active && !run.failed && ContinuousClock.now < end {
            try? await Task.sleep(for: .milliseconds(250))
            visible = visible || (panel.isVisible && panel.occlusionState.contains(.visible))
            if run.changed >= 3 && run.observed >= 3 && run.submissions == 2 &&
                (reverse ? run.observed : run.changed) >= 5 { break }
            if one && (reverse ? run.changed : run.observed) >= 8 { break }
        }
        let completed = watch.active && !run.failed && visible &&
            (one ? (run.submissions == 1 && (reverse ? run.changed : run.observed) >= 8) :
                (run.observed >= 3 && run.changed >= 3 && run.submissions == 2))
        watch.stop()
        let before = run.submissions
        try? await Task.sleep(for: .seconds(2))
        let stopped = !watch.active && watch.count == 0 && !synth.isSpeaking && run.submissions == before
        log("Samples \(run.calls), initial \(run.observed), moved \(run.moved), changed \(run.changed), submissions \(run.submissions), decoy visible \(visible), stopped \(stopped)")
        if !completed || !stopped { log("INCOMPLETE"); exit(1) }
        log("PASS duplicate suppression, unrelated panel and Stop")
        if !one { log("PASS changed note across both styles") }
        if let a = run.start, let b = run.card, hypot(a.midX-b.midX, a.midY-b.midY) > 120 {
            log("PASS different live positions across the two styles")
        }
        if run.moved >= 3 { log("PASS live movement of same backgroundless note") }
        NSApp.stop(nil)
        NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                        timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
    }
}
