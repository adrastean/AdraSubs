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
    @State private var showColor = false
    @State private var showComments = false
    @State private var showSpelling = false
    @State private var showAutomation = false
    @Environment(\.accessibilityReduceMotion) private var reduced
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
                        Text(selecting ? ui("\(selected.count) seçili", "\(selected.count) selected") : ui("Satırlar \(model.document.lines.count)", "Lines \(model.document.lines.count)"))
                            .font(.subheadline.bold())
                        Spacer(minLength: 0)
                        if selecting {
                            Button(ui("Bitti")) { selecting = false; selected.removeAll() }
                                .frame(minHeight: 44)
                        }
                        Menu {
                            Button(selecting ? ui("Seçimi bitir") : ui("Satır seç")) {
                                selecting.toggle()
                                selected.removeAll()
                            }
                            if selecting {
                                Button(ui("Tümünü seç")) { selected = Set(model.document.lines.map(\.id)) }
                                Button(ui("Seçimi tersine çevir", "Invert selection")) {
                                    selected = Set(model.document.lines.map(\.id)).subtracting(selected)
                                }
                            }
                            Button(ui("Koşula göre seç")) { showSelection = true }
                            Button(ui("Bu karedeki satırları seç", "Select lines on this frame")) {
                                let time = model.currentTimeMs
                                selected = Set(model.document.lines.filter { $0.start <= time && time < $0.end }.map(\.id))
                                selecting = !selected.isEmpty
                            }
                            Button(ui("Çakışanları seç", "Select overlaps")) {
                                selected = model.document.overlappingLines
                                selecting = !selected.isEmpty
                                if selected.isEmpty { model.statusMessage = ui("Çakışma yok", "No overlaps") }
                            }
                            Button(ui("Bul ve değiştir")) { showFind = true }
                            Button(ui("Yazım denetimi")) { showSpelling = true }
                            Button(ui("Otomasyon", "Automation")) { showAutomation = true }
                                .disabled(model.document.lines.isEmpty)
                            Menu(ui("Satırları sırala")) {
                                ForEach(["start", "end", "layer", "style", "name", "effect"], id: \.self) { key in
                                    let titles = ["start": "Başlangıç", "end": "Bitiş", "layer": "Katman",
                                                  "style": "Stil", "name": "Oyuncu", "effect": "Efekt"]
                                    Button(ui(titles[key] ?? key)) {
                                        model.commitEdit(model.document.sortedLines(by: key, selection: selected))
                                    }
                                }
                            }
                            if !model.document.comments.isEmpty {
                                Button(ui("Yorumlar")) { showComments = true }
                            }
                            Button(ui("Çeviri yardımcısı")) {
                                translationLines = model.document.lines.filter { selected.isEmpty || selected.contains($0.id) }
                                showTranslation = true
                            }
                            Button(ui("Zamanı kaydır")) { showShift = true }
                            Button(ui("Zamanlama düzelt")) { showTiming = true }
                            if !selected.isEmpty {
                                Menu(ui("Satırları taşı", "Move lines")) {
                                    Button(ui("Yukarı", "Up")) { model.commitEdit(model.document.moving(selected, down: false)) }
                                    Button(ui("Aşağı", "Down")) { model.commitEdit(model.document.moving(selected, down: true)) }
                                }
                                if selected.count > 1 { multiLineTools }
                                Button(ui("Satırları kopyala")) {
                                    UIPasteboard.general.string = model.document.copiedRows(selected)
                                    model.statusMessage = ui("\(selected.count) satır kopyalandı", "\(selected.count) lines copied")
                                }
                                Button(ui("Üzerine yapıştır")) { showPaste = true }
                                Menu(ui("Stil uygula")) {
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
                                Button(ui("Çoğalt")) { batch { [$0, $0] } }
                                Button(ui("Yoruma dönüştür")) { model.commitEdit(model.document.commenting(selected)) }
                                Button(ui("Sil"), role: .destructive) { confirmBatchDelete = true }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                        }
                        .disabled(model.document.lines.isEmpty && model.document.comments.isEmpty)
                        .accessibilityLabel(ui("Satır araçları"))
                        if !selecting {
                            Button(action: model.undo) {
                                Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44)
                            }
                            .accessibilityLabel(ui("Geri al"))
                            .disabled(!model.canUndo)
                            Button(action: model.redo) {
                                Image(systemName: "arrow.uturn.forward").frame(width: 44, height: 44)
                            }
                            .accessibilityLabel(ui("Yinele"))
                            .disabled(!model.canRedo)
                            Button(action: model.addLine) {
                                Label(ui("Ekle"), systemImage: "plus").frame(minHeight: 44)
                            }
                        }
                    }
                    if model.document.lines.isEmpty {
                        Spacer()
                        Button(ui("İlk satırı ekle"), action: model.addLine).buttonStyle(.bordered)
                        Spacer()
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    ForEach(model.document.lines.indices, id: \.self) { index in
                                        let line = model.document.lines[index]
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
        .animation(reduced ? nil : .easeInOut(duration: 0.2), value: selecting)
        .animation(reduced ? nil : .easeOut(duration: 0.16), value: selected)
        .onChange(of: model.document.script) { _ in
            selected.removeAll()
            selecting = false
        }
        .sheet(isPresented: $showFind) { TextTools(model: model, selection: selected) }
        .sheet(isPresented: $showAutomation) { AutomationView(model: model, selection: selected) }
        .sheet(isPresented: $showComments) { CommentsView(model: model) }
        .sheet(isPresented: $showSpelling) { SpellChecker(model: model, selection: selected) }
        .sheet(isPresented: $showTiming) { TimingEditor(model: model, selection: selected) }
        .sheet(isPresented: $showSelection) {
            LineSelection(document: model.document, selection: $selected)
        }
        .onChange(of: selected) { if !$0.isEmpty { selecting = true } }
        .sheet(isPresented: $showPaste) { PasteOver(model: model, selection: selected) }
        .sheet(isPresented: $showTranslation) { TranslationEditor(model: model, lines: translationLines) }
        .confirmationDialog(ui("\(selected.count) satır silinsin mi?", "Delete \(selected.count) lines?"), isPresented: $confirmBatchDelete,
                            titleVisibility: .visible) {
            Button(ui("Sil"), role: .destructive) { batch { _ in [] } }
        }
        .alert(selected.isEmpty ? ui("Tüm satırları kaydır") : ui("Seçili satırları kaydır"), isPresented: $showShift) {
            TextField(ui("Milisaniye"), text: $shift).keyboardType(.numbersAndPunctuation)
            Button(ui("İptal"), role: .cancel) {}
            Button(ui("Kaydır")) {
                guard let value = Int64(shift), (-3_599_999_990...3_599_999_990).contains(value),
                      value % 10 == 0 else {
                    model.editError = ui("10 ms’nin katı bir değer girin.")
                    return
                }
                model.shiftAll(by: value, selection: selected)
            }
        } message: {
            Text(ui("Milisaniye cinsinden ileri veya geri kaydırın. Örnek −500 veya 1200."))
        }
    }

    @ViewBuilder private var multiLineTools: some View {
        Menu(ui("Birleştir", "Join lines")) {
            Button(ui("Metinleri birleştir", "Concatenate")) {
                model.commitEdit(model.document.joined(selected, mode: .concatenate))
            }
            Button(ui("İlk metni koru", "Keep first text")) {
                model.commitEdit(model.document.joined(selected, mode: .keepFirst))
            }
            Button(ui("Karaoke olarak birleştir", "Join as karaoke")) {
                model.commitEdit(model.document.joined(selected, mode: .karaoke))
            }
        }
        Menu(ui("Zamanları bitiştir", "Make times continuous")) {
            Button(ui("Başlangıçları değiştir", "Change starts")) { makeContinuous(true) }
            Button(ui("Bitişleri değiştir", "Change ends")) { makeContinuous(false) }
        }
        if selected.count == 2 {
            Button(ui("Yer değiştir", "Swap lines")) {
                let pair = model.document.lines.filter { selected.contains($0.id) }
                guard pair.count == 2 else { return }
                batch { [$0.id == pair[0].id ? pair[1] : pair[0]] }
            }
        }
    }

    private func makeContinuous(_ adjustStarts: Bool) {
        if let script = model.document.continuous(selected, adjustStarts: adjustStarts) {
            model.commitEdit(script)
        } else {
            model.editError = ui("Satırların zaman sırasını kontrol edin.", "Check the line order and times.")
        }
    }

    private func batch(_ transform: (SubtitleLine) -> [SubtitleLine]) {
        model.commitEdit(model.document.editing(selected, transform: transform))
    }

    private func row(_ line: SubtitleLine, number: Int) -> some View {
        let active = model.activeLines.contains(line.id)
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
                    Text(clean.isEmpty ? (line.text.isEmpty ? ui("Boş satır") : line.text) : clean)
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
        return VStack(spacing: 8) {
            HStack {
                Text(existing.map { ui("Satır \($0 + 1)", "Line \($0 + 1)") } ?? ui("Yeni satır")).font(.headline)
                Spacer()
                Menu {
                    if model.document.styleFields(item.style) != nil {
                        Button(ui("Ortak stili düzenle")) { showStyle = true }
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
                        Button(ui("Çoğalt")) { model.apply([item, item]) }
                        Button(ui("Sonrasına çoğalt", "Duplicate and shift")) {
                            var copy = item
                            copy.start = item.end
                            copy.end = item.end + (item.end - item.start)
                            model.apply([item, copy])
                        }.disabled(!item.isValid || item.end * 2 - item.start >= 3_600_000_000)
                        Button(ui("Yoruma dönüştür")) {
                            let updated = SubtitleDocument(model.document.scriptReplacing(item, with: [item]))
                            model.commitEdit(updated.commenting([item.id]))
                        }.disabled(!item.isValid)
                        Button(ui("Oynatma konumunda böl")) {
                            let position = model.playhead
                            guard position > item.start && position < item.end else { return }
                            var first = item
                            var second = item
                            first.end = position
                            second.start = position
                            model.apply([first, second])
                        }
                        if let next = nextLine {
                            Button(ui("Sonrakiyle birleştir")) {
                                var merged = item
                                merged.start = min(item.start, next.start)
                                merged.end = max(item.end, next.end)
                                merged.text += "\\N" + next.text
                                model.apply([merged], removing: next)
                            }
                        }
                        Button(ui("Sil"), role: .destructive) { confirmDelete = true }
                    } label: {
                        Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(ui("Satır işlemleri"))
                }
                if typing {
                    Button { typing = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(ui("Klavyeyi kapat"))
                }
            }
            TextField(ui("Altyazı metni"), text: line.text, axis: .vertical)
                .lineLimit(2...5)
                .font(.body)
                .focused($typing)
                .padding(12)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).stroke(typing ? Color.indigo : Color(uiColor: .separator)) }
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            HStack(spacing: 4) {
                formatButton("b", "bold", ui("Kalın"), line)
                formatButton("i", "italic", ui("İtalik"), line)
                formatButton("u", "underline", ui("Altı çizili"), line)
                formatButton("s", "strikethrough", ui("Üstü çizili"), line)
                Menu(ui("Etiket")) {
                    Button(ui("Renk kodu")) { showColor = true }
                    Button(ui("Satır sonu")) { line.wrappedValue.text += "\\N" }
                    Button(ui("Etiketleri temizle")) {
                        line.wrappedValue.text = ASSOverrides.blocks(item.text).filter { !$0.1 }.map { $0.0 }.joined()
                    }
                    Button(ui("Solma")) { line.wrappedValue.text = "{\\fad(300,300)}" + line.wrappedValue.text }
                    Button(ui("Üstte")) { line.wrappedValue.text = "{\\an8}" + line.wrappedValue.text }
                    Button(ui("Ortada")) { line.wrappedValue.text = "{\\an5}" + line.wrappedValue.text }
                }
            }
            VStack(spacing: 4) {
                LineTiming(title: ui("Başlangıç"), time: line.start, playhead: { model.playhead }, seek: model.seek)
                Divider()
                LineTiming(title: ui("Bitiş"), time: line.end, playhead: { model.playhead }, seek: model.seek)
            }
            .padding(8)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            if item.end <= item.start {
                Text(ui("Bitiş, başlangıçtan sonra olmalı.")).foregroundStyle(.red)
            } else {
                let length = ASSOverrides.spellText(item.text).filter { !$0.isWhitespace }.count
                let speed = Double(length) * 1000 / Double(item.end - item.start)
                let rate = String(format: "%.1f", speed)
                Text(ui("Süre  \(SubtitleLine.timestamp(item.end - item.start)) · \(rate) karakter/sn", "Duration  \(SubtitleLine.timestamp(item.end - item.start)) · \(rate) CPS"))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack {
                Button { model.stepFrame(-1) } label: { Image(systemName: "backward.frame.fill") }
                    .disabled(!model.hasVideo)
                    .accessibilityLabel(ui("Önceki kare"))
                Button { model.stepFrame(1) } label: { Image(systemName: "forward.frame.fill") }
                    .disabled(!model.hasVideo)
                    .accessibilityLabel(ui("Sonraki kare"))
                Spacer()
                Button(action: model.toggleLoop) {
                    Label(model.looping ? ui("Durdur") : ui("Döngü"), systemImage: "repeat")
                }
                .disabled(!item.isValid || item.start >= model.durationMs)
                Button("Karaoke") { showKaraoke = true }.disabled(!item.isValid)
            }
            .frame(minHeight: 44)
            if let url = model.videoURL {
                AudioTimeline(model: model, line: line, url: url)
            }
            Stepper(ui("Katman \(item.layer)", "Layer \(item.layer)"), value: line.layer, in: 0...Int(Int32.max))
            DisclosureGroup(ui("Oyuncu, efekt ve kenar boşlukları")) {
                extraField(ui("Oyuncu"), "name", line)
                extraField(ui("Efekt"), "effect", line)
                extraField(ui("Sol"), "marginl", line)
                extraField(ui("Sağ"), "marginr", line)
                extraField(ui("Dikey"), "marginv", line)
            }
        }
        .font(.subheadline)
        .sheet(isPresented: $showKaraoke) { KaraokeEditor(model: model, line: line) }
        .sheet(isPresented: $showColor) {
            ColorCodeView(initial: model.document.styleFields(item.style)?["primarycolour"] ?? "#FFFFFF") {
                line.wrappedValue.text = $0.applying(to: line.wrappedValue.text)
            }
        }
        .sheet(isPresented: $showStyle) {
            if let fields = model.document.styleFields(item.style) {
                NavigationStack {
                    StyleEditor(model: model, original: item.style, fields: fields)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(ui("İptal")) { showStyle = false }
                            }
                        }
                }
            }
        }
        .confirmationDialog(ui("Satır silinsin mi?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(ui("Sil"), role: .destructive) { model.apply([]) }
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
        .animation(reduced ? nil : .easeInOut(duration: 0.16), value: state)
        .accessibilityValue(state == .on ? ui("Açık", "On") : state == .mixed ? ui("Kısmen") : ui("Kapalı"))
    }
}
