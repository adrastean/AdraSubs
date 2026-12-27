import SwiftUI

struct LineTiming: View {
    let title: String
    @Binding var time: Int64
    let playhead: Int64
    let seek: (Int64) -> Void
    @State private var entering = false
    @State private var input = ""
    @State private var invalid = false

    var body: some View {
        HStack(spacing: 2) {
            Button { seek(time) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption.weight(.semibold))
                    Label("Git", systemImage: "playhead").font(.caption2)
                }
                .frame(minWidth: 58, minHeight: 44, alignment: .leading)
            }
            Spacer(minLength: 0)
            nudge(-1)
            Button {
                input = ""
                entering = true
            } label: {
                Text(SubtitleLine.timestamp(time))
                    .font(.body.monospacedDigit().weight(.medium))
                    .lineLimit(1).minimumScaleFactor(0.72)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityLabel("\(title) saniyesini gir")
            .accessibilityValue(SubtitleLine.timestamp(time))
            nudge(1)
            Button("Şimdi") { time = playhead }
                .frame(minWidth: 46, minHeight: 44)
                .accessibilityLabel("\(title) zamanını oynatma konumuna ayarla")
        }
        .alert("\(title) (saniye)", isPresented: $entering) {
            TextField(String(format: "%.2f", Double(time) / 1000), text: $input)
                .keyboardType(.decimalPad)
            Button("İptal", role: .cancel) {}
            Button("Tamam") {
                if let value = SubtitleLine.enteredSeconds(input) {
                    time = value
                    invalid = false
                } else { invalid = true }
            }
        }
        .onChange(of: time) { _ in invalid = false }
        if invalid {
            Text("Saniyeyi 12,50 gibi girin.").font(.caption).foregroundStyle(.red)
        }
    }

    private func nudge(_ direction: Int64) -> some View {
        NudgeButton(direction: direction, title: title) { step in
            time = min(3_599_999_990, max(0, time + direction * step))
        }
    }
}

private struct NudgeButton: View {
    let direction: Int64
    let title: String
    let adjust: (Int64) -> Void
    @GestureState private var pressing = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Image(systemName: direction > 0 ? "plus" : "minus")
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.indigo)
            .frame(width: 44, height: 44)
            .background(Color.indigo.opacity(pressing ? 0.2 : 0), in: Circle())
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($pressing) { _, held, _ in
                held = true
            })
            .task(id: pressing && phase == .active) {
                guard pressing, phase == .active else { return }
                adjust(10)
                do {
                    try await Task.sleep(nanoseconds: 400_000_000)
                    var ticks = 0
                    while !Task.isCancelled {
                        adjust(ticks < 8 ? 10 : ticks < 24 ? 100 : 500)
                        ticks += 1
                        try await Task.sleep(nanoseconds: 90_000_000)
                    }
                } catch { return }
            }
            .accessibilityLabel(title + (direction > 0 ? " artır" : " azalt"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { adjust(10) }
    }
}
