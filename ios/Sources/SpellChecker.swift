import SwiftUI
import UIKit

struct SpellChecker: View {
    @ObservedObject var model: PlayerViewModel
    let selection: Set<Int>
    @Environment(\.dismiss) private var dismiss
    @State private var language = ""
    @State private var offset = 0
    @State private var position = 0
    @State private var issue: NSRange?
    @State private var suggestions: [String] = []
    @State private var correction = ""
    @State private var edits: [Int: String] = [:]
    @State private var ignored = Set<String>()
    @State private var checker = UITextChecker()
    @State private var lines: [SubtitleLine] = []
    @State private var searching = false
    @State private var revision = 0

    private var languages: [String] { UITextChecker.availableLanguages.sorted() }
    private func text(_ line: SubtitleLine) -> String { edits[line.id] ?? line.text }

    var body: some View {
        NavigationStack {
            Form {
                Picker(ui("Dil"), selection: $language) {
                    ForEach(languages, id: \.self) { code in
                        Text(Locale(identifier: ui("tr", "en")).localizedString(forIdentifier: code) ?? code).tag(code)
                    }
                }
                if searching { ProgressView() }
                else if let issue, lines.indices.contains(position) {
                    let original = text(lines[position])
                    let word = (original as NSString).substring(with: issue)
                    Section(word) {
                        Text(original).foregroundStyle(.secondary)
                        TextField(ui("Değiştir"), text: $correction).autocorrectionDisabled()
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button(suggestion) { correction = suggestion }
                        }
                        Button(ui("Değiştir")) {
                            edits[lines[position].id] = (original as NSString).replacingCharacters(in: issue, with: correction)
                            advance(issue.location + correction.utf16.count)
                        }.disabled(correction.isEmpty || correction == word)
                        Button(ui("Atla")) { advance(NSMaxRange(issue)) }
                        Button(ui("Tümünü atla")) {
                            ignored.insert(word)
                            advance(NSMaxRange(issue))
                        }
                    }
                } else if !language.isEmpty {
                    Text(ui("Yazım hatası bulunamadı"))
                } else if languages.isEmpty {
                    Text(ui("Yüklü sözlük yok", "No dictionaries available"))
                }
            }
            .navigationTitle(ui("Yazım denetimi")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(ui("İptal")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ui("Uygula")) {
                        let script = model.document.editing(Set(edits.keys)) { line in
                            var changed = line
                            changed.text = text(line)
                            return [changed]
                        }
                        model.commitEdit(script)
                        dismiss()
                    }.disabled(edits.isEmpty)
                }
            }
            .onAppear {
                lines = model.document.lines.filter { selection.isEmpty || selection.contains($0.id) }
                language = languages.first { $0.hasPrefix(ui("tr", "en")) } ?? languages.first ?? ""
            }
            .onChange(of: language) { _ in position = 0; ignored = []; advance(0) }
            .task(id: revision) {
                guard !language.isEmpty else { return }
                while lines.indices.contains(position) {
                    if Task.isCancelled { return }
                    let string = ASSOverrides.spellText(text(lines[position]))
                    let range = NSRange(location: 0, length: string.utf16.count)
                    if offset < range.length {
                        let miss = checker.rangeOfMisspelledWord(in: string, range: range, startingAt: offset,
                                                                  wrap: false, language: language)
                        if miss.location != NSNotFound, miss.length > 0, miss.location >= offset {
                            let word = (string as NSString).substring(with: miss)
                            if ignored.contains(word) { offset = NSMaxRange(miss); continue }
                            issue = miss
                            suggestions = Array((checker.guesses(forWordRange: miss, in: string, language: language) ?? []).prefix(5))
                            correction = suggestions.first ?? word
                            break
                        }
                    }
                    offset = 0
                    position += 1
                    if position.isMultiple(of: 20) { await Task.yield() }
                }
                searching = false
            }
        }
    }

    private func advance(_ next: Int) {
        issue = nil
        searching = true
        offset = next
        revision += 1
    }
}
