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
                TextField(ui("Aranacak ifade"), text: $query)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Picker(ui("Alan"), selection: $field) {
                    Text(ui("Metin")).tag("text")
                    Text(ui("Stil")).tag("style")
                    Text(ui("Konuşmacı")).tag("name")
                    Text(ui("Efekt")).tag("effect")
                }
                Picker(ui("Eşleşme"), selection: $mode) {
                    Text(ui("İçerir")).tag("contains")
                    Text(ui("Tam eşleşme")).tag("exact")
                    Text(ui("Düzenli ifade")).tag("regex")
                }
                Toggle(ui("Büyük/küçük harf duyarlı"), isOn: $caseSensitive)
                Toggle(ui("Eşleşmeyenleri seç"), isOn: $inverted)
                Picker(ui("Seçim"), selection: $operation) {
                    Text(ui("Değiştir")).tag("set")
                    Text(ui("Ekle")).tag("add")
                    Text(ui("Çıkar")).tag("remove")
                }
                if invalid { Text(ui("Düzenli ifadeyi kontrol edin.")).foregroundStyle(.red) }
            }
            .navigationTitle(ui("Koşula göre seç"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(ui("İptal")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ui("Seç")) {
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
        ("text", ui("Metin")), ("start", ui("Başlangıç")), ("end", ui("Bitiş")), ("style", ui("Stil")),
        ("name", ui("Konuşmacı")), ("layer", ui("Katman")), ("effect", ui("Efekt")),
        ("marginl", ui("Sol kenar")), ("marginr", ui("Sağ kenar")), ("marginv", ui("Dikey kenar"))
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section(ui("\(selection.count) hedef satır · Dosya sırasıyla", "\(selection.count) target lines · File order")) {
                    Button(ui("Panodan al")) { input = UIPasteboard.general.string ?? "" }
                    TextEditor(text: $input).frame(minHeight: 100).autocorrectionDisabled()
                    if invalid { Text(ui("Satırları, seçilen alanları ve zamanları kontrol edin.")).foregroundStyle(.red) }
                }
                Section(ui("Yapıştırılacak alanlar")) {
                    HStack {
                        Button(ui("Metin")) { keys = ["text"] }
                        Button(ui("Zaman")) { keys = ["start", "end"] }
                        Button(ui("Tümü")) { keys = Set(fields.map(\.0)) }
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
            .navigationTitle(ui("Üzerine yapıştır"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(ui("İptal")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ui("Uygula")) {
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
