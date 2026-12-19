import Foundation

/// Entire utterances only. Captures are inserted after placeholder processing and
/// cannot themselves trigger another snippet, clipboard substitution or expression.
struct KiviPhrasePattern {
    static let slots = ["[name]", "[day]", "[time]", "[topic]"]
    let pattern: String
    let fields: [String]

    static func usesFields(_ text: String) -> Bool { slots.contains { text.contains($0) } }

    init?(_ trigger: String, output: String) {
        let words = trigger.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty, words.count <= 30, !Self.slots.contains(words[0]) else { return nil }
        var names: [String] = []
        var previousVariable = false
        var fragments: [String] = []
        for word in words {
            if Self.slots.contains(word) {
                guard !previousVariable, !names.contains(word), output.contains(word) else { return nil }
                names.append(word)
                fragments.append(#"([\p{L}\p{M}\p{N}’:.'-]+(?:\s+[\p{L}\p{M}\p{N}’:.'-]+){0,3}?)"#)
                previousVariable = true
            } else {
                guard !Self.usesFields(word) else { return nil }
                fragments.append(NSRegularExpression.escapedPattern(for: word))
                previousVariable = false
            }
        }
        guard !names.isEmpty, Self.slots.allSatisfy({ !output.contains($0) || names.contains($0) }) else { return nil }
        fields = names
        pattern = "^" + fragments.joined(separator: #"\s+"#) + "$"
    }

    func expand(_ text: String, caseSensitive: Bool, output: () -> String) -> String? {
        guard text.count <= 500 else { return nil }
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
        guard let expression = try? NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive]),
              let match = expression.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) else { return nil }
        var result = output()
        for (index, key) in fields.enumerated() {
            guard let range = Range(match.range(at: index + 1), in: input) else { return nil }
            result = result.replacingOccurrences(of: key, with: String(input[range]))
        }
        return result
    }
}

extension KiviPhrasePattern {
    /// Only exact repetitions from distinct retained takes. Never scan clipboard data.
    static func repeated(_ texts: [String], excluding saved: [String]) -> (text: String, count: Int)? {
        let excluded = Set(saved.map { $0.lowercased() })
        var counts = [String: Int]()
        let candidates = texts.prefix(20).compactMap { text -> String? in
            let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (24...240).contains(line.count), line.split(whereSeparator: \.isWhitespace).count >= 5,
                  !line.contains(where: { $0.isNumber || "@{}[]".contains($0) }),
                  !line.localizedCaseInsensitiveContains("http"), !excluded.contains(line.lowercased()) else { return nil }
            counts[line.lowercased(), default: 0] += 1
            return line
        }
        guard let first = candidates.first(where: { counts[$0.lowercased(), default: 0] >= 3 }) else { return nil }
        return (first, counts[first.lowercased(), default: 0])
    }
}
