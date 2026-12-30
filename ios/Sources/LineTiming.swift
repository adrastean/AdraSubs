import SwiftUI

struct LineTiming: View {
    let title: String
    @Binding var time: Int64
    let playhead: () -> Int64
    let seek: (Int64) -> Void
    @State private var entering = false
    @State private var input = ""
    @State private var invalid = false

    var body: some View {
        HStack(spacing: 2) {
            Button { seek(time) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption.weight(.semibold))
                    Label(ui("Git"), systemImage: "playhead").font(.caption2)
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
            .accessibilityLabel(ui("\(title) saniyesini gir", "Enter \(title) in seconds"))
            .accessibilityValue(SubtitleLine.timestamp(time))
            nudge(1)
            Button(ui("Şimdi")) { time = playhead() }
                .frame(minWidth: 46, minHeight: 44)
                .accessibilityLabel(ui("\(title) zamanını oynatma konumuna ayarla", "Set \(title) to playhead"))
        }
        .alert(ui("\(title) (saniye)", "\(title) (seconds)"), isPresented: $entering) {
            TextField(String(format: "%.2f", Double(time) / 1000), text: $input)
                .keyboardType(.decimalPad)
            Button(ui("İptal"), role: .cancel) {}
            Button(ui("Tamam")) {
                if let value = SubtitleLine.enteredSeconds(input) {
                    time = value
                    invalid = false
                } else { invalid = true }
            }
        }
        .onChange(of: time) { _ in invalid = false }
        if invalid {
            Text(ui("Saniyeyi 12,50 gibi girin.")).font(.caption).foregroundStyle(.red)
        }
    }

    private func nudge(_ direction: Int64) -> some View {
        NudgeButton(direction: direction, title: title) { step in
            time = min(3_599_999_990, max(0, time + direction * step))
        }
        .frame(width: 46, height: 48)
    }
}

// Use the button's primary action for short taps, independent of SwiftUI task scheduling.
struct NudgeButton: UIViewRepresentable {
    let direction: Int64
    let title: String
    let adjust: (Int64) -> Void

    func makeUIView(context: Context) -> RepeatButton {
        let button = RepeatButton(type: .system)
        button.configuration = .tinted()
        button.configuration?.cornerStyle = .medium
        button.configuration?.contentInsets = .zero
        button.addTarget(button, action: #selector(RepeatButton.startHold), for: [.touchDown, .touchDragEnter])
        button.addTarget(button, action: #selector(RepeatButton.stopHold),
                         for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        button.addTarget(button, action: #selector(RepeatButton.tap), for: .primaryActionTriggered)
        return button
    }

    func updateUIView(_ button: RepeatButton, context: Context) {
        button.adjust = adjust
        button.configuration?.image = UIImage(systemName: direction > 0 ? "plus" : "minus")
        button.accessibilityLabel = title + (direction > 0 ? ui(" artır") : ui(" azalt"))
    }

    static func dismantleUIView(_ button: RepeatButton, coordinator: ()) {
        button.stopHold()
    }

    final class RepeatButton: UIButton {
        override var isHighlighted: Bool {
            didSet {
                guard !UIAccessibility.isReduceMotionEnabled else { return }
                UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.92, y: 0.92) : .identity
                }
            }
        }
        var adjust: (Int64) -> Void = { _ in }
        private var repetition: Task<Void, Never>?
        private var repeated = false

        @objc func tap() {
            if !repeated { adjust(10) }
            repeated = false
        }

        @objc func stopHold() {
            repetition?.cancel()
            repetition = nil
        }

        @objc func startHold() {
            stopHold()
            repeated = false
            repetition = Task { [weak self] in
                do {
                    try await Task.sleep(nanoseconds: 350_000_000)
                    var ticks = 0
                    while !Task.isCancelled, let self, self.isTracking, self.window != nil,
                          UIApplication.shared.applicationState == .active {
                        self.repeated = true
                        self.adjust(ticks < 8 ? 10 : ticks < 24 ? 100 : 500)
                        ticks += 1
                        try await Task.sleep(nanoseconds: 90_000_000)
                    }
                } catch { return }
            }
        }
    }
}
