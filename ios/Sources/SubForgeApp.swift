import SwiftUI

@main
struct SubForgeApp: App {
    init() { FontLibrary.registerAll() }
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("interfaceLanguage") private var language = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some Scene {
        WindowGroup {
            Group {
                if language.isEmpty {
                    VStack(spacing: 24) {
                        Image(systemName: "captions.bubble.fill").font(.system(size: 52)).foregroundStyle(.indigo)
                        Text("SubForge").font(.largeTitle.bold())
                        Text("Dil seçin · Choose your language").foregroundStyle(.secondary)
                        ForEach(["tr", "en"], id: \.self) { code in
                            Button { language = code } label: {
                                Text(code == "tr" ? "Türkçe" : "English")
                                    .font(.headline).frame(maxWidth: 320, minHeight: 54)
                                    .background(Color.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                            }
                        }
                    }.padding(24)
                } else {
                    ContentView()
                        .environment(\.locale, Locale(identifier: language))
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .trailing)))
                }
            }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: language)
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
            .scaleEffect(configuration.isPressed && !reduced ? 0.96 : 1)
            .animation(reduced ? nil : .spring(response: 0.26, dampingFraction: 0.8), value: configuration.isPressed)
    }
}
