import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// Что сделал Claude: свежие файлы проекта и сайты, запущенные на компьютере.
struct FilesView: View {
    let project: Project
    @EnvironmentObject private var mac: Mac
    @Environment(\.dismiss) private var dismiss
    @State private var files: [RemoteFile] = []
    @State private var servers: [WebServer] = []
    @State private var loaded = false
    @State private var problem: String?
    @State private var search = ""
    @State private var path = NavigationPath()

    private var shown: [RemoteFile] {
        search.isEmpty ? files : files.filter { $0.path.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let problem { Text(problem).foregroundStyle(.red) }
                if search.isEmpty, !servers.isEmpty {
                    Section("Запущено на компьютере") {
                        ForEach(servers) { s in
                            NavigationLink(value: s) {
                                Label { Text(verbatim: "localhost:\(s.port)"); Text(s.program) } icon: { Image(systemName: "globe") }
                            }
                        }
                    }
                }
                Section("Последние изменения") {
                    ForEach(shown) { f in NavigationLink(value: f) { FileRow(file: f) } }
                    if loaded, shown.isEmpty, problem == nil { Text("Файлов нет").foregroundStyle(.secondary) }
                }
            }
            .overlay { if !loaded { ProgressView() } }
            .searchable(text: $search, prompt: "Найти файл")
            .refreshable { await load() }
            .navigationTitle("Файлы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Готово") { dismiss() } }
            .navigationDestination(for: RemoteFile.self) { FilePreview(file: $0, project: project) }
            .navigationDestination(for: WebServer.self) { SitePreview(server: $0) }
        }
        .task {
            await load()
            #if DEBUG
            if let want = UserDefaults.standard.string(forKey: "file") {
                if let port = Int(want) { path.append(WebServer(port: port, program: "")) }
                else if let f = files.first(where: { $0.path == want }) { path.append(f) }
            }
            #endif
        }
    }

    private func load() async {
        do {
            files = try await mac.recentFiles(project)
            problem = nil
        } catch { problem = Mac.explain(error) }
        servers = (try? await mac.webServers()) ?? []
        loaded = true
    }
}

private struct FileRow: View {
    let file: RemoteFile

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 6) {
                    if !file.folder.isEmpty { Text(file.folder).truncationMode(.head); Text("·") }
                    Text(file.changed, format: .relative(presentation: .named)).layoutPriority(1)
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        } icon: { Image(systemName: icon) }
    }

    private var icon: String {
        switch file.ext {
        case "html", "htm": "safari"
        case "ppt", "pptx", "key": "rectangle.on.rectangle"
        case "pdf", "doc", "docx", "pages": "doc.richtext"
        case "xls", "xlsx", "csv", "numbers": "tablecells"
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg": "photo"
        case "mp4", "mov": "film"
        default: "doc.text"
        }
    }
}

struct FilePreview: View {
    let file: RemoteFile
    let project: Project
    @EnvironmentObject private var mac: Mac
    @State private var local: URL?
    @State private var text: String?
    @State private var problem: String?

    private var isPage: Bool { ["html", "htm", "svg"].contains(file.ext) }

    var body: some View {
        Group {
            if isPage {
                WebPage(url: WebPage.fileURL(file.path),
                        files: FileScheme { [mac, project] in try await mac.read($0, in: project) })
            } else if let problem {
                ContentUnavailableView("Не открылось", systemImage: "doc.questionmark", description: Text(problem))
            } else if let text {
                ScrollView { Text(text).font(.footnote.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding() }
            } else if let local {
                QuickLook(url: local)
            } else {
                ProgressView("Загружаю…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle(file.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if let local { ShareLink(item: local) } }
        .task { await load() }
        .onDisappear { if let local { try? FileManager.default.removeItem(at: local.deletingLastPathComponent()) } }
    }

    private func load() async {
        do {
            let data = try await mac.read(file.path, in: project)
            // своя папка, чтобы сохранить имя файла: его видно в «Поделиться»
            let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appending(path: file.name)
            try data.write(to: url)
            let special = ["csv", "rtf"].contains(file.ext)
            if !special, data.count < 1 << 20, !data.contains(0), let s = String(data: data, encoding: .utf8) { text = s }
            local = url
        } catch { problem = Mac.explain(error) }
    }
}

struct SitePreview: View {
    let server: WebServer
    @EnvironmentObject private var mac: Mac
    @State private var tunnel: Tunnel?
    @State private var problem: String?

    var body: some View {
        Group {
            if let tunnel {
                WebPage(url: URL(string: "http://localhost:\(tunnel.localPort)/")!)
            } else if let problem {
                ContentUnavailableView("Не открылось", systemImage: "globe", description: Text(problem))
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle(Text(verbatim: "localhost:\(server.port)"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { tunnel = try await Tunnel.open(to: server.port, via: mac.connection()) }
            catch { problem = Mac.explain(error) }
        }
        .onDisappear { tunnel?.close() }
    }
}

private struct QuickLook: UIViewControllerRepresentable {
    let url: URL
    func makeCoordinator() -> Source { Source(url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let c = QLPreviewController()
        c.dataSource = context.coordinator
        return c
    }
    func updateUIViewController(_ c: QLPreviewController, context: Context) {}

    final class Source: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ c: QLPreviewController, previewItemAt i: Int) -> QLPreviewItem { url as NSURL }
    }
}
