import Foundation

enum SpeechEngine: String, CaseIterable, Codable {
    case apple = "Apple Speech"
    case kokoro = "Kokoro v1.0"
}

// These are the English speaker IDs in the pinned 54-speaker table.
// The remaining English slot, 27, is reserved for the working blend.
enum Speaker: Int32, CaseIterable, Codable, Identifiable {
    case alloy, aoede, bella, heart, jessica, kore, nicole, nova, river, sarah, sky
    case adam, echo, eric, fenrir, liam, michael, onyx, puck, santa
    case alice, emma, isabella, lily, daniel, fable, george
    var id: Int32 { rawValue }
    var name: String { String(describing: self).capitalized }
    var region: String { rawValue < 20 ? "US" : "UK" }
    var label: String { "\(name) · \(region)" }
}

struct VoiceBlend: Codable, Hashable {
    var first: Speaker = .fable
    var second: Speaker = .george
    var percent = 50
    var valid: Bool { first != second && (0...100).contains(percent) }
    var title: String { "\(first.name) + \(second.name) \(percent)/\(100 - percent)" }
}

enum KokoroVoice: Codable, Hashable {
    case solo(Speaker)
    case mix(VoiceBlend)

    static let heart = KokoroVoice.solo(.heart)
    static let michael = KokoroVoice.solo(.michael)
    static let fableGeorge = KokoroVoice.mix(VoiceBlend())
    var blend: VoiceBlend? { if case .mix(let weights) = self { return weights }; return nil }
    var speakerID: Int32 {
        switch self {
        case .solo(let speaker): speaker.rawValue
        case .mix: Int32(VoiceTable.mix)
        }
    }
    var name: String {
        switch self {
        case .solo(let speaker): speaker.name
        case .mix(let blend): blend.title
        }
    }
}

struct BlendPreset: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var blend: VoiceBlend

    static func clean(_ name: String) -> String {
        String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(36))
    }
}

// Explicit allowlist. No editor, OCR, model paths, capture or playback state.
struct VoiceSettings: Codable, Equatable {
    var engine: SpeechEngine = .apple
    var appleID = ""
    var voice: KokoroVoice = .heart
    var rate: Float = 1
    var firstScan = true
    var prewarm = true
    var kokoroEnabled = true
    var presets: [BlendPreset] = []
    var lastMix = VoiceBlend()

    mutating func normalize() {
        if !rate.isFinite || !(0.7...1.4).contains(rate) { rate = 1 }
        if !appleID.hasPrefix("com.apple.") { appleID = "" }
        if let blend = voice.blend, !blend.valid { voice = .fableGeorge }
        if !lastMix.valid { lastMix = VoiceBlend() }
        if !kokoroEnabled { engine = .apple }
        var names = Set<String>(), ids = Set<UUID>()
        presets = presets.compactMap { item in
            let name = BlendPreset.clean(item.name)
            guard !name.isEmpty, item.blend.valid, ids.insert(item.id).inserted,
                  names.insert(name.lowercased()).inserted else { return nil }
            return BlendPreset(id:item.id, name:name, blend:item.blend)
        }
    }

    static let key = "voiceSettings.v1"

    static func load(from defaults: UserDefaults?) -> VoiceSettings {
        guard let data = defaults?.data(forKey:key),
              var result = try? JSONDecoder().decode(Self.self, from:data) else { return Self() }
        result.normalize()
        return result
    }

    func save(to defaults: UserDefaults?) {
        guard let defaults, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey:Self.key)
    }
}
