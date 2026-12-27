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
        }
    }
}
