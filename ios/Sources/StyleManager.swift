import SwiftUI
import UIKit

struct StyleManager: View {
    @ObservedObject var model: PlayerViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var replacement: String?
    @State private var notice = ""

    private func applySaved(_ name: String) {
        guard let fields = model.savedStyles[name], let base = model.document.styles.first else { return }
        let previous = model.document.styles.first { $0.caseInsensitiveCompare(name) == .orderedSame }
        if let script = model.document.styleScript(previous ?? base, fields: fields, copy: previous == nil) {
            model.commitEdit(script)
            notice = "\(name) projeye uygulandı"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if model.document.styles.isEmpty {
                    Text("Bu dosyada V4+ stili yok.")
                }
                if !notice.isEmpty { Text(notice).font(.caption) }
                if !model.document.lines.isEmpty && !model.document.styles.isEmpty {
                    NavigationLink("Stil yardımcısı") { StylingAssistant(model: model) }
                }
                Section("Projede") {
                    ForEach(model.document.styles, id: \.self) { name in
                        if let fields = model.document.styleFields(name) {
                            NavigationLink {
                                StyleEditor(model: model, original: name, fields: fields)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(name).font(.headline)
                                    if let font = fields["fontname"], UIFont.fontNames(forFamilyName: font).isEmpty,
                                       UIFont(name: font, size: 16) == nil {
                                        Label("Yazı tipi eksik", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                                    }
                                    Text([fields["fontname"], fields["fontsize"]].compactMap { $0 }.joined(separator: " · "))
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }.padding(.vertical, 4)
                            }
                        } else {
                            Text("\(name) · Biçim okunamadı")
                        }
                    }
                }
                if !model.savedStyles.isEmpty {
                    Section("Kitaplığım") {
                        ForEach(model.savedStyles.keys.sorted(), id: \.self) { name in
                            Button {
                                if model.document.styles.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                                    replacement = name
                                } else { applySaved(name) }
                            } label: {
                                Label(name, systemImage: "square.and.arrow.down")
                            }
                            .disabled(model.document.styles.isEmpty)
                            .swipeActions {
                                Button("Sil", role: .destructive) { model.savedStyles[name] = nil }
                            }
                        }
                    }
                }
            }
            .confirmationDialog("Aynı adlı stil tüm satırlarda güncellensin mi?", isPresented: Binding(
                get: { replacement != nil }, set: { if !$0 { replacement = nil } }
            ), titleVisibility: .visible, presenting: replacement) { name in
                Button("Güncelle") { applySaved(name) }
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

struct StyleEditor: View {
    @ObservedObject var model: PlayerViewModel
    let original: String
    @State var fields: [String: String]
    @Environment(\.dismiss) private var dismiss
    @State private var copy = false
    @State private var invalidName = false

    @State private var savePreset = false
    @State private var sampleText = "Şehir uyanırken yola çıktık."
    @State private var backdrop = Color(white: 0.15)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab = 0
    @State private var preview: CGImage?
    @State private var renderer = LibAssRenderer(frameWidth: 960, frameHeight: 260)

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                backdrop
                if let preview { Image(decorative: preview, scale: 1).resizable().scaledToFit() }
            }
            .frame(height: 94)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
            .task(id: fields.merging(["preview": sampleText]) { _, new in new }) {
                let sample = SubtitleDocument(LibAssRenderer.sampleASS)
                var style = fields
                style["name"] = "Default"
                style["alignment"] = "5"
                guard let script = sample.styleScript("Default", fields: style, copy: false) else { return }
                let text = sampleText.replacingOccurrences(of: "\n", with: "\\N")
                let compact = script.replacingOccurrences(of: "Şehir uyanırken yola çıktık.", with: text)
                    .replacingOccurrences(of: "PlayResY: 720", with: "PlayResY: 347")
                renderer?.loadScript(compact)
                preview = renderer?.renderFrame(atMs: 1000).image
            }
            HStack {
                TextField("Önizleme metni", text: $sampleText).textFieldStyle(.roundedBorder)
                ColorPicker("Önizleme zemini", selection: $backdrop).labelsHidden()
            }.padding(.horizontal)
            Picker("Stil ayarları", selection: $tab) {
                Text("Yazı").tag(0)
                Text("Renk").tag(1)
                Text("Yerleşim").tag(2)
                Text("Diğer").tag(3)
            }
            .pickerStyle(.segmented).padding(.horizontal)
            settings.animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: tab)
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
                    model.commitEdit(script, keepingDraft: model.draft != nil)
                    if savePreset, let name = fields["name"] { model.savedStyles[name] = fields }
                    dismiss()
                }
            }
        }
    }

    private var settings: some View {
        Form {
            if tab == 0 {
                Section("Stil") {
                    if model.draft == nil {
                        Toggle("Kopya oluştur", isOn: $copy)
                            .onChange(of: copy) { fields["name"] = $0 ? original + " 2" : original }
                        TextField("Stil adı", text: field("name"))
                    }
                    if !copy {
                        Text("\(model.document.lines.filter { $0.style == original }.count) satır bu stili kullanıyor")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Kitaplığıma kaydet", isOn: $savePreset)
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
            } else if tab == 2 {
                Section("Görünüm") {
                    number("Kenar kalınlığı", "outline", range: 0...100)
                    number("Gölge", "shadow", range: 0...100)
                    Toggle("Opak kutu", isOn: Binding(get: { fields["borderstyle"] == "3" },
                                                    set: { fields["borderstyle"] = $0 ? "3" : "1" }))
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
            } else {
                Section("Dönüşüm") {
                    number("Ölçek X %", "scalex", range: 1...1000)
                    number("Ölçek Y %", "scaley", range: 1...1000)
                    number("Dönüş °", "angle", range: -360...360)
                    number("Harf aralığı", "spacing", range: -100...500)
                }
                Section {
                    Picker("Kodlama", selection: field("encoding")) {
                        ForEach(["0 ANSI", "1 Varsayılan", "2 Simge", "77 Mac", "128 Japonca", "129 Korece",
                                 "130 Johab", "134 Basitleştirilmiş Çince", "136 Geleneksel Çince",
                                 "161 Yunanca", "162 Türkçe", "163 Vietnamca", "177 İbranice", "178 Arapça",
                                 "186 Baltık", "204 Kiril", "222 Tayca", "238 Orta Avrupa", "255 OEM"], id: \.self) { value in
                            Text(value).tag(String(value.prefix { $0.isNumber }))
                        }
                    }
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
        let integer = key.hasPrefix("margin") || key == "fontsize"
        let value = Binding<Double>(
            get: { Double(fields[key] ?? "") ?? range.lowerBound },
            set: { input in
                guard input.isFinite else { return }
                let clamped = min(range.upperBound, max(range.lowerBound, input))
                fields[key] = String(format: "%g", integer ? clamped.rounded() : clamped)
            })
        return HStack {
            Text(title)
            Spacer()
            TextField(title, value: value, format: .number)
                .keyboardType(range.lowerBound < 0 ? .numbersAndPunctuation : .decimalPad)
                .multilineTextAlignment(.trailing).frame(width: 68).textFieldStyle(.roundedBorder)
            Stepper(title, value: value, in: range, step: integer ? 1 : 0.5).labelsHidden()
        }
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
