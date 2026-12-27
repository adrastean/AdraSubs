import SwiftUI

struct ColorCodeView: View {
    let initial: String
    let apply: (ASSColor) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @AppStorage("recentColors") private var recent = ""

    var body: some View {
        let color = ASSColor(input)
        NavigationStack {
            Form {
                Section {
                    TextField("#RRGGBB / #RRGGBBAA / &HAABBGGRR", text: $input)
                        .autocorrectionDisabled().textInputAutocapitalization(.characters)
                        .font(.body.monospaced())
                    if let color {
                        HStack {
                            RoundedRectangle(cornerRadius: 8).fill(swatch(color)).frame(width: 48, height: 48)
                            VStack(alignment: .leading) {
                                Text(color.hex)
                                Text(color.ass)
                            }.font(.callout.monospaced())
                            Spacer()
                            Menu {
                                Button(color.hex) { UIPasteboard.general.string = color.hex }
                                Button(color.ass) { UIPasteboard.general.string = color.ass }
                            } label: {
                                Image(systemName: "doc.on.doc").frame(width: 44, height: 44)
                            }.accessibilityLabel(ui("Rengi kopyala"))
                        }
                    } else if !input.isEmpty {
                        Text(ui("Geçersiz renk kodu")).foregroundStyle(.red)
                    }
                }
                if !recent.isEmpty {
                    Section(ui("Renk geçmişi")) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))]) {
                            ForEach(recent.components(separatedBy: ","), id: \.self) { code in
                                if let sample = ASSColor(code) {
                                    Button { input = code } label: {
                                        Circle().fill(swatch(sample)).overlay(Circle().stroke(.secondary))
                                            .frame(width: 40, height: 40)
                                    }.buttonStyle(.plain).accessibilityLabel(code)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(ui("Renk kodu")).navigationBarTitleDisplayMode(.inline)
            .onAppear { input = ASSColor(initial)?.hex ?? initial }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(ui("İptal")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ui("Uygula")) {
                        guard let color else { return }
                        let old = recent.components(separatedBy: ",").filter { !$0.isEmpty && $0 != color.hex }
                        recent = ([color.hex] + old).prefix(10).joined(separator: ",")
                        apply(color)
                        dismiss()
                    }.disabled(color == nil)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func swatch(_ color: ASSColor) -> Color {
        let value = color.value
        return Color(red: Double(value & 255) / 255, green: Double((value >> 8) & 255) / 255,
                     blue: Double((value >> 16) & 255) / 255, opacity: 1 - Double(value >> 24) / 255)
    }
}
