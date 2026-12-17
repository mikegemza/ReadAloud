import AppKit

/// Visible smoke test of the packaged app. All events go to this NSApplication's
/// queue only. No global events, window snapshots or permission APIs are used.
@MainActor
enum PickerCheck {
    static let enabled = CommandLine.arguments.contains("--check-picker")

    static func log(_ message: String) {
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }

    static func run(window: NSWindow, reader: Reader) async {
        func require(_ pass: Bool, _ message: String) {
            if !pass {
                log("FAIL  " + message)
                reader.cancelPicking()
                exit(1)
            }
            log("PASS  " + message)
        }

        func mouse(_ type: NSEvent.EventType, at location: CGPoint, in target: NSWindow) {
            let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
            NSApp.postEvent(event, atStart: false)
        }

        func clickSelect() async -> NSWindow {
            require(window.isVisible && window.isKeyWindow && NSApp.isActive, "Main window is active")
            // Select area / Change are in the same row of the fixed-size UI.
            let button = CGPoint(x: 340, y: window.contentView!.bounds.height - 156)
            mouse(.leftMouseDown, at: button, in: window)
            mouse(.leftMouseUp, at: button, in: window)
            try? await Task.sleep(for: .milliseconds(850))
            let overlays = NSApp.windows.filter { $0.isVisible && $0.contentView is SelectionView }
            require(!window.isVisible && !overlays.isEmpty && overlays.count == NSScreen.screens.count,
                    "Button opened one overlay per display and hid the reader")
            guard let panel = overlays.first(where: { $0.isKeyWindow }),
                  let view = panel.contentView as? SelectionView else {
                log("FAIL  No active selection panel")
                exit(1)
            }
            require(NSApp.isActive && panel.isOnActiveSpace && panel.occlusionState.contains(.visible)
                    && panel.alphaValue > 0 && !panel.ignoresMouseEvents && panel.firstResponder === view
                    && panel.frame == view.display?.frame && view.drawnSelection == .zero,
                    "Full-display overlay is onscreen, drawn, key and accepts input")
            return panel
        }

        try? await Task.sleep(for: .milliseconds(650))
        let panel = await clickSelect()
        let origin = CGPoint(x: 100, y: 120)
        let end = CGPoint(x: 420, y: 240)
        let expected = CGRect(origin: origin, size: CGSize(width: 320, height: 120))
        mouse(.leftMouseDown, at: origin, in: panel)
        mouse(.leftMouseDragged, at: end, in: panel)
        try? await Task.sleep(for: .milliseconds(500))
        require((panel.contentView as? SelectionView)?.drawnSelection == expected && panel.isVisible,
                "The live panel drew a 320 × 120 point selection during drag")
        mouse(.leftMouseUp, at: end, in: panel)
        try? await Task.sleep(for: .milliseconds(400))
        require(!panel.isVisible && reader.region?.selection == expected && window.isKeyWindow && !reader.running,
                "Mouse-up restored the reader with the correct region, idle")
        let second = await clickSelect()
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: second.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53)!
        NSApp.postEvent(escape, atStart: false)
        try? await Task.sleep(for: .milliseconds(400))
        require(!second.isVisible && window.isKeyWindow && reader.region?.selection == expected && !reader.running,
                "Esc restored the reader and retained the previous selection")
        log("PASS  Picker check complete. Closing the main window.")
        window.performClose(nil)
        try? await Task.sleep(for: .seconds(1))
        require(false, "The app should quit on explicit main window close")
    }
}
