import SwiftUI
import UIKit

struct SubtitleEditor: View {
    @ObservedObject var model: PlayerViewModel
    @State private var confirmDelete = false
    @State private var shift = ""
    @State private var showShift = false
    @State private var showTiming = false
    @State private var showSelection = false
    @State private var showPaste = false
    @State private var showKaraoke = false
    @State private var selecting = false
    @State private var selected: Set<Int> = []
    @State private var showFind = false
    @State private var showTranslation = false
    @State private var confirmBatchDelete = false
    @State private var translationLines: [SubtitleLine] = []

    var body: some View {
        Group {
            if let line = Binding($model.draft) {
                ScrollView {
                    editor(line)
                }
                .scrollDismissesKeyboard(.interactively)
            } else {
                VStack(spacing: 0) {
                    HStack {
                        Text(selecting ? "\(selected.count) seçili" : "Satırlar · \(model.document.lines.count)")
                            .font(.subheadline.bold())
                        Spacer()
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
                        .disabled(selecting)
                    }
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(model.document.lines) { line in
                                row(line)
                            }
                        }
                    }
                }
            }
        }
        .tint(.mint)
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

    private func row(_ line: SubtitleLine) -> some View {
        let active = line.start <= model.currentTimeMs && model.currentTimeMs < line.end
        return Button {
            if selecting {
                if selected.contains(line.id) { selected.remove(line.id) }
                else { selected.insert(line.id) }
            } else { model.edit(line) }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    if selecting {
                        Image(systemName: selected.contains(line.id) ? "checkmark.circle.fill" : "circle")
                    }
                    Text("\(SubtitleLine.timestamp(line.start)) → \(SubtitleLine.timestamp(line.end))")
                        .monospacedDigit()
                    Spacer()
                    Text(line.style).lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(active ? Color.mint : Color.secondary)
                Text(line.text.isEmpty ? "Boş satır" : line.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(10)
            .background(active ? Color.mint.opacity(0.12) : Color.white.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private func editor(_ line: Binding<SubtitleLine>) -> some View {
        let item = line.wrappedValue
        let existing = model.document.lines.firstIndex { $0.id == item.id }
        let position = model.playhead
        return VStack(spacing: 8) {
            HStack {
                Button("İptal", action: model.cancelEdit)
                Spacer()
                if let existing {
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
                        if existing + 1 < model.document.lines.count {
                            Button("Sonrakiyle birleştir") {
                                let next = model.document.lines[existing + 1]
                                var merged = item
                                merged.start = min(item.start, next.start)
                                merged.end = max(item.end, next.end)
                                merged.text += "\\N" + next.text
                                model.apply([merged], removing: next)
                            }
                        }
                        Button("Sil", role: .destructive) { confirmDelete = true }
                    } label: {
                        Label("İşlemler", systemImage: "ellipsis.circle")
                    }
                }
                Button("Uygula") { model.apply([item]) }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(.black)
            }
            TextField("Altyazı metni", text: line.text, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            HStack {
                ForEach(["b", "i", "u", "s"], id: \.self) { tag in
                    Button {
                        line.wrappedValue.text = "{\\\(tag)1}" + line.wrappedValue.text + "{\\\(tag)0}"
                    } label: {
                        Image(systemName: ["b": "bold", "i": "italic", "u": "underline", "s": "strikethrough"][tag] ?? "textformat")
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                }
                Menu("Etiket") {
                    Button("Satır sonu") { line.wrappedValue.text += "\\N" }
                    Button("Solma") { line.wrappedValue.text = "{\\fad(300,300)}" + line.wrappedValue.text }
                    Button("Üstte") { line.wrappedValue.text = "{\\an8}" + line.wrappedValue.text }
                    Button("Ortada") { line.wrappedValue.text = "{\\an5}" + line.wrappedValue.text }
                }
            }
            timing("Başlangıç", line.start)
            timing("Bitiş", line.end)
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
            HStack {
                Menu(item.style) {
                    ForEach(model.document.styles, id: \.self) { style in
                        Button(style) { line.wrappedValue.style = style }
                    }
                }
                Spacer()
                Stepper("Katman \(item.layer)", value: line.layer, in: 0...Int(Int32.max))
                    .fixedSize()
            }
        }
        .font(.subheadline)
        .sheet(isPresented: $showKaraoke) { KaraokeEditor(model: model, line: line) }
        .confirmationDialog("Satır silinsin mi?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Sil", role: .destructive) { model.apply([]) }
        }
    }

    private func timing(_ label: String, _ time: Binding<Int64>) -> some View {
        HStack {
            Button { model.seek(to: time.wrappedValue) } label: {
                VStack(alignment: .leading) {
                    Text(label).font(.caption).foregroundStyle(.secondary)
                    Text(SubtitleLine.timestamp(time.wrappedValue)).monospacedDigit()
                }
            }
            Spacer()
            Stepper(label, value: time, in: 0...3_599_999_990, step: 10)
                .labelsHidden()
            Button("Şimdi") { time.wrappedValue = model.playhead }
                .buttonStyle(.bordered)
                .accessibilityLabel("\(label) zamanını oynatma konumuna ayarla")
        }
        .frame(minHeight: 44)
    }
}
