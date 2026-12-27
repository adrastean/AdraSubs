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
                        NavigationLink {
                            StyleEditor(model: model, original: name, fields: fields)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(name).font(.headline)
                                Text([fields["fontname"], fields["fontsize"]].compactMap { $0 }.joined(separator: " · "))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }.padding(.vertical, 4)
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

    @State private var tab = 0
    @State private var preview: CGImage?
    @State private var renderer = LibAssRenderer(frameWidth: 960, frameHeight: 260)

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Color(white: 0.15)
                if let preview { Image(decorative: preview, scale: 1).resizable().scaledToFit() }
            }
            .frame(height: 94)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
            .task(id: fields) {
                let sample = SubtitleDocument(LibAssRenderer.sampleASS)
                var style = fields
                style["name"] = "Default"
                style["alignment"] = "5"
                guard let script = sample.styleScript("Default", fields: style, copy: false) else { return }
                let compact = script.replacingOccurrences(of: "PlayResY: 720", with: "PlayResY: 347")
                renderer?.loadScript(compact)
                preview = renderer?.renderFrame(atMs: 1000).image
            }
            Picker("Stil ayarları", selection: $tab) {
                Text("Yazı").tag(0)
                Text("Renk").tag(1)
                Text("Yerleşim").tag(2)
            }
            .pickerStyle(.segmented).padding(.horizontal)
            settings
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationBarTitleDisplayMode(.inline)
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

    private var settings: some View {
        Form {
            if tab == 0 {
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
                    NavigationLink {
                        FontBrowser(model: model, selection: field("fontname"))
                    } label: {
                        LabeledContent("Yazı tipi", value: fields["fontname"] ?? "")
                    }
                    number("Boyut", "fontsize", range: 1...500)
                    flag("Kalın", "bold")
                    flag("İtalik", "italic")
                    flag("Altı çizili", "underline")
                    flag("Üstü çizili", "strikeout")
                }
            } else if tab == 1 {
                Section("Renkler") {
                    color("Metin", "primarycolour")
                    color("Karaoke", "secondarycolour")
                    color("Kenar", "outlinecolour")
                    color("Gölge", "backcolour")
                }
            } else {
                Section("Görünüm") {
                    number("Kenar kalınlığı", "outline", range: 0...100)
                    number("Gölge", "shadow", range: 0...100)
                }
                Section("Hizalama") {
                    Grid {
                        ForEach([7, 4, 1], id: \.self) { base in
                            GridRow {
                                ForEach(base..<(base + 3), id: \.self) { value in
                                    let active = fields["alignment"] == String(value)
                                    Button { fields["alignment"] = String(value) } label: {
                                        Image(systemName: active ? "circle.inset.filled" : "circle")
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                            .background(Color.indigo.opacity(active ? 0.22 : 0.05), in: RoundedRectangle(cornerRadius: 8))
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Hizalama \(value)")
                                }
                            }
                        }
                    }
                }
                Section("Kenar boşlukları") {
                    number("Sol", "marginl", range: 0...9999)
                    number("Sağ", "marginr", range: 0...9999)
                    number("Dikey", "marginv", range: 0...9999)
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
        ), in: range, step: key.hasPrefix("margin") || key == "fontsize" ? 1 : 0.5)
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
