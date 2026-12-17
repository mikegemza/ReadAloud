import AppKit
import SwiftUI

@main @MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let reader = Reader(defaults: DirectCheck.enabled || PickerCheck.enabled ? nil : .standard)
    private var window: NSWindow!
    private var settingsWindow: NSWindow?
    private var indicator: NSStatusItem?
    private var mainWindowClosed = false

    static func main() {
        if CommandLine.arguments.contains("--check-access") {
            PickerCheck.log(CGPreflightScreenCaptureAccess() ? "Screen access available" : "Screen access missing")
            return
        }
        let app = NSApplication.shared
        let delegate = App()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        installMenu()
        let view = NSHostingView(rootView: ReaderView(reader: reader))
        window = NSWindow(contentRect: CGRect(origin: .zero, size: view.fittingSize),
                          styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "Read Aloud"
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.contentView = view
        reader.window = window
        reader.openSettings = { [weak self] in self?.showSettings() }
        reader.didChangeRunning = { [weak self] active in self?.showIndicator(active) }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if DirectCheck.enabled {
            Task { await DirectCheck.run(window: window, reader: reader) }
        } else if PickerCheck.enabled {
            reader.mode = .ocr
            Task { await PickerCheck.run(window: window, reader: reader) }
        }

        let events = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            events.addObserver(self, selector: #selector(interrupt), name: name, object: nil)
        }
        events.addObserver(self, selector: #selector(background),
                           name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    private func installMenu() {
        let bar = NSMenu()
        let main = NSMenu(title: "Read Aloud")
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = main
        main.addItem(withTitle: "About Read Aloud", action: #selector(showAbout), keyEquivalent: "").target = self
        main.addItem(withTitle: "Voice & Models…", action: #selector(showSettings), keyEquivalent: ",").target = self
        main.addItem(.separator())
        main.addItem(withTitle: "Hide Read Aloud", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        main.addItem(.separator())
        main.addItem(withTitle: "Quit Read Aloud", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Speak Reply", action: #selector(speakReply), keyEquivalent: "\r").target = self
        let settings = NSMenu(title: "Settings")
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = settings
        for engine in SpeechEngine.allCases {
            let item = settings.addItem(withTitle: engine.rawValue, action: #selector(setEngine(_:)), keyEquivalent: "")
            item.representedObject = engine.rawValue
            item.target = self
        }
        settings.addItem(.separator())
        settings.addItem(withTitle: "Voice and Speed…", action: #selector(showVoice), keyEquivalent: "").target = self
        settings.addItem(withTitle: "Marked Replies…", action: #selector(showMarked), keyEquivalent: "").target = self
        settings.addItem(.separator())
        settings.addItem(withTitle: "Voice & Models…", action: #selector(showSettings), keyEquivalent: "").target = self
        let actions = NSMenu(title: "Window")
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = actions
        actions.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        actions.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = bar
    }

    @objc private func showAbout() {
        let credit = NSMutableAttributedString(string: "Created by Mike Gemza\n")
        credit.append(NSAttributedString(string: "@mikegemza", attributes: [
            .link: "https://github.com/mikegemza"
        ]))
        if let license = Bundle.main.url(forResource: "LICENSE", withExtension: nil) {
            credit.append(NSAttributedString(string: "   ·   "))
            credit.append(NSAttributedString(string: "MIT License", attributes: [.link: license]))
        }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        credit.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: credit.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credit])
    }

    private func showIndicator(_ active: Bool) {
        if let indicator {
            NSStatusBar.system.removeStatusItem(indicator)
            self.indicator = nil
        }
        guard active else { return }
        let watch = reader.marked.active || reader.follow.active
        let item = NSStatusBar.system.statusItem(withLength: watch ? NSStatusItem.variableLength : NSStatusItem.squareLength)
        if watch {
            item.button?.imagePosition = .imageLeading
            item.button?.title = " Stop watch"
        }
        item.button?.image = NSImage(systemSymbolName: "stop.circle.fill",
                                    accessibilityDescription: "Stop Read Aloud")
        item.button?.toolTip = "Stop Read Aloud"
        item.button?.target = self
        item.button?.action = #selector(stop)
        indicator = item
    }

    @objc private func setEngine(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let engine = SpeechEngine(rawValue: raw) else { return }
        reader.chooseEngine(engine)
    }

    @objc private func showMarked() { reader.openMarked() }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let view = NSHostingView(rootView: VoiceSettingsView(reader: reader) { [weak self] in
                self?.settingsWindow?.performClose(nil)
            })
            let panel = NSWindow(contentRect: CGRect(origin:.zero, size:view.fittingSize),
                                 styleMask:[.titled, .closable], backing:.buffered, defer:false)
            panel.title = "Voice & Models"
            panel.isReleasedWhenClosed = false
            panel.isRestorable = false
            panel.delegate = self
            panel.contentView = view
            panel.center()
            settingsWindow = panel
            reader.settingsWindow = panel
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func showVoice() {
        reader.showVoice = true
        window.makeKeyAndOrderFront(nil)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(showMarked) { return reader.mode == .direct }
        if item.action == #selector(speakReply) { return window.isKeyWindow && reader.canSpeak }
        if let raw = item.representedObject as? String, let engine = SpeechEngine(rawValue: raw) {
            item.state = reader.engine == engine ? .on : .off
            let available = engine == .apple ? reader.voice != nil : reader.kokoroAvailable
            let status = reader.checkingEngines && engine == .kokoro ? "Checking…" : "Unavailable"
            item.title = available ? raw : raw + " (" + status + ")"
            return !reader.settingsLocked && available
        }
        return true
    }

    @objc private func speakReply() { reader.speak() }
    @objc private func stop() { reader.stop() }

    @objc private func interrupt() {
        reader.cancelPicking()
        if reader.monitoring || reader.previewing || reader.speaking { stop() }
    }

    func applicationDidResignActive(_ notification: Notification) { reader.cancelPicking() }
    @objc private func background() {
        // Direct speech can continue in the background. OCR still stops on hide
        // or a Space change, so it cannot read text from a different desktop.
        if reader.mode != .direct || reader.marked.active || reader.previewing { interrupt() }
    }
    func applicationWillHide(_ notification: Notification) { background() }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        stop()
        Task {
            await Kokoro.shared.shutdown()
            if DirectCheck.enabled { PickerCheck.log("PASS  Speech runtime shut down before application exit") }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) { reader.displayChanged() }

    func windowWillClose(_ notification: Notification) {
        if let panel = settingsWindow, (notification.object as? NSWindow) === panel {
            if reader.previewing { reader.stopPlayback() }
            return
        }
        guard (notification.object as? NSWindow) === window else { return }
        mainWindowClosed = true
        settingsWindow?.close()
        stop()
    }

    // AppKit asks this even when orderOut temporarily hides the only regular
    // window. The selection panels do not count as regular application windows.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        if PickerCheck.enabled { PickerCheck.log("Last-window quit allowed: \(mainWindowClosed)") }
        return mainWindowClosed
    }
}
