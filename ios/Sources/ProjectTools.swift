import SwiftUI

struct ProjectProperties: View {
    @ObservedObject var model: PlayerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var changes: [String: String] = [:]

    private func value(_ key: String, fallback: String = "") -> Binding<String> {
        Binding(get: { changes[key] ?? model.document.info(key) ?? fallback },
                set: { changes[key] = $0 })
    }

    var body: some View {
        NavigationStack {
            Form {
                ForEach(["Title", "Original Script", "Original Translation", "Original Editing", "Original Timing"], id: \.self) { key in
                    let title = ui(["Title": "Başlık", "Original Script": "Senaryo", "Original Translation": "Çevirmen",
                                    "Original Editing": "Düzenleyen", "Original Timing": "Zamanlayan"][key] ?? key)
                    LabeledContent(title) {
                        TextField(title, text: value(key)).multilineTextAlignment(.trailing)
                    }
                }
                Section {
                    Picker(ui("Satır kaydırma"), selection: value("WrapStyle", fallback: "0")) {
                        Text(ui("Üst satır uzun")).tag("0")
                        Text(ui("Satır sonuna kadar", "End of line")).tag("1")
                        Text(ui("Satır kaydırma yok")).tag("2")
                        Text(ui("Alt satır uzun")).tag("3")
                    }
                    let scale = value("ScaledBorderAndShadow", fallback: "no")
                    Toggle(ui("Kontur ve gölgeyi ölçekle"), isOn: Binding(
                        get: { scale.wrappedValue.lowercased() == "yes" },
                        set: { scale.wrappedValue = $0 ? "yes" : "no" }))
                }
            }
            .navigationTitle(ui("Proje bilgileri")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(ui("İptal")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ui("Uygula")) {
                        model.commitEdit(model.document.updatingInfo(changes))
                        dismiss()
                    }.disabled(changes.isEmpty)
                }
            }
        }
    }
}

struct CommentsView: View {
    @ObservedObject var model: PlayerViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(model.document.comments.keys.sorted(), id: \.self) { id in
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.document.comments[id] ?? "")
                    Button(ui("Satıra dönüştür")) {
                        model.commitEdit(model.document.commenting([id], restore: true))
                        if model.document.comments.isEmpty { dismiss() }
                    }
                }
            }
            .navigationTitle(ui("Yorumlar"))
            .toolbar { Button(ui("Bitti")) { dismiss() } }
        }
    }
}
