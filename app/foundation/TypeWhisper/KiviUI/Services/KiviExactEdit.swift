import Foundation

enum KiviExactEdit {
    struct Correction: Equatable {
        let heard: String
        let spelling: String
    }

    enum Failure: LocalizedError {
        case ambiguous
        var errorDescription: String? { "I couldn’t find one exact match. Try a longer phrase or say which occurrence." }
    }

    static func apply(_ request: String, to text: String) throws -> String? {
        try resolve(request, in: text)?.text
    }

    static func resolve(_ request: String, in text: String) throws -> (text: String, correction: Correction?)? {
        let command = request.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        func groups(_ pattern: String) -> [String]? {
            guard let match = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
                .firstMatch(in: command, range: NSRange(command.startIndex..., in: command)) else { return nil }
            return (1..<match.numberOfRanges).compactMap { index in
                Range(match.range(at: index), in: command).map { String(command[$0]) }
            }
        }
        if groups(#"^(?:delete|remove) (?:the )?last sentence$"#) != nil {
            var start: String.Index?
            text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { _, range, _, _ in start = range.lowerBound }
            guard let start, !text[..<start].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.ambiguous }
            return (String(text[..<start]).trimmingCharacters(in: .whitespacesAndNewlines), nil)
        }
        var old: String, new: String
        var ordinal: String?
        if let parts = groups(#"^(?:replace|change) (?:the )?(first|second|third|last) (.+?) (?:with|to) (.+)$"#)
            ?? groups(#"^(?:the )?(first|second|third|last) (.+?) should be (.+)$"#) {
            ordinal = parts[0].lowercased(); old = parts[1]; new = parts[2]
        } else if let parts = groups(#"^(?:replace|change)\s+(.+?)\s+(?:with|to)\s+(.+)$"#) {
            old = parts[0]; new = parts[1]
        } else if let parts = groups(#"^(?:it['’]s |it is |that['’]s )?([^,]+?),? not (.+)$"#), command.contains(",") || command.lowercased().hasPrefix("it") {
            old = parts[1]; new = parts[0]
        } else if let parts = groups(#"^(?:keep|make) (.+?) (uppercase|lowercase)$"#) {
            old = parts[0]; new = parts[1].lowercased() == "uppercase" ? old.uppercased() : old.lowercased()
        } else if let parts = groups(#"^(?:spell |it['’]s |that['’]s )?([\p{L}]+)[, ]+((?:[a-z][ ,.-]+){1,29}[a-z])$"#) {
            old = parts[0]; new = parts[1].filter(\.isLetter).lowercased()
            if old.first?.isUppercase == true { new = new.capitalized }
        } else { return nil }
        let regex = try NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_])"# + NSRegularExpression.escapedPattern(for: old) + #"(?![\p{L}\p{N}_])"#, options: .caseInsensitive)
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        let index: Int
        switch ordinal {
        case "first": index = 0
        case "second": index = 1
        case "third": index = 2
        case "last": index = matches.count - 1
        default:
            guard matches.count == 1 else { throw Failure.ambiguous }
            index = 0
        }
        guard matches.indices.contains(index), let range = Range(matches[index].range, in: text) else { throw Failure.ambiguous }
        let heard = String(text[range])
        let eligible = ordinal == nil && heard != new && [heard, new].allSatisfy { $0.count <= 48 && $0.allSatisfy(\.isLetter) }
        return (text.replacingCharacters(in: range, with: new), eligible ? Correction(heard: heard, spelling: new) : nil)
    }
}
