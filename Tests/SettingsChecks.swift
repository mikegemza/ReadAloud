import AppKit
import SwiftUI

/// Developer binary only. No real app defaults, screen capture or audible speech.
@MainActor
enum SettingsChecks {
    final class MemoryDefaults: UserDefaults {
        private var storage = [String:Data]()
        override func data(forKey key: String) -> Data? { storage[key] }
        override func set(_ value: Any?, forKey key: String) {
            precondition(key == VoiceSettings.key && value is Data)
            storage[key] = value as? Data
        }
    }

    static func run() async throws {
        let args = CommandLine.arguments
        if let key = args.firstIndex(of:"--test-domain"), key+1 < args.count,
           let token = UUID(uuidString:args[key+1]) {
            let domain = "io.github.mikegemza.readaloud.tests." + token.uuidString
            guard let suite = UserDefaults(suiteName:domain) else { throw Kokoro.Failure.unavailable }
            let reader = Reader(defaults:suite)
            try await LatencyCheck.wait { !reader.checkingEngines }
            let blend = VoiceBlend(first:.fable,second:.george,percent:67)
            if args.contains("--write") {
                reader.useBlend(blend)
                reader.rate = 1.25
                reader.speakOnFirstScan = false
                reader.prewarmEnabled = false
                reader.reply = "Private sample, excluded from preferences."
                precondition(reader.savePreset("Reading"))
                precondition(suite.synchronize())
                LatencyCheck.log("PASS saved to a disposable preferences domain")
            } else {
                defer { suite.removePersistentDomain(forName:domain) }
                precondition(reader.kokoroVoice == .mix(blend) && reader.currentPreset?.name == "Reading")
                precondition(reader.engine == .kokoro && reader.rate == 1.25 && !reader.speakOnFirstScan && !reader.prewarmEnabled)
                precondition(reader.reply.isEmpty && reader.region == nil && !reader.monitoring)
                LatencyCheck.log("PASS restored blend, rate, engine and Follow preferences in a fresh process")
            }
            return
        }
        let defaults = MemoryDefaults()
        let first = Reader(defaults:defaults)
        try await LatencyCheck.wait { !first.checkingEngines }
        precondition(first.kokoroAvailable && first.engine == .apple)
        let blend = VoiceBlend(first:.emma,second:.heart,percent:35)
        let controls = Bindable(first)
        controls.selectedEngine.wrappedValue = .kokoro
        precondition(first.engine == .kokoro)
        controls.mixerBlend.first.wrappedValue = .emma
        controls.mixerBlend.second.wrappedValue = .heart
        controls.mixerBalance.wrappedValue = 65
        precondition(first.kokoroVoice == .mix(blend) && first.mixerBalance == 65)
        LatencyCheck.log("PASS engine, speaker and balance bindings select the expected blend")
        first.rate = 1.25
        first.speakOnFirstScan = false
        first.prewarmEnabled = false
        first.reply = "Synthetic text must never appear in preferences."
        precondition(first.savePreset("  Studio  ") && !first.savePreset("studio") && !first.savePreset("  "))
        let id = first.preferences.presets[0].id
        first.useBlend(VoiceBlend())
        precondition(first.savePreset("Evening",replacing:id,renaming:true))
        precondition(first.preferences.presets[0].blend == blend)
        first.useBlend(blend)
        let data = defaults.data(forKey:VoiceSettings.key)!
        precondition(!String(decoding:data,as:UTF8.self).contains(first.reply))
        let next = Reader(defaults:defaults)
        try await LatencyCheck.wait { !next.checkingEngines }
        precondition(next.engine == .kokoro && next.currentPreset?.name == "Evening" &&
                     next.preferences == first.preferences && next.kokoroVoice == .mix(blend))
        precondition(next.reply.isEmpty && next.region == nil && !next.monitoring &&
                     !next.speakOnFirstScan && !next.prewarmEnabled && next.rate == 1.25)
        LatencyCheck.log("PASS preferences survive reader recreation, private content stays out")

        if args.contains("--render-settings") {
            for page in VoiceSettingsView.Tab.allCases {
                try render(VoiceSettingsView(reader:next,start:page,close:{}), name:page.rawValue)
            }
        }

        next.preview()
        try await LatencyCheck.wait { next.kokoroPlaying || next.engine != .kokoro }
        precondition(next.kokoroPlaying && next.renderedDuration > 0.3)
        next.mixerBalance = 50
        next.selectedEngine = .apple
        next.kokoroEnabled = false
        precondition(next.kokoroVoice == .mix(blend) && next.settingsLocked)
        precondition(next.engine == .kokoro && next.kokoroEnabled)
        next.stopPlayback()
        precondition(!next.previewing && !next.kokoroPlaying)
        let line = "A green balloon is rising."
        let custom = try await Kokoro.shared.render(line,voice:.mix(blend),rate:1.25)
        let classic = try await Kokoro.shared.render(line,voice:.fableGeorge,rate:1.25)
        let restored = try await Kokoro.shared.render(line,voice:.mix(blend),rate:1.25)
        precondition(custom.count > 44 && classic.count > 44 && restored.count > 44 &&
                     custom != classic && restored != classic)
        LatencyCheck.log("PASS real local preview, lock during playback, Stop and live blend switching")

        next.useBlend(VoiceBlend(first:.george,second:.michael,percent:70))
        precondition(next.savePreset("Evening",replacing:id))
        next.resetVoiceSettings()
        precondition(next.preferences.presets.count == 1 && next.rate == 1 && next.engine == .apple)
        next.deletePreset(id)
        next.chooseEngine(.kokoro)
        next.enableKokoro(false)
        precondition(!next.kokoroAvailable && next.engine == .apple)
        let disabled = Reader(defaults:defaults)
        try await LatencyCheck.wait { !disabled.checkingEngines }
        precondition(disabled.preferences.presets.isEmpty && !disabled.kokoroAvailable &&
                     disabled.model.ready && disabled.engine == .apple)
        disabled.enableKokoro(true)
        disabled.manageModel(.verify)
        try await LatencyCheck.wait { !disabled.checkingEngines }
        precondition(disabled.kokoroAvailable)
        LatencyCheck.log("PASS update and delete preset, reset, disable, Apple fallback, re-enable, verify")

        if let i = args.firstIndex(of:"--archive"), i+1 < args.count {
            try exerciseImport(URL(fileURLWithPath:args[i+1]))
        }
    }

    private static func exerciseImport(_ archive:URL) throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:base,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:base) }
        let files = VoiceModel(contents:VoiceModel.current.contents,managedRoot:base)
        let bad = base.appendingPathComponent("invalid.bz2")
        try Data([1,2,3]).write(to:bad)
        precondition((try? files.install(from:bad)) == nil && files.inspect() == .missing)
        try files.install(from:archive)
        precondition(files.inspect().ready && (try? files.install(from:archive)) == nil)
        try Data([0]).write(to:files.assets.appendingPathComponent("tokens.txt"))
        precondition(files.inspect() == .damaged)
        try files.remove { try fm.moveItem(at:$0,to:base.appendingPathComponent("test-trash")) }
        precondition(files.inspect() == .missing && fm.fileExists(atPath:archive.path))
        precondition((try? VoiceModel.current.remove { _ in preconditionFailure() }) == nil)
        LatencyCheck.log("PASS isolated model import, reject invalid and duplicate input, detect corruption, remove only the managed copy")
    }

    private static func render(_ page: some View, name:String) throws {
        // Render the view itself, never the desktop or a window capture.
        let view = NSHostingView(rootView:page.environment(\.colorScheme,.light).environment(\.appearsActive,true))
        let size = view.fittingSize
        let window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = view
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named:.aqua)
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw Kokoro.Failure.noAudio }
        view.cacheDisplay(in:view.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/\(name).png"))
    }
}
