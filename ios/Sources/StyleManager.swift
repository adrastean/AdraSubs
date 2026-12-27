import SwiftUI
import UIKit

struct StyleManager: View {
    @ObservedObject var model: PlayerViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.document.styles.isEmpty {
                    Text("Bu dosyada V4+ stili yok.")
                }
                ForEach(model.document.styles, id: \.self) { name in
                    if let fields = model.document.styleFields(name) {
                        NavigationLink(name) {
                            StyleEditor(model: model, original: name, fields: fields)
                        }
                    } else {
                        Text("\(name) · Biçim okunamadı")
                    }
                }
            }
            .navigationTitle("Stiller")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Bitti") { dismiss() }
                }
            }
        }
    }
}

private struct StyleEditor: View {
    @ObservedObject var model: PlayerViewModel
    let original: String
    @State var fields: [String: String]
    @Environment(\.dismiss) private var dismiss
    @State private var copy = false
    @State private var invalidName = false

    var body: some View {
        Form {
            Section("Stil") {
                Toggle("Yeni stil olarak kaydet", isOn: $copy)
                    .onChange(of: copy) { enabled in
                        fields["name"] = enabled ? original + " 2" : original
                    }
                if copy {
                    TextField("Stil adı", text: field("name"))
                }
                if invalidName {
                    Text("Benzersiz bir ad girin. Virgül kullanmayın.").foregroundStyle(.red)
                }
            }
            Section("Yazı") {
                Picker("Yazı tipi", selection: field("fontname")) {
                    let fonts = UIFont.familyNames.sorted()
                    if let current = fields["fontname"], !fonts.contains(current) {
                        Text(current).tag(current)
                    }
                    ForEach(fonts, id: \.self) { name in
                        Text(name).font(.custom(name, size: 17)).tag(name)
                    }
                }
                number("Boyut", "fontsize", range: 1...500)
                flag("Kalın", "bold")
                flag("İtalik", "italic")
                flag("Altı çizili", "underline")
                flag("Üstü çizili", "strikeout")
            }
            Section("Renkler") {
                color("Metin", "primarycolour")
                color("Karaoke", "secondarycolour")
                color("Kenar", "outlinecolour")
                color("Gölge", "backcolour")
            }
            Section("Görünüm") {
                number("Kenar kalınlığı", "outline", range: 0...100)
                number("Gölge", "shadow", range: 0...100)
                Picker("Hizalama", selection: field("alignment")) {
                    ForEach(1...9, id: \.self) { value in
                        let vertical = ["Alt", "Orta", "Üst"][(value - 1) / 3]
                        let horizontal = ["sol", "orta", "sağ"][(value - 1) % 3]
                        Text("\(vertical) · \(horizontal)").tag(String(value))
                    }
                }
            }
        }
        .navigationTitle(original)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Uygula") {
                    fields["name"] = fields["name"]?.trimmingCharacters(in: .whitespaces)
                    guard let script = model.document.styleScript(original, fields: fields, copy: copy) else {
                        invalidName = true
                        return
                    }
                    model.commitEdit(script)
                    dismiss()
                }
            }
        }
    }

    private func field(_ key: String) -> Binding<String> {
        Binding(get: { fields[key] ?? "" }, set: { fields[key] = $0 })
    }

    private func flag(_ title: String, _ key: String) -> some View {
        Toggle(title, isOn: Binding(
            get: { (Int(fields[key] ?? "") ?? 0) != 0 },
            set: { fields[key] = $0 ? "-1" : "0" }
        ))
    }

    private func number(_ title: String, _ key: String, range: ClosedRange<Double>) -> some View {
        Stepper("\(title) · \(fields[key] ?? "0")", value: Binding(
            get: { Double(fields[key] ?? "") ?? range.lowerBound },
            set: { fields[key] = String(format: "%g", $0) }
        ), in: range, step: key == "fontsize" ? 1 : 0.5)
    }

    private func color(_ title: String, _ key: String) -> some View {
        ColorPicker(title, selection: Binding(
            get: {
                let raw = (fields[key] ?? "").uppercased()
                let value = UInt32(raw.replacingOccurrences(of: "&H", with: "")
                    .replacingOccurrences(of: "&", with: ""), radix: 16) ?? 0
                return Color(red: Double(value & 255) / 255,
                             green: Double((value >> 8) & 255) / 255,
                             blue: Double((value >> 16) & 255) / 255,
                             opacity: 1 - Double(value >> 24) / 255)
            },
            set: { selected in
                var red: CGFloat = 0
                var green: CGFloat = 0
                var blue: CGFloat = 0
                var alpha: CGFloat = 0
                guard UIColor(selected).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return }
                let bytes = [1 - alpha, blue, green, red].map { Int((min(1, max(0, $0)) * 255).rounded()) }
                fields[key] = "&H" + bytes.map { String(format: "%02X", $0) }.joined()
            }
        ))
    }
}
