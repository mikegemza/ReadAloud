import AVFoundation

enum Speech {
    // Only offer installed Apple English voices. Never request Personal Voice
    // access or hand recognized text to a third-party speech provider.
    static func voices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter {
            $0.identifier.hasPrefix("com.apple.") &&
            $0.language.hasPrefix("en-") &&
            !$0.voiceTraits.contains(.isPersonalVoice)
        }.sorted {
            ($0.language != "en-US" ? 1 : 0, $0.name, $0.identifier) <
            ($1.language != "en-US" ? 1 : 0, $1.name, $1.identifier)
        }
    }

    static func preferredID(in voices: [AVSpeechSynthesisVoice]) -> String {
        let preferred = AVSpeechSynthesisVoice(language: "en-US")?.identifier
        let match = voices.first { $0.identifier == preferred } ??
            voices.first { $0.name == "Samantha" } ?? voices.first
        return match?.identifier ?? ""
    }

    static func utterance(_ text: String, voice: AVSpeechSynthesisVoice, rate: Float) -> AVSpeechUtterance {
        let message = AVSpeechUtterance(string: text)
        message.voice = voice
        message.rate = AVSpeechUtteranceDefaultSpeechRate * rate
        return message
    }
}
