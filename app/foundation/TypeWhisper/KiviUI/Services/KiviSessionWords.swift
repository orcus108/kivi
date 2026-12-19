import SwiftUI

/// Explicit, in-memory spelling hints. No files, defaults or automatic collection.
@MainActor final class KiviSessionWords: ObservableObject {
    static let shared = KiviSessionWords()
    @Published private(set) var words: [String] = []
    @Published private(set) var expires: Date?
    private var expiryTask: Task<Void, Never>?

    static func candidates(_ source: String) -> [String] {
        let common: Set<String> = ["the","and","to","from","she","he","we","they","can","i","it","this","that","please","hi","hey","dear","meet","ask","call","tell"]
        let tokens = source.prefix(8000).split { !$0.isLetter && !$0.isNumber && !"-’'".contains($0) }
        var seen = Set<String>()
        return Array(tokens.compactMap { token -> String? in
            let key = token.lowercased()
            guard token.count > 1, token.count <= 48, token.contains(where: \.isUppercase),
                  !common.contains(key), seen.insert(key).inserted else { return nil }
            return String(token)
        }.prefix(24))
    }

    func start(_ input: [String], now: Date = Date()) {
        clear()
        var seen = Set<String>()
        words = Array(input.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
            !$0.isEmpty && $0.count <= 48 && !$0.contains(where: \.isNewline) && seen.insert($0.lowercased()).inserted
        }.prefix(24))
        guard !words.isEmpty else { return }
        expires = now.addingTimeInterval(3600)
        expiryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3600)) } catch { return }
            self?.clear()
        }
    }

    func active(at date: Date = Date()) -> [String] {
        guard let expires, date < expires else { return [] }
        return words
    }

    func clear() {
        expiryTask?.cancel()
        expiryTask = nil
        words = []
        expires = nil
    }

    static func spell(_ text: String, terms: [String]) -> String {
        var result = text
        for term in terms.sorted(by: { $0.count > $1.count }) {
            let pattern = #"(?<![\p{L}\p{N}_])"# + NSRegularExpression.escapedPattern(for: term) + #"(?![\p{L}\p{N}_])"#
            result = result.replacingOccurrences(of: pattern, with: NSRegularExpression.escapedTemplate(for: term),
                                                options: [.caseInsensitive, .regularExpression])
        }
        return result
    }
}

struct KiviSessionWordPanel: View {
    @ObservedObject private var session = KiviSessionWords.shared
    @EnvironmentObject private var model: AppModel
    @State private var expanded = false
    @State private var source = ""
    @State private var terms = ""
    @State private var notice = ""
    @State private var rehearsal = ""
    private var reviewed: [String] {
        terms.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    private var valid: Bool {
        !reviewed.isEmpty && reviewed.count <= 24 && reviewed.allSatisfy { $0.count <= 48 && !$0.contains(where: \.isNewline) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s12) {
            HStack {
                Button {
                    expanded.toggle()
                    terms = session.words.joined(separator: ", ")
                    source = ""; notice = ""; rehearsal = ""
                } label: {
                    Label(session.words.isEmpty ? "temporary words" : "\(session.words.count) temporary words",
                          systemImage: expanded ? "chevron.up" : "clock")
                }.buttonStyle(KiviButton(.quiet, size: .small)).accessibilityValue(expanded ? "expanded" : "collapsed")
                if let expires = session.expires {
                    Text("until " + expires.formatted(date: .omitted, time: .shortened)).font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                    Spacer()
                    Button("end session") { session.clear(); reset() }.buttonStyle(KiviButton(.quiet, size: .small))
                }
            }
            if expanded {
                Text("For the next hour, Kivi will use these spellings and capital letters when you speak.").font(KiviType.body)
                HStack {
                    KiviField(title: "Paste a paragraph to find names", text: $source)
                    Button("find names") {
                        let found = KiviSessionWords.candidates(source)
                        terms = (reviewed + found.filter { !reviewed.contains($0) }).joined(separator: ", ")
                        notice = found.isEmpty ? "No names found. Enter words below." : "Review the list before starting."
                        source = ""
                    }.buttonStyle(KiviButton()).disabled(source.isEmpty)
                }
                KiviField(title: "Sreeram, Rizta, Ather", text: $terms)
                Text("Separate up to 24 words or names with commas. Each can have up to 48 characters.").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                KiviField(title: "Try a sentence to check capitalization", text: $rehearsal)
                if !rehearsal.isEmpty && valid {
                    Text(KiviSessionWords.spell(rehearsal, terms: reviewed)).font(KiviType.body).foregroundStyle(KiviTheme.green)
                }
                ForEach(session.words, id: \.self) { word in
                    HStack {
                        Text(word).font(KiviType.body)
                        Spacer()
                        Button("save to dictionary") {
                            do {
                                try KiviDictionaryAdapter.saveGroupedWord(written: word, misspellings: nil, editing: nil, service: model.services.dictionaryService)
                                notice = "Saved \(word) to your dictionary."
                            } catch { notice = error.localizedDescription }
                        }.buttonStyle(KiviButton(.quiet, size: .small))
                    }
                }
                if !notice.isEmpty { Text(notice).font(KiviType.footnote).foregroundStyle(KiviTheme.muted) }
                HStack {
                    Button("cancel") { reset() }.buttonStyle(KiviButton(.quiet)).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("use for one hour") { session.start(reviewed); reset() }.buttonStyle(KiviButton(primary: true)).disabled(!valid)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func reset() { source = ""; terms = ""; notice = ""; rehearsal = ""; expanded = false }
}
