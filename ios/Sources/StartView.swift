import SwiftUI

struct StartView: View {
    let resumeTitle: String
    let resume: () -> Void
    let create: () -> Void
    let subtitles: () -> Void
    let video: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "captions.bubble.fill").font(.system(size: 42)).foregroundStyle(.indigo)
                    Text("SubForge").font(.largeTitle.bold())
                    Text("Altyazı stüdyosu").foregroundStyle(.secondary)
                }.padding(.vertical, 24)
                Button(action: create) {
                    Label("Yeni altyazı", systemImage: "plus")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 42)
                }.buttonStyle(.borderedProminent)
                VStack(spacing: 0) {
                    action("Altyazı aç", "ASS veya SRT", "doc.text", subtitles)
                    Divider().padding(.leading, 62)
                    action("Video aç", "Videodan altyazı çıkar", "film", video)
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                Button(action: resume) {
                    Label(resumeTitle, systemImage: "arrow.right.circle").frame(maxWidth: .infinity, minHeight: 46)
                }
            }
            .padding(24).frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private func action(_ title: String, _ hint: String, _ icon: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 16) {
                Image(systemName: icon).font(.title2).frame(width: 30).foregroundStyle(.indigo)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(hint).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.padding(16).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
