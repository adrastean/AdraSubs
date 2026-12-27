import SwiftUI

@main
struct SubForgeApp: App {
    init() { FontLibrary.registerAll() }
    @AppStorage("appearance") private var appearance = "system"
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
                .tint(.indigo)
                .buttonStyle(PressFeedback())
        }
    }
}

struct PressFeedback: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.tint)
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.65 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.94 : 1)
            .animation(reduced ? nil : .spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}
