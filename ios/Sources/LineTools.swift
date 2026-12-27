import SwiftUI
import UIKit

struct LineSelection: View {
    let document: SubtitleDocument
    @Binding var selection: Set<Int>
    @Environment(\.dismiss) private var dismiss
    @State private var field = "text"
    @State private var mode = "contains"
    @State private var operation = "set"
    @State private var query = ""
    @State private var caseSensitive = false
    @State private var inverted = false
    @State private var invalid = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Aranacak ifade", text: $query)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Picker("Alan", selection: $field) {
                    Text("Metin").tag("text")
                    Text("Stil").tag("style")
                    Text("Konuşmacı").tag("name")
                    Text("Efekt").tag("effect")
                }
                Picker("Eşleşme", selection: $mode) {
                    Text("İçerir").tag("contains")
                    Text("Tam eşleşme").tag("exact")
                    Text("Düzenli ifade").tag("regex")
                }
                Toggle("Büyük/küçük harf duyarlı", isOn: $caseSensitive)
                Toggle("Eşleşmeyenleri seç", isOn: $inverted)
                Picker("Seçim", selection: $operation) {
                    Text("Değiştir").tag("set")
                    Text("Ekle").tag("add")
                    Text("Çıkar").tag("remove")
                }
                if invalid { Text("Düzenli ifadeyi kontrol edin.").foregroundStyle(.red) }
            }
            .navigationTitle("Koşula göre seç")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("İptal") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Seç") {
                        do {
                            let matches = try document.matching(query, field: field, mode: mode,
                                                                caseSensitive: caseSensitive, inverted: inverted)
                            switch operation {
                            case "add": selection.formUnion(matches)
                            case "remove": selection.subtract(matches)
                            default: selection = matches
                            }
                            dismiss()
                        } catch { invalid = true }
                    }
                    .disabled(query.isEmpty && mode != "exact")
                }
            }
        }
    }
}

struct PasteOver: View {
    @ObservedObject var model: PlayerViewModel
    let selection: Set<Int>
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var keys: Set<String> = ["text"]
    @State private var invalid = false
    private let fields = [
        ("text", "Metin"), ("start", "Başlangıç"), ("end", "Bitiş"), ("style", "Stil"),
        ("name", "Konuşmacı"), ("layer", "Katman"), ("effect", "Efekt"),
        ("marginl", "Sol kenar"), ("marginr", "Sağ kenar"), ("marginv", "Dikey kenar")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("\(selection.count) hedef satır · Dosya sırasıyla") {
                    Button("Panodan al") { input = UIPasteboard.general.string ?? "" }
                    TextEditor(text: $input).frame(minHeight: 100).autocorrectionDisabled()
                    if invalid { Text("Satırları, seçilen alanları ve zamanları kontrol edin.").foregroundStyle(.red) }
                }
                Section("Yapıştırılacak alanlar") {
                    HStack {
                        Button("Metin") { keys = ["text"] }
                        Button("Zaman") { keys = ["start", "end"] }
                        Button("Tümü") { keys = Set(fields.map(\.0)) }
                    }
                    .buttonStyle(.borderless)
                    ForEach(fields, id: \.0) { key, label in
                        Toggle(label, isOn: Binding(
                            get: { keys.contains(key) },
                            set: { enabled in
                                if enabled { keys.insert(key) } else { keys.remove(key) }
                            }
                        ))
                    }
                }
            }
            .navigationTitle("Üzerine yapıştır")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("İptal") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Uygula") {
                        guard let result = model.document.pasteOver(selection, input: input, keys: keys) else {
                            invalid = true
                            return
                        }
                        model.commitEdit(result)
                        dismiss()
                    }
                    .disabled(input.isEmpty || keys.isEmpty)
                }
            }
        }
    }
}
