import AppKit
import AVFoundation

/// Packaged UI regression. No global keyboard events, clipboard or screen APIs.
@MainActor
enum DirectCheck {
    static let enabled = CommandLine.arguments.contains("--check-direct")
    private static var messages: [(String, String?, Float)] = []

    private actor Fixture {
        private var text = "Read 746253 ready End 746253"
        func set(_ value: String) { text = value }
        func read() -> [MarkedFrame] {
            let owner = ReplySource(app: "Skydive", bundle: "test.fixture", process: 3, window: 9)
            return [MarkedFrame(source: owner, lines: [.init(text)])]
        }
    }
    private static let fixture = Fixture()
    static let fixtureInput = MarkedWatch.Input(allowed: { true }, read: { _ in await fixture.read() })

    static func inspectAndMute(_ utterance: AVSpeechUtterance) {
        messages.append((utterance.speechString, utterance.voice?.identifier, utterance.rate))
        utterance.volume = 0 // Only this test utterance. The Mac's volume is untouched.
    }

    static func run(window: NSWindow, reader: Reader) async {
        func check(_ condition: Bool, _ message: String) {
            PickerCheck.log((condition ? "PASS  " : "FAIL  ") + message)
            if !condition { exit(1) }
        }
        func pause(_ ms: Int = 300) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func click(_ x: CGFloat, _ y: CGFloat) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                    clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
                NSApp.postEvent(event, atStart: false)
            }
        }
        func shortcut() {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
            NSApp.postEvent(event, atStart: false)
        }
        await pause(650)
        check(window.isKeyWindow && reader.mode == .direct && !reader.running, "Direct text opens idle")
        check(!reader.canSpeak && reader.reply.isEmpty, "Blank replies are disabled")
        let compact = window.frame.size
        func size() -> String { "\(Int(window.frame.width)) × \(Int(window.frame.height)) pt" }
        func fromTop(_ x: CGFloat, _ y: CGFloat) {
            click(x, window.contentView!.bounds.height - y)
        }
        check(compact.width == 300 && compact.height <= 180, "Compact outer window including title bar: " + size())
        let initial = window.frame.origin
        window.setFrameOrigin(CGPoint(x: initial.x + 8, y: initial.y - 8))
        check(window.isMovable && window.isMovableByWindowBackground && window.frame.origin != initial,
              "Movable window with title bar")
        fromTop(150, 66)
        await pause()
        guard let editor = window.firstResponder as? NSTextView else {
            check(false, "Editable reply field takes focus")
            return
        }
        let first = "First line of the example.\nHere is a second sentence to read aloud."
        editor.insertText(first, replacementRange: NSRange(location: 0, length: 0))
        await pause()
        check(reader.canSpeak && reader.reply == first && messages.isEmpty, "Editing alone does not speak")
        fromTop(253, 16)
        await pause()
        check(window.frame.width == 300 && window.frame.height > compact.height + 48,
              "Voice panel expanded: " + size())
        click(115, 19)
        await pause()
        let speed = reader.rate
        check(speed != 1, "Expanded speed slider changes rate")
        if let alternate = reader.voices.first(where: { $0.identifier != reader.selectedID && $0.name == "Daniel" }) {
            reader.selectedID = alternate.identifier
        }
        await pause()
        click(248, 52)
        await pause()
        check(reader.previewing && reader.speechEngineActive, "Expanded Test button previews the voice")
        click(248, 52)
        await pause()
        check(!reader.previewing, "Preview can be stopped")
        messages.removeAll()
        fromTop(253, 16)
        await pause()
        check(window.frame.size == compact && reader.reply == first && reader.rate == speed,
              "Collapse restores compact frame, reply and speed " + size() + " voice=\(reader.showVoice) text=\(reader.reply == first) speed=\(reader.rate == speed)")
        click(216, 23)
        await pause(450)
        check(messages.count == 1 && messages[0].0 == first, "Speak submitted the exact multiline reply")
        check(messages[0].1 == reader.selectedID && messages[0].2 == speed * AVSpeechUtteranceDefaultSpeechRate,
              "Selected system voice and rate reached the utterance")
        check(reader.speaking && reader.speechEngineActive, "Local speech engine is playing the muted test utterance")
        window.miniaturize(nil)
        await pause(480)
        check(window.isMiniaturized && reader.speechEngineActive, "Speech continues while minimized")
        window.deminiaturize(nil)
        await pause(480)
        click(90, 23)
        await pause()
        check(!reader.speaking && !reader.speechEngineActive, "Stop ended playback")
        let second = "Next reply. This is a second local voice check."
        editor.insertText(second, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        await pause()
        shortcut()
        await pause(400)
        check(messages.count == 2 && messages.last?.0 == second && reader.speechEngineActive,
              "Command-Return spoke the replacement reply")
        fromTop(105, 16)
        await pause()
        check(reader.mode == .ocr && !reader.speaking && !reader.running && window.frame.width == 428,
              "OCR restores its full window and stays idle: " + size())
        click(68, window.contentView!.bounds.height - 94)
        await pause()
        check(reader.mode == .direct && reader.reply == second && window.frame.size == compact,
              "Direct tab restores compact window and current reply")
        click(34, 23)
        await pause()
        check(reader.reply.isEmpty && !reader.canSpeak, "Clear empties the field")
        guard let settings = NSApp.mainMenu?.items.compactMap({ $0.submenu }).first(where: { $0.title == "Settings" }) else {
            check(false, "Settings menu is present")
            return
        }
        settings.update()
        check(settings.items[0].state == .on && reader.engine == .apple, "Apple speech is selected by default")
        settings.performActionForItem(at:settings.items.count-1)
        await pause()
        guard let panel = NSApp.keyWindow, panel !== window, panel.title == "Voice & Models" else {
            check(false, "Settings opens its own Voice & Models window")
            return
        }
        check(panel.contentView?.bounds.width == 544 && !reader.monitoring, "Settings opens idle at its intended width")
        let corner = CGRect(x:panel.frame.minX+18, y:panel.frame.minY+18, width:12, height:12)
        check(reader.obscures(corner), "Settings overlapping manual OCR blocks a reading")
        panel.performClose(nil)
        await pause()
        check(window.isVisible && !panel.isVisible && reader.obscures(corner) == window.frame.intersects(corner),
              "Closing Settings keeps the reader open and releases the reading area")
        messages.removeAll()
        settings.performActionForItem(at: 4)
        await pause()
        check(reader.showMarked && !reader.marked.active, "Marked replies opens idle")
        click(236, 21)
        await pause()
        check(reader.marked.phase == .confirm && messages.isEmpty, "Start check waits for user confirmation without speaking")
        click(222, 21)
        await pause()
        check(reader.marked.phase == .watching && reader.monitoring, "Confirmation starts visible marked watch")
        await fixture.set("Unrelated notification")
        await pause(200)
        check(messages.isEmpty, "Unmarked text is silent")
        await fixture.set("Read 746253 Test reply End 746253")
        await pause()
        check(messages.map { $0.0 } == ["Test reply"], "Synthetic marked line reached speech without its markers")
        reader.reply = "TEST REPLY."
        shortcut()
        await pause(150)
        check(reader.marked.spokenCount == 1, "Direct shortcut did not repeat the marked reply")
        reader.reply = "Next message"
        shortcut()
        await pause(150)
        await fixture.set("Read 746253 Next message End 746253")
        for _ in 0..<80 {
            if messages.count >= 2 { break }
            await pause(80)
        }
        await pause(150)
        check(reader.marked.spokenCount == 2 && messages.map { $0.0 } == ["Test reply", "Next message"],
              "Distinct direct entry is spoken once even when it also appears onscreen")
        fromTop(90, 120)
        await pause()
        check(!reader.marked.active && !reader.speaking && !reader.speechEngineActive,
              "Stop cancels hybrid monitoring and playback")
        click(40, 21)
        await pause()
        check(!reader.showMarked && window.frame.size == compact, "Dismissal returns to the compact editor")
        messages.removeAll()
        fromTop(170, 16)
        await pause()
        check(reader.mode == .follow && !reader.monitoring && window.frame.width == 428,
              "Follow opens idle without a selected area")
        let automatic = FollowWatch.Input(allowed: { true }, prepare: {
            try await FollowPreparation.shared.prepare()
        }, read: { _, _ in
            FollowSample(process: 3, result: .reply("A clear ordinary reply.", .zero, platter: false))
        })
        let started = ContinuousClock.now
        reader.startFollowing(input: automatic, interval: .milliseconds(35))
        for _ in 0..<620 {
            await pause(100)
            if !reader.follow.active || reader.follow.count > 0 { break }
        }
        PickerCheck.log("Packaged synthetic OCR preparation and three injected samples: \(started.duration(to: .now))")
        check(reader.follow.active && reader.follow.count == 1 && messages.map { $0.0 } == ["A clear ordinary reply."],
              "Ordinary unmarked fixture goes to speech once")
        click(206, 72)
        await pause()
        check(!reader.monitoring && !reader.speaking && !reader.speechEngineActive,
              "Follow Stop cancels monitoring and playback")
        reader.mode = .direct
        await pause()
        if CommandLine.arguments.contains("--check-kokoro") {
            check(reader.kokoroAvailable && settings.items[1].isEnabled, "Kokoro assets verified and menu enabled")
            settings.performActionForItem(at: 1)
            settings.update()
            check(reader.engine == .kokoro && settings.items[1].state == .on, "Settings selected Kokoro")
            settings.performActionForItem(at: 3)
            await pause()
            check(window.frame.height > compact.height + 48 && reader.showVoice, "Settings opens voice controls")
            reader.kokoroVoice = .fableGeorge
            await pause()
            check(reader.hasVoice && window.frame.width == compact.width, "Blend fits expanded controls")
            click(260, 52)
            for _ in 0..<200 {
                await pause(75)
                if reader.kokoroPlaying || reader.engine == .apple { break }
            }
            check(reader.previewing && reader.kokoroPlaying && reader.renderedDuration > 0.3,
                  "Test plays the selected blended tensor through the verified native engine")
            click(260, 52)
            await pause()
            check(!reader.previewing && !reader.kokoroPlaying, "Blend preview stopped")
            fromTop(253, 16)
            await pause()
            check(window.frame.size == compact, "Kokoro preserves compact layout")
            reader.reply = "This is a local test of the selected voice."
            for voice in [KokoroVoice.heart, .michael, .mix(VoiceBlend(first: .emma, second: .heart, percent: 35)), .fableGeorge] {
                reader.kokoroVoice = voice
                await pause(120)
                click(216, 23)
                for _ in 0..<200 {
                    await pause(75)
                    if reader.kokoroPlaying || reader.engine == .apple { break }
                }
                check(reader.engine == .kokoro && reader.kokoroPlaying && reader.renderedDuration > 0.3,
                      "Kokoro " + voice.name + " generated playable audio, muted for test")
                click(90, 23)
                await pause(200)
                check(!reader.kokoroPlaying && !reader.speaking, "Kokoro Stop interrupted playback")
            }
            reader.speak()
            await pause(10)
            reader.stopPlayback()
            await pause(400)
            check(!reader.speaking && !reader.kokoroPlaying && !reader.generating, "Cancelled generation stays stopped")
            await fixture.set("Read 746253 ready End 746253")
            reader.startMarked(fixtureInput, code: "746253", interval: .milliseconds(40))
            await pause(160)
            reader.marked.confirm()
            await fixture.set("Read 746253 A new marked message End 746253")
            for _ in 0..<160 {
                await pause(75)
                if reader.kokoroPlaying || reader.engine == .apple { break }
            }
            check(reader.kokoroPlaying && reader.kokoroVoice == .fableGeorge && reader.engine == .kokoro,
                  "Synthetic marked reply used the Fable + George blend")
            reader.reply = "A new marked message."
            reader.speak()
            check(reader.marked.spokenCount == 1, "Duplicate direct text suppressed during Kokoro playback")
            reader.stop()
            await pause()
            check(!reader.marked.active && !reader.kokoroPlaying, "Stop clears both Kokoro and the watcher")
            reader.mode = .follow
            check(reader.speakOnFirstScan, "First scan enabled in the experimental app")
            reader.startFollowing(input: automatic, interval: .milliseconds(35), firstRead: reader.speakOnFirstScan)
            for _ in 0..<160 {
                await pause(75)
                if reader.kokoroPlaying || reader.engine == .apple { break }
            }
            check(reader.kokoroPlaying && reader.follow.count == 1 && reader.kokoroVoice == .fableGeorge,
                  "Ordinary reply uses Fable + George 50/50")
            reader.mode = .direct
            await pause()
            check(!reader.monitoring && !reader.kokoroPlaying, "Mode switch stops Follow and its blend")
            settings.performActionForItem(at: 0)
            check(reader.engine == .apple && reader.canSpeak, "Apple fallback remains available")
        } else if !reader.kokoroAvailable {
            check(!settings.items[1].isEnabled, "Unavailable engine cannot be selected")
        }
        await fixture.set("Read 746253 ready End 746253")
        reader.startMarked(fixtureInput, code: "746253", interval: .milliseconds(40))
        await pause(120)
        reader.marked.confirm()
        check(reader.marked.phase == .watching, "Synthetic session active before quit")
        window.performClose(nil)
    }
}
