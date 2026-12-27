import SwiftUI

struct StylingAssistant: View {
    @ObservedObject var model: PlayerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var assignments: [Int: String] = [:]
    @State private var search = ""

    var body: some View {
        let lines = model.document.lines
        VStack {
            if lines.indices.contains(index) {
                let line = lines[index]
                HStack {
                    Button { index -= 1 } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    }.disabled(index == 0)
                    Spacer()
                    Text("\(index + 1) / \(lines.count)").monospacedDigit()
                    Spacer()
                    Button { model.playSelection(from: line.start, to: line.end) } label: {
                        Image(systemName: "play.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel(ui("Satırı dinle"))
                    Button { index += 1 } label: {
                        Image(systemName: "chevron.right").frame(width: 44, height: 44)
                    }.disabled(index + 1 >= lines.count)
                }.padding(.horizontal)
                Text(line.text).font(.headline).lineLimit(4).padding(.horizontal)
                List(model.document.styles.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) },
                     id: \.self) { style in
                    Button {
                        assignments[line.id] = style
                        if index + 1 < lines.count { index += 1 }
                    } label: {
                        HStack {
                            Text(style)
                            Spacer()
                            if (assignments[line.id] ?? line.style) == style { Image(systemName: "checkmark") }
                        }.frame(minHeight: 44)
                    }
                }
            }
        }
        .navigationTitle(ui("Stil yardımcısı")).navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: ui("Stil ara"))
        .onDisappear { model.pause() }
        .toolbar {
            Button(ui("Uygula")) {
                let script = model.document.editing(Set(assignments.keys)) { line in
                    var updated = line
                    updated.style = assignments[line.id] ?? line.style
                    return [updated]
                }
                model.commitEdit(script)
                dismiss()
            }.disabled(assignments.isEmpty)
        }
    }
}
