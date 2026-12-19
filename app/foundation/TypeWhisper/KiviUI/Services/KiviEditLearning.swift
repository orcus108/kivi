import Foundation

// Kivi learns from what people do after dictating, not from what they configure.
// Everything here is local: outcome metadata, a short-lived bounded sample of
// edited passages, deterministic pattern detection and user-approved habits.

/// How a dictated passage ended, as observed through Accessibility.
enum KiviTakeEnding: String, Codable, Sendable {
    /// Left the field (sent, focus moved or observation ended) exactly as dictated.
    case untouched
    /// The person changed the passage before it left the field.
    case edited
    /// The field was cleared without a send key: the dictation was thrown away.
    case discarded
    /// Insertion could not be confirmed or the field could not be read.
    case unobservable
}

struct KiviTakeOutcome: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var date: Date
    var destination: String
    var ending: KiviTakeEnding
    // Feature flags only; no text is kept for untouched takes.
    var endedWithPeriod = false
    var startedUppercase = false
    // Historic observations have no attribution. Never infer use from destination alone.
    var appliedRuleIDs: [UUID]?
    var reversedRuleIDs: [UUID]?
}

struct KiviEditSample: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var date: Date
    var destination: String
    var original: String
    var edited: String
}

enum KiviHabitKind: String, Codable, Sendable {
    case dropTrailingPeriod, lowercaseStart, dropOpening, replace
}

/// One observed instance of a habit inside a single edit.
struct KiviHabitSignal: Hashable, Sendable {
    var kind: KiviHabitKind
    var phrase = ""
    var replacement = ""
}

/// A habit the person approved. Applied deterministically, without a model.
struct KiviHabitRule: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var kind: KiviHabitKind
    var destination: String
    var phrase = ""
    var createdAt: Date
    // Missing on older rules, which remain local to their original destination.
    var everywhere: Bool?
    var editsAtApproval: Int?
    var scopeLabel: String { everywhere == true ? "Everywhere" : destination }

    func matches(_ name: String) -> Bool {
        everywhere == true || destination.caseInsensitiveCompare(name) == .orderedSame
    }
}

struct KiviHabitSuggestion: Identifiable, Equatable, Sendable {
    var kind: KiviHabitKind
    /// Empty for vocabulary, which applies everywhere through Dictionary.
    var destination: String
    var phrase: String
    var replacement: String
    var count: Int
    var observed: Int
    var example: KiviEditSample
    var id: String { KiviEditLearning.key(kind, destination, phrase, replacement) }

    var title: String {
        switch kind {
        case .dropTrailingPeriod: "You remove the full stop at the end in \(destination)"
        case .lowercaseStart: "You start messages in lowercase in \(destination)"
        case .dropOpening: "You delete “\(phrase)” at the start in \(destination)"
        case .replace: "You keep changing “\(phrase)” to “\(replacement)”"
        }
    }
    var evidence: String {
        switch kind {
        case .dropTrailingPeriod, .lowercaseStart: "\(count) matching edits recently"
        case .dropOpening, .replace: "\(count) times recently"
        }
    }
    var repeatedElsewhere = false
    var allowsEverywhere: Bool { repeatedElsewhere && count >= 3 && (kind == .lowercaseStart || kind == .dropTrailingPeriod) }

    var preview: String {
        let rule = KiviHabitRule(kind: kind, destination: destination, phrase: phrase, createdAt: example.date)
        return KiviHabitApplier.apply(example.original, rules: [rule]).text
    }

    var action: String {
        switch kind {
        case .dropTrailingPeriod: "Leave it off in \(destination)"
        case .lowercaseStart: "Start in lowercase in \(destination)"
        case .dropOpening: "Leave it out in \(destination)"
        case .replace: "Add “\(replacement)” to Dictionary everywhere"
        }
    }
}

// MARK: - Detection (pure)

enum KiviEditSignals {
    private static let firstPersonI: Set<String> = ["i", "i'm", "i’m", "i've", "i’ve", "i'll", "i’ll", "i'd", "i’d"]
    private static let negations: Set<String> = ["not", "no", "never", "don't", "don’t", "can't", "can’t", "won't", "won’t", "isn't", "isn’t", "didn't", "didn’t", "cannot"]

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// Lowercased word without surrounding punctuation, for alignment.
    static func norm(_ word: String) -> String {
        word.trimmingCharacters(in: .punctuationCharacters.union(.symbols)).lowercased()
    }

    static func display(_ word: String) -> String {
        word.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
    }

    /// Signals for one dictated passage and what the person turned it into.
    /// Substantial rewrites produce nothing: they show intent, not a habit.
    static func signals(original rawOriginal: String, edited rawEdited: String) -> [KiviHabitSignal] {
        let original = rawOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
        let edited = rawEdited.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty, !edited.isEmpty, original != edited,
              original.count <= 2_000, edited.count <= 2_000 else { return [] }
        let ow = words(original), ew = words(edited)
        let on = ow.map(norm), en = ew.map(norm)
        let common = lcs(on, en)
        guard Double(common.count) >= 0.5 * Double(max(on.count, en.count)) else { return [] }

        var result: [KiviHabitSignal] = []

        // Full stop removed at the very end, last word otherwise kept.
        if original.hasSuffix("."), !original.hasSuffix(".."), !edited.hasSuffix("."),
           let last = edited.last, last.isLetter || last.isNumber,
           let lo = on.last, let le = en.last, lo == le {
            result.append(.init(kind: .dropTrailingPeriod))
        }

        // Opening words removed; the rest of the passage begins the same way.
        var droppedOpening = 0
        if ew.count < ow.count {
            let k = ow.count - ew.count
            if (1...4).contains(k), Array(on[k...]) == en {
                let phrase = on[0..<k].joined(separator: " ")
                if !phrase.isEmpty, phrase.count <= 30, !phrase.contains(where: \.isNumber) {
                    result.append(.init(kind: .dropOpening, phrase: phrase))
                    droppedOpening = k
                }
            }
        }

        // First letter lowered, first word otherwise unchanged.
        let firstOriginal = ow[droppedOpening]
        if let o = firstOriginal.first, let e = edited.first, o.isUppercase, e.isLowercase,
           String(o).lowercased() == String(e), on[droppedOpening] == en.first,
           !firstPersonI.contains(on[droppedOpening]),
           !(firstOriginal.count > 1 && firstOriginal == firstOriginal.uppercased()) {
            result.append(.init(kind: .lowercaseStart))
        }

        // Short replaced spans that introduce a capitalised term: names and products
        // like “Claude Code” or “Kivi”. Ordinary-word swaps depend on context and
        // facts, so they never become global replacements.
        for (from, to, start) in replacedSpans(ow, ew, common: common) where start > 0 || droppedOpening == 0 {
            guard (1...3).contains(from.count), (1...3).contains(to.count) else { continue }
            let fromText = from.map(norm).joined(separator: " ")
            let toText = to.map(display).joined(separator: " ")
            guard !fromText.isEmpty, !toText.isEmpty,
                  !(fromText + toText).contains(where: \.isNumber),
                  !from.map(norm).contains(where: negations.contains), !to.map(norm).contains(where: negations.contains),
                  toText.contains(where: \.isUppercase),
                  fromText != toText,
                  !(from.map(norm) + to.map(norm)).contains(where: calendarWords.contains),
                  similarity(fromText, toText) >= 0.5,
                  // Only a sentence-start case change is noise.
                  !(start == 0 && fromText == toText.lowercased()) else { continue }
            result.append(.init(kind: .replace, phrase: fromText, replacement: toText))
        }
        return result
    }

    /// Longest common subsequence of normalised words, as index pairs.
    static func lcs(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        guard !a.isEmpty, !b.isEmpty, a.count * b.count <= 250_000 else { return [] }
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var pairs: [(Int, Int)] = []
        var i = 0, j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] { pairs.append((i, j)); i += 1; j += 1 }
            else if table[i + 1][j] >= table[i][j + 1] { i += 1 } else { j += 1 }
        }
        return pairs
    }

    /// Changed stretches: unaligned words plus aligned words whose capitalisation
    /// changed, so “cloud code → Claude Code” stays one span. `start` is the original index.
    static func replacedSpans(_ a: [String], _ b: [String], common: [(Int, Int)]) -> [(from: [String], to: [String], start: Int)] {
        var spans: [(from: [String], to: [String], start: Int)] = []
        var from: [String] = [], to: [String] = [], start = 0
        func flush() {
            if !from.isEmpty, !to.isEmpty, from.map(display) != to.map(display) { spans.append((from, to, start)) }
            from = []; to = []
        }
        var pi = 0, pj = 0
        for (i, j) in common + [(a.count, b.count)] {
            if i > pi || j > pj {
                if from.isEmpty && to.isEmpty { start = pi }
                from += a[pi..<i]; to += b[pj..<j]
            }
            if i < a.count, j < b.count, display(a[i]) != display(b[j]) {
                if from.isEmpty && to.isEmpty { start = i }
                from.append(a[i]); to.append(b[j])
            } else {
                flush()
            }
            pi = i + 1; pj = j + 1
        }
        flush()
        return spans
    }

    /// Misrecognitions look alike (kiwi → Kivi); changes of fact usually don't (Rohan → Priya).
    static func similarity(_ x: String, _ y: String) -> Double {
        let a = Array(x.lowercased().filter { !$0.isWhitespace }), b = Array(y.lowercased().filter { !$0.isWhitespace })
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var previous = row[0]; row[0] = i
            for j in 1...b.count {
                let current = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
                previous = current
            }
        }
        return 1 - Double(row[b.count]) / Double(max(a.count, b.count))
    }

    static let calendarWords: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
        "today", "tomorrow", "yesterday", "morning", "evening", "tonight"]
}

// MARK: - Habit application (pure, deterministic)

enum KiviHabitApplier {
    static func apply(_ text: String, rules: [KiviHabitRule]) -> (text: String, applied: [KiviHabitKind], ruleIDs: [UUID]) {
        guard !rules.isEmpty else { return (text, [], []) }
        var result = text
        var applied: [KiviHabitRule] = []
        let leading = String(result.prefix(while: \.isWhitespace))
        var body = String(result.dropFirst(leading.count))
        let trailing = String(body.reversed().prefix(while: \.isWhitespace).reversed())
        body = String(body.dropLast(trailing.count))

        for rule in rules where rule.kind == .dropOpening {
            let phraseWords = rule.phrase.split(separator: " ").map(String.init)
            let bodyWords = KiviEditSignals.words(body)
            guard bodyWords.count > phraseWords.count,
                  bodyWords.prefix(phraseWords.count).map(KiviEditSignals.norm) == phraseWords else { continue }
            var rest = Substring(body)
            for _ in phraseWords {
                rest = rest.drop(while: \.isWhitespace)
                rest = rest.drop(while: { !$0.isWhitespace })
            }
            rest = rest.drop(while: { $0.isWhitespace || $0 == "," || $0 == "-" || $0 == "–" || $0 == "—" })
            guard let first = rest.first else { continue }
            let capitalise = body.first?.isUppercase == true
            body = (capitalise ? first.uppercased() : String(first)) + rest.dropFirst()
            applied.append(rule)
            break
        }
        if let rule = rules.first(where: { $0.kind == .lowercaseStart }),
           let firstWord = KiviEditSignals.words(body).first, let first = body.first, first.isUppercase,
           !["i", "i'm", "i’m", "i've", "i’ve", "i'll", "i’ll", "i'd", "i’d"].contains(KiviEditSignals.norm(firstWord)),
           !(firstWord.count > 1 && firstWord == firstWord.uppercased()) {
            body = first.lowercased() + body.dropFirst()
            applied.append(rule)
        }
        if let rule = rules.first(where: { $0.kind == .dropTrailingPeriod }), body.hasSuffix("."), !body.hasSuffix("..") {
            body.removeLast()
            applied.append(rule)
        }
        result = leading + body + trailing
        return (result, applied.map(\.kind), applied.map(\.id))
    }
}

// MARK: - Store and suggestions

enum KiviEditLearning {
    static let outcomesKey = "kiviEditOutcomes"
    static let samplesKey = "kiviEditSamples"
    static let rulesKey = "kiviHabitRules"
    static let dismissedKey = "kiviHabitDismissed"
    static let changedNotification = Notification.Name("KiviEditLearningChanged")
    static let maxOutcomes = 1_000
    static let outcomeDays = 60.0
    static let maxSamples = 150
    static let sampleDays = 14.0

    static func key(_ kind: KiviHabitKind, _ destination: String, _ phrase: String, _ replacement: String) -> String {
        [kind.rawValue, destination.lowercased(), phrase, replacement.lowercased()].joined(separator: "|")
    }

    /// Browser tabs are their own destination (mail.google.com, chatgpt.com);
    /// native apps use their name.
    static func destination(appName: String?, url: String?) -> String? {
        if let url, let host = URL(string: url)?.host?.lowercased(), !host.isEmpty {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        guard let appName, !appName.isEmpty else { return nil }
        return appName
    }

    // MARK: Persistence

    static func load<T: Decodable>(_ key: String, _ defaults: UserDefaults) -> [T] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([T].self, from: $0) } ?? []
    }
    static func save<T: Encodable>(_ value: [T], _ key: String, _ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    static func outcomes(_ defaults: UserDefaults = .standard, now: Date = Date()) -> [KiviTakeOutcome] {
        (load(outcomesKey, defaults) as [KiviTakeOutcome]).filter { now.timeIntervalSince($0.date) < outcomeDays * 86_400 }
    }
    static func samples(_ defaults: UserDefaults = .standard, now: Date = Date()) -> [KiviEditSample] {
        (load(samplesKey, defaults) as [KiviEditSample]).filter { now.timeIntervalSince($0.date) < sampleDays * 86_400 }
    }
    static func rules(_ defaults: UserDefaults = .standard) -> [KiviHabitRule] { load(rulesKey, defaults) }
    static func dismissed(_ defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: dismissedKey) ?? [])
    }

    /// Record how one dictated passage ended. Text is kept only for edits, bounded and short-lived.
    static func record(destination: String, inserted: String, final: String?, ending: KiviTakeEnding,
                       appliedRuleIDs: [UUID] = [], defaults: UserDefaults = .standard, now: Date = Date()) {
        let trimmed = inserted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let used = appliedRuleIDs.isEmpty ? [] : rules(defaults).filter {
            appliedRuleIDs.contains($0.id) && $0.matches(destination) && $0.createdAt <= now
        }
        // An isolated reversal is observable. A rewrite or another edit is ambiguous.
        let reversed = used.filter { rule in
            guard ending == .edited, let final, final != inserted, final.count <= 2_000 else { return false }
            return KiviHabitApplier.apply(final, rules: [rule]).text == inserted
        }
        var list = outcomes(defaults, now: now)
        list.append(.init(date: now, destination: destination, ending: ending,
                          endedWithPeriod: trimmed.hasSuffix(".") && !trimmed.hasSuffix(".."),
                          startedUppercase: trimmed.first?.isUppercase == true,
                          appliedRuleIDs: used.isEmpty ? nil : used.map(\.id),
                          reversedRuleIDs: reversed.isEmpty ? nil : reversed.map(\.id)))
        save(Array(list.suffix(maxOutcomes)), outcomesKey, defaults)
        if ending == .edited, let final, final != inserted, inserted.count <= 2_000, final.count <= 2_000 {
            var stored = samples(defaults, now: now)
            stored.append(.init(date: now, destination: destination, original: inserted, edited: final))
            save(Array(stored.suffix(maxSamples)), samplesKey, defaults)
        }
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }

    static func forgetEvidence(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: outcomesKey)
        defaults.removeObject(forKey: samplesKey)
        var retained = rules(defaults)
        if retained.contains(where: { $0.editsAtApproval != nil }) {
            for index in retained.indices { retained[index].editsAtApproval = nil }
            save(retained, rulesKey, defaults)
        }
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }

    static func dismiss(_ suggestion: KiviHabitSuggestion, defaults: UserDefaults = .standard) {
        defaults.set(Array(dismissed(defaults).union([suggestion.id])), forKey: dismissedKey)
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }

    /// Saves a style habit. Vocabulary goes through Dictionary instead (see KiviNoticedModel).
    @discardableResult
    static func adopt(_ suggestion: KiviHabitSuggestion, everywhere: Bool = false, defaults: UserDefaults = .standard, now: Date = Date()) -> KiviHabitRule? {
        guard suggestion.kind != .replace, !suggestion.destination.isEmpty,
              !everywhere || suggestion.allowsEverywhere else { return nil }
        var list = rules(defaults)
        let rule = KiviHabitRule(kind: suggestion.kind, destination: suggestion.destination, phrase: suggestion.phrase, createdAt: now, everywhere: everywhere, editsAtApproval: suggestion.count)
        guard !list.contains(where: { $0.kind == rule.kind && (everywhere || $0.matches(rule.destination)) && $0.phrase == rule.phrase }) else { return nil }
        list.append(rule)
        save(list, rulesKey, defaults)
        NotificationCenter.default.post(name: changedNotification, object: nil)
        return rule
    }

    static func remove(rule id: UUID, defaults: UserDefaults = .standard) {
        save(rules(defaults).filter { $0.id != id }, rulesKey, defaults)
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }

    static func apply(_ text: String, destination: String?, defaults: UserDefaults = .standard) -> (text: String, applied: [KiviHabitKind], ruleIDs: [UUID]) {
        guard let destination else { return (text, [], []) }
        let matching = rules(defaults).filter { $0.matches(destination) }
        return KiviHabitApplier.apply(text, rules: matching)
    }

    // MARK: Suggestions

    /// Patterns that recur across separate takes. Formatting habits also need to hold
    /// for most observed messages in that destination, so an occasional edit is not a rule.
    static func suggestions(samples: [KiviEditSample], outcomes: [KiviTakeOutcome], rules: [KiviHabitRule],
                            dismissed: Set<String>, vocabularyKnown: (String) -> Bool = { _ in false }) -> [KiviHabitSuggestion] {
        struct Bucket { var count = 0; var example: KiviEditSample }
        var buckets: [String: (signal: KiviHabitSignal, destination: String, bucket: Bucket)] = [:]
        for sample in samples.sorted(by: { $0.date < $1.date }) {
            for signal in Set(KiviEditSignals.signals(original: sample.original, edited: sample.edited)) {
                let destination = signal.kind == .replace ? "" : sample.destination
                let k = key(signal.kind, destination, signal.phrase, signal.replacement)
                var entry = buckets[k] ?? (signal, destination, Bucket(example: sample))
                entry.bucket.count += 1
                entry.bucket.example = sample
                buckets[k] = entry
            }
        }
        var result: [KiviHabitSuggestion] = []
        for (k, entry) in buckets where !dismissed.contains(k) {
            let signal = entry.signal, destination = entry.destination
            if rules.contains(where: { $0.kind == signal.kind && $0.matches(destination) && $0.phrase == signal.phrase }) { continue }
            var observed = entry.bucket.count
            switch signal.kind {
            case .dropTrailingPeriod, .lowercaseStart:
                let relevant = outcomes.filter {
                    $0.destination.caseInsensitiveCompare(destination) == .orderedSame
                        && ($0.ending == .untouched || $0.ending == .edited)
                        && (signal.kind == .dropTrailingPeriod ? $0.endedWithPeriod : $0.startedUppercase)
                }.suffix(20)
                observed = max(relevant.count, entry.bucket.count)
                guard entry.bucket.count >= 3, Double(entry.bucket.count) >= 0.6 * Double(observed) else { continue }
            case .dropOpening:
                guard entry.bucket.count >= 3 else { continue }
            case .replace:
                guard entry.bucket.count >= 2, !vocabularyKnown(signal.phrase) else { continue }
            }
            result.append(.init(kind: signal.kind, destination: destination, phrase: signal.phrase, replacement: signal.replacement,
                                count: entry.bucket.count, observed: observed, example: entry.bucket.example))
        }
        // Only offer a broader scope when the same habit independently qualifies
        // in another destination. Never absorb existing local approvals.
        let qualified = result
        for index in result.indices {
            let candidate = result[index]
            result[index].repeatedElsewhere = !rules.contains { $0.kind == candidate.kind }
                && qualified.contains { $0.kind == candidate.kind && $0.id != candidate.id }
        }
        // Keep Chat and Insights in agreement when one edit produces two signals.
        return result.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            if $0.example.date != $1.example.date { return $0.example.date > $1.example.date }
            return $0.id < $1.id
        }
    }

    // MARK: Insights

    struct HabitEvidence: Equatable {
        var unchanged = 0
        var reversed = 0
        var otherEdits = 0
        var unclear = 0
        var total: Int { unchanged + reversed + otherEdits + unclear }
        var summary: String {
            guard total > 0 else { return "No matching dictations checked yet." }
            return "\(unchanged) unchanged · \(reversed) reversed · \(otherEdits) other edits · \(unclear) unclear"
        }
    }

    static func evidence(for rule: KiviHabitRule, in outcomes: [KiviTakeOutcome]) -> HabitEvidence {
        var result = HabitEvidence()
        for take in outcomes where take.date >= rule.createdAt && rule.matches(take.destination)
            && take.appliedRuleIDs?.contains(rule.id) == true {
            switch take.ending {
            case .untouched: result.unchanged += 1
            case .edited:
                if take.reversedRuleIDs?.contains(rule.id) == true { result.reversed += 1 }
                else { result.otherEdits += 1 }
            case .discarded, .unobservable: result.unclear += 1
            }
        }
        return result
    }

    struct DestinationQuality: Identifiable, Equatable {
        var id: String { destination }
        var destination: String
        var observed: Int
        var untouched: Int
        var edited: Int
        var discarded: Int { observed - untouched - edited }
        var unobservable: Int
        var untouchedRate: Double? { observed > 0 ? Double(untouched) / Double(observed) : nil }
    }

    /// Untouched rate counts only takes Kivi could follow to the end.
    static func quality(_ outcomes: [KiviTakeOutcome], since: Date? = nil, before end: Date = .distantFuture) -> (overall: DestinationQuality, destinations: [DestinationQuality]) {
        let list = outcomes.filter { $0.date >= (since ?? .distantPast) && $0.date < end }
        func summarise(_ name: String, _ items: [KiviTakeOutcome]) -> DestinationQuality {
            let observed = items.filter { $0.ending == .untouched || $0.ending == .edited || $0.ending == .discarded }
            return .init(destination: name, observed: observed.count,
                         untouched: observed.filter { $0.ending == .untouched }.count,
                         edited: observed.filter { $0.ending == .edited }.count,
                         unobservable: items.filter { $0.ending == .unobservable }.count)
        }
        let grouped = Dictionary(grouping: list, by: \.destination)
        let destinations = grouped.map { summarise($0.key, $0.value) }.sorted { $0.observed + $0.unobservable > $1.observed + $1.unobservable }
        return (summarise("all", list), destinations)
    }
}
