import SwiftUI

struct StartView: View {
    @AppStorage("interfaceLanguage") private var language = ""
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var visible = false
    let resumeTitle: String
    let resume: () -> Void
    let create: () -> Void
    let subtitles: () -> Void
    let video: () -> Void
    let storage: String
    let library: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image("AdraLogo.jpg").resizable().scaledToFill().frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                        Spacer()
                        Menu {
                            Picker(ui("Dil"), selection: $language) {
                                Text("Türkçe").tag("tr")
                                Text("English").tag("en")
                            }
                        } label: {
                            Label(language.uppercased(), systemImage: "globe").frame(minHeight: 44)
                        }.accessibilityLabel(ui("Dil"))
                    }
                    Text("AdraSubs").font(.largeTitle.bold())
                    Text(ui("Altyazı stüdyosu")).foregroundStyle(.secondary)
                }.padding(.vertical, 24)
                Button(action: create) {
                    Label(ui("Yeni altyazı"), systemImage: "plus")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 42)
                }.buttonStyle(.borderedProminent)
                VStack(spacing: 0) {
                    action(ui("Altyazı aç"), ui("ASS veya SRT"), "doc.text", subtitles)
                    Divider().padding(.leading, 62)
                    action(ui("Video aç"), ui("Videodan altyazı çıkar"), "film", video)
                    Divider().padding(.leading, 62)
                    action(ui("AdraSubs videolarınız", "Your AdraSubs videos"),
                           ui("\(storage) yer kaplıyor · Yönet", "\(storage) used · Manage"), "internaldrive", library)
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                Button(action: resume) {
                    Label(resumeTitle, systemImage: "arrow.right.circle").frame(maxWidth: .infinity, minHeight: 46)
                }
            }
            .padding(24).frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
            .opacity(visible || reduced ? 1 : 0)
            .offset(y: visible || reduced ? 0 : 12)
            .animation(reduced ? nil : .easeOut(duration: 0.26), value: visible)
            .onAppear { visible = true }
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
