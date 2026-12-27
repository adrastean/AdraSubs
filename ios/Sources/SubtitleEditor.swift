import SwiftUI
import UIKit

struct SubtitleEditor: View {
    @ObservedObject var model: PlayerViewModel
    @State private var lastRow: Int?
    @FocusState private var typing: Bool
    @State private var confirmDelete = false
    @State private var shift = ""
    @State private var showShift = false
    @State private var showTiming = false
    @State private var showSelection = false
    @State private var showPaste = false
    @State private var showKaraoke = false
    @State private var showStyle = false
    @State private var selecting = false
    @State private var selected: Set<Int> = []
    @State private var showFind = false
    @State private var showTranslation = false
    @State private var confirmBatchDelete = false
    @State private var translationLines: [SubtitleLine] = []

    var body: some View {
        Group {
            if let line = model.draftBinding {
                ScrollView {
                    editor(line)
                }
                .scrollDismissesKeyboard(.interactively)
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 2) {
                        Text(selecting ? "\(selected.count) seçili" : "Satırlar \(model.document.lines.count)")
                            .font(.subheadline.bold())
                        Spacer(minLength: 0)
                        if selecting {
                            Button("Bitti") { selecting = false; selected.removeAll() }
                                .frame(minHeight: 44)
                        }
                        Menu {
                            Button(selecting ? "Seçimi bitir" : "Satır seç") {
                                selecting.toggle()
                                selected.removeAll()
                            }
                            if selecting {
                                Button("Tümünü seç") { selected = Set(model.document.lines.map(\.id)) }
                            }
                            Button("Koşula göre seç") { showSelection = true }
                            Button("Bul ve değiştir") { showFind = true }
                            Button("Çeviri yardımcısı") {
                                translationLines = model.document.lines.filter { selected.isEmpty || selected.contains($0.id) }
                                showTranslation = true
                            }
                            Button("Zamanı kaydır") { showShift = true }
                            Button("Zamanlama düzelt") { showTiming = true }
                            if !selected.isEmpty {
                                Button("Satırları kopyala") {
                                    UIPasteboard.general.string = model.document.copiedRows(selected)
                                    model.statusMessage = "\(selected.count) satır kopyalandı"
                                }
                                Button("Üzerine yapıştır") { showPaste = true }
                                Menu("Stil uygula") {
                                    ForEach(model.document.styles, id: \.self) { style in
                                        Button(style) {
                                            batch { line in
                                                var changed = line
                                                changed.style = style
                                                return [changed]
                                            }
                                        }
                                    }
                                }
                                Button("Çoğalt") { batch { [$0, $0] } }
                                Button("Sil", role: .destructive) { confirmBatchDelete = true }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                        }
                        .disabled(model.document.lines.isEmpty)
                        .accessibilityLabel("Satır araçları")
                        if !selecting {
                            Button(action: model.undo) {
                                Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("Geri al")
                            .disabled(!model.canUndo)
                            Button(action: model.redo) {
                                Image(systemName: "arrow.uturn.forward").frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("Yinele")
                            .disabled(!model.canRedo)
                            Button(action: model.addLine) {
                                Label("Ekle", systemImage: "plus").frame(minHeight: 44)
                            }
                        }
                    }
                    if model.document.lines.isEmpty {
                        Spacer()
                        Button("İlk satırı ekle", action: model.addLine).buttonStyle(.bordered)
                        Spacer()
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(model.document.lines.enumerated()), id: \.element.id) { index, line in
                                        row(line, number: index + 1).id(line.id)
                                        Divider()
                                    }
                                }
                                .background(Color(uiColor: .secondarySystemGroupedBackground))
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .onAppear {
                                if let lastRow { proxy.scrollTo(lastRow, anchor: .center) }
                            }
                        }
                    }
                }
            }
        }
        .onChange(of: model.document.script) { _ in
            selected.removeAll()
            selecting = false
        }
        .sheet(isPresented: $showFind) { TextTools(model: model, selection: selected) }
        .sheet(isPresented: $showTiming) { TimingEditor(model: model, selection: selected) }
        .sheet(isPresented: $showSelection) {
            LineSelection(document: model.document, selection: $selected)
        }
        .onChange(of: selected) { if !$0.isEmpty { selecting = true } }
        .sheet(isPresented: $showPaste) { PasteOver(model: model, selection: selected) }
        .sheet(isPresented: $showTranslation) { TranslationEditor(model: model, lines: translationLines) }
        .confirmationDialog("\(selected.count) satır silinsin mi?", isPresented: $confirmBatchDelete,
                            titleVisibility: .visible) {
            Button("Sil", role: .destructive) { batch { _ in [] } }
        }
        .alert(selected.isEmpty ? "Tüm satırları kaydır" : "Seçili satırları kaydır", isPresented: $showShift) {
            TextField("Milisaniye", text: $shift).keyboardType(.numbersAndPunctuation)
            Button("İptal", role: .cancel) {}
            Button("Kaydır") {
                guard let value = Int64(shift), (-3_599_999_990...3_599_999_990).contains(value),
                      value % 10 == 0 else {
                    model.editError = "10 ms’nin katı bir değer girin."
                    return
                }
                model.shiftAll(by: value, selection: selected)
            }
        } message: {
            Text("Milisaniye cinsinden ileri veya geri kaydırın. Örnek −500 veya 1200.")
        }
    }

    private func batch(_ transform: (SubtitleLine) -> [SubtitleLine]) {
        model.commitEdit(model.document.editing(selected, transform: transform))
    }

    private func row(_ line: SubtitleLine, number: Int) -> some View {
        let active = line.start <= model.currentTimeMs && model.currentTimeMs < line.end
        return Button {
            if selecting {
                if selected.contains(line.id) { selected.remove(line.id) }
                else { selected.insert(line.id) }
            } else {
                lastRow = line.id
                model.edit(line)
            }
        } label: {
            HStack(spacing: 10) {
                Group {
                    if selecting {
                        Image(systemName: selected.contains(line.id) ? "checkmark.circle.fill" : "circle")
                    } else {
                        Text("\(number)").font(.caption.monospacedDigit().bold())
                    }
                }
                .frame(minWidth: 26)
                .foregroundStyle(active || selecting ? Color.indigo : Color.secondary)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("\(SubtitleLine.timestamp(line.start)) → \(SubtitleLine.timestamp(line.end))")
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
                        Spacer(minLength: 0)
                        Text(line.style).lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(active ? Color.indigo : Color.secondary)
                    let clean = ASSOverrides.blocks(line.text).filter { !$0.1 }.map { $0.0 }.joined()
                        .replacingOccurrences(of: "\\N", with: " ↵ ")
                    Text(clean.isEmpty ? (line.text.isEmpty ? "Boş satır" : line.text) : clean)
                        .font(.callout).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            .padding(10)
            .background(Color.indigo.opacity(active || selected.contains(line.id) ? 0.12 : 0))
            .overlay(alignment: .leading) {
                if active { Rectangle().fill(Color.indigo).frame(width: 3) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func editor(_ line: Binding<SubtitleLine>) -> some View {
        let item = line.wrappedValue
        let existing = model.document.lines.firstIndex { $0.id == item.id }
        let position = model.playhead
        return VStack(spacing: 8) {
            HStack {
                Text(existing.map { "Satır \($0 + 1)" } ?? "Yeni satır").font(.headline)
                Spacer()
                Menu {
                    if model.document.styleFields(item.style) != nil {
                        Button("Ortak stili düzenle") { showStyle = true }
                        Divider()
                    }
                    ForEach(model.document.styles, id: \.self) { style in
                        Button(style) { line.wrappedValue.style = style }
                    }
                } label: {
                    Label(item.style, systemImage: "paintbrush").lineLimit(1)
                }
                if let existing {
                    let nextLine = model.document.lines.dropFirst(existing + 1).first
                    Menu {
                        Button("Çoğalt") { model.apply([item, item]) }
                        Button("Oynatma konumunda böl") {
                            var first = item
                            var second = item
                            first.end = position
                            second.start = position
                            model.apply([first, second])
                        }
                        .disabled(position <= item.start || position >= item.end)
                        if let next = nextLine {
                            Button("Sonrakiyle birleştir") {
                                var merged = item
                                merged.start = min(item.start, next.start)
                                merged.end = max(item.end, next.end)
                                merged.text += "\\N" + next.text
                                model.apply([merged], removing: next)
                            }
                        }
                        Button("Sil", role: .destructive) { confirmDelete = true }
                    } label: {
                        Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Satır işlemleri")
                }
                if typing {
                    Button { typing = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Klavyeyi kapat")
                }
            }
            TextField("Altyazı metni", text: line.text, axis: .vertical)
                .lineLimit(2...5)
                .font(.body)
                .focused($typing)
                .padding(12)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).stroke(typing ? Color.indigo : Color(uiColor: .separator)) }
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            HStack(spacing: 4) {
                formatButton("b", "bold", "Kalın", line)
                formatButton("i", "italic", "İtalik", line)
                formatButton("u", "underline", "Altı çizili", line)
                formatButton("s", "strikethrough", "Üstü çizili", line)
                Menu("Etiket") {
                    Button("Satır sonu") { line.wrappedValue.text += "\\N" }
                    Button("Solma") { line.wrappedValue.text = "{\\fad(300,300)}" + line.wrappedValue.text }
                    Button("Üstte") { line.wrappedValue.text = "{\\an8}" + line.wrappedValue.text }
                    Button("Ortada") { line.wrappedValue.text = "{\\an5}" + line.wrappedValue.text }
                }
            }
            VStack(spacing: 4) {
                LineTiming(title: "Başlangıç", time: line.start, playhead: model.playhead, seek: model.seek)
                Divider()
                LineTiming(title: "Bitiş", time: line.end, playhead: model.playhead, seek: model.seek)
            }
            .padding(8)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            if item.end <= item.start {
                Text("Bitiş, başlangıçtan sonra olmalı.").foregroundStyle(.red)
            } else {
                Text("Süre  \(SubtitleLine.timestamp(item.end - item.start))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack {
                Button { model.stepFrame(-1) } label: { Image(systemName: "backward.frame.fill") }
                    .disabled(!model.hasVideo)
                    .accessibilityLabel("Önceki kare")
                Button { model.stepFrame(1) } label: { Image(systemName: "forward.frame.fill") }
                    .disabled(!model.hasVideo)
                    .accessibilityLabel("Sonraki kare")
                Spacer()
                Button(action: model.toggleLoop) {
                    Label(model.looping ? "Durdur" : "Döngü", systemImage: "repeat")
                }
                .disabled(!item.isValid || item.start >= model.durationMs)
                Button("Karaoke") { showKaraoke = true }.disabled(!item.isValid)
            }
            .frame(minHeight: 44)
            if let url = model.videoURL {
                AudioTimeline(model: model, line: line, url: url)
            }
            Stepper("Katman \(item.layer)", value: line.layer, in: 0...Int(Int32.max))
            DisclosureGroup("Oyuncu, efekt ve kenar boşlukları") {
                extraField("Oyuncu", "name", line)
                extraField("Efekt", "effect", line)
                extraField("Sol", "marginl", line)
                extraField("Sağ", "marginr", line)
                extraField("Dikey", "marginv", line)
            }
        }
        .font(.subheadline)
        .sheet(isPresented: $showKaraoke) { KaraokeEditor(model: model, line: line) }
        .sheet(isPresented: $showStyle) {
            if let fields = model.document.styleFields(item.style) {
                NavigationStack {
                    StyleEditor(model: model, original: item.style, fields: fields)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("İptal") { showStyle = false }
                            }
                        }
                }
            }
        }
        .confirmationDialog("Satır silinsin mi?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Sil", role: .destructive) { model.apply([]) }
        }
    }

    private func extraField(_ title: String, _ key: String, _ line: Binding<SubtitleLine>) -> some View {
        let margin = key.hasPrefix("margin")
        return LabeledContent(title) {
            TextField(title, text: Binding(get: {
                model.document.field(key, in: line.wrappedValue) ?? ""
            }, set: { value in
                if margin && (value.count > 4 || !value.allSatisfy(\.isNumber)) { return }
                model.document.updateField(key, value: value, line: &line.wrappedValue)
            }))
            .multilineTextAlignment(.trailing)
            .keyboardType(margin ? .numberPad : .default)
            .textFieldStyle(.roundedBorder)
        }
    }

    private func formatButton(_ tag: String, _ icon: String, _ label: String,
                              _ line: Binding<SubtitleLine>) -> some View {
        let state = model.document.formatState(tag, line: line.wrappedValue)
        return Button {
            line.wrappedValue.text = model.document.toggling(tag, line: line.wrappedValue)
        } label: {
            Image(systemName: icon)
                .font(.body)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(state == .on ? Color.white : Color.primary)
                .background(state == .on ? Color.indigo : Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 9))
                .overlay(alignment: .topTrailing) {
                    if state != .off {
                        Image(systemName: state == .on ? "checkmark" : "minus")
                            .font(.caption2.bold()).padding(4)
                            .foregroundStyle(state == .on ? Color.white : Color.indigo)
                    }
                }
        }
        .accessibilityLabel(label)
        .accessibilityValue(state == .on ? "Açık" : state == .mixed ? "Kısmen" : "Kapalı")
    }
}
