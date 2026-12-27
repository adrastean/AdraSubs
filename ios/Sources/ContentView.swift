import SwiftUI

struct ContentView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("SubForge")
                    .font(.largeTitle.bold())

                Text("Aşama 1: CI & UniFFI Doğrulaması")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 12)

                card("Rust çekirdeği", value: engineGreeting(), icon: "cpu")
                card("Sürüm", value: engineVersion(), icon: "number")
            }
            .padding(24)
        }
        .background(Color.black.ignoresSafeArea())
    }

    private func card(_ title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(.mint)

            Text(value)
                .font(.body.monospaced())
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 18))
    }
}
