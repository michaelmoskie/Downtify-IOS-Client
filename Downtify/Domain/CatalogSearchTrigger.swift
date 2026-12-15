import Foundation

/// When a typed query may start a server catalog search (#199). Local library filtering does not use this.
enum CatalogSearchTrigger {
    /// Typing starts a catalog search once the query has more than this many counted characters.
    static let automaticThreshold = 3

    /// Letters and digits in the trimmed query. Punctuation, symbols and whitespace do not count.
    static func countedCharacters(_ query: String) -> Int {
        query.trimmingCharacters(in: .whitespacesAndNewlines).reduce(0) { count, character in
            let counts = character.unicodeScalars.contains {
                CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0)
            }
            return counts ? count + 1 : count
        }
    }

    /// Typing alone searches once more than three counted characters are entered.
    static func shouldSearchWhileTyping(_ query: String) -> Bool {
        countedCharacters(query) > automaticThreshold
    }

    /// Pressing Search submits any non-empty query.
    static func canSubmit(_ query: String) -> Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
