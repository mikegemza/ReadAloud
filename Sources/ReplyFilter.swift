import Foundation

/// A session only lives between Start and Stop. Keep recent fingerprints in
/// memory so a blink, a resize, or a momentary blank does not replay a reply.
struct ReplyFilter {
    private var pending: [String] = []
    private var recent: [[String]] = []
    private var last: [String] = []

    /// Returns the words to speak after two matching observations.
    mutating func observe(_ text: String) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace)
        var tokens = [String]()
        var positions = [Int]()
        for (index, word) in words.enumerated() {
            let token = word.lowercased().trimmingCharacters(in: .punctuationCharacters)
            guard token.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) else { continue }
            positions.append(index)
            tokens.append(token)
        }
        guard !tokens.isEmpty, tokens == pending else {
            pending = tokens
            return nil
        }
        guard tokens != last else { return nil }

        // A shrinking prefix, or the bottom of a scrolling reply, adds nothing.
        if last.starts(with: tokens) || last.suffix(tokens.count).elementsEqual(tokens) {
            return nil
        }
        if recent.contains(tokens) {
            last = tokens
            return nil
        }
        var skip = 0
        if tokens.starts(with: last) {
            skip = last.count
        } else {
            // A single shared word is too ambiguous for a scrolling match.
            for length in stride(from: min(tokens.count, last.count), through: 3, by: -1) {
                if last.suffix(length).elementsEqual(tokens.prefix(length)) {
                    skip = length
                    break
                }
            }
        }
        last = tokens
        recent.append(tokens)
        if recent.count > 12 { recent.removeFirst() }
        let start = skip == 0 ? 0 : positions[skip]
        return words[start...].joined(separator: " ")
    }
}
