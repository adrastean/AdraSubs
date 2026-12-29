import CoreText
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum FontLibrary {
    private static let directory = URL.applicationSupportDirectory.appendingPathComponent("Fonts")
    static private(set) var categories: [String: Set<String>] = [:]
    static private(set) var files: [String: Set<URL>] = [:]

    static func registerAll() {
        for folder in [Bundle.main.resourceURL?.appendingPathComponent("Fonts"), directory].compactMap({ $0 }) {
            guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in files where ["ttf", "otf"].contains(url.pathExtension.lowercased()) {
                let group = folder == directory ? "Yüklediklerim" : url.deletingLastPathComponent().lastPathComponent
                _ = register(url, group: group)
            }
        }
    }

    private static func register(_ url: URL, group: String) -> Bool {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.first,
              let family = CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute) as? String
        else { return false }
        let success = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        if success || !UIFont.fontNames(forFamilyName: family).isEmpty {
            categories[group, default: []].insert(family)
            files[family.lowercased(), default: []].insert(url)
        }
        return success
    }

    static func install(_ url: URL) -> Bool {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased()
        guard ["ttf", "otf"].contains(ext) else { return false }
        let file = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: file)
            if register(file, group: "Yüklediklerim") { return true }
            try FileManager.default.removeItem(at: file)
        } catch { return false }
        return false
    }
}

struct FontBrowser: View {
    @ObservedObject var model: PlayerViewModel
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var category = "Tümü"
    @State private var importing = false
    @State private var message = ""
    @State private var families = UIFont.familyNames.sorted()

    var body: some View {
        List {
            Picker(ui("Koleksiyon"), selection: $category) {
                Text(ui("Tümü")).tag("Tümü")
                ForEach(FontLibrary.categories.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending },
                        id: \.self) { Text(ui($0)).tag($0) }
            }
            if !message.isEmpty { Text(message).font(.caption) }
            let names = FontLibrary.categories[category]?.sorted() ?? families
            ForEach(names.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }, id: \.self) { name in
                Button {
                    selection = name
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(name).font(.caption).foregroundStyle(.secondary)
                            Text(ui("İlk ışık · Şehir")).font(.custom(UIFont.fontNames(forFamilyName: name).first ?? name, size: 21))
                                .foregroundStyle(.primary)
                        }
                        Spacer()
                        if selection == name { Image(systemName: "checkmark") }
                    }
                    .frame(minHeight: 52)
                }
            }
        }
        .navigationTitle(ui("Yazı tipleri"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: ui("Yazı tipi ara"))
        .toolbar {
            Button(ui("Yükle")) { importing = true }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.font], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                let count = urls.filter { FontLibrary.install($0) }.count
                if count > 0 {
                    model.refreshFonts()
                    families = UIFont.familyNames.sorted()
                    category = "Yüklediklerim"
                    search = ""
                }
                message = ui("\(count) yüklendi · \(urls.count - count) yinelenen veya geçersiz", "\(count) imported · \(urls.count - count) duplicate or invalid")
            case .failure(let error): message = error.localizedDescription
            }
        }
    }
}
