import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Страница внутри приложения: HTML-файл проекта (`mac://`) или сайт с localhost компьютера.
struct WebPage: UIViewRepresentable {
    let url: URL
    var files: FileScheme?

    static func fileURL(_ path: String) -> URL {
        var c = URLComponents()
        c.scheme = "mac"; c.host = "project"; c.path = "/" + path
        return c.url!
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        if let files { config.setURLSchemeHandler(files, forURLScheme: "mac") }
        let web = WKWebView(frame: .zero, configuration: config)
        web.allowsBackForwardNavigationGestures = true
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}
}

/// Отдаёт странице соседние файлы проекта, поэтому картинки и стили по относительным путям работают.
final class FileScheme: NSObject, WKURLSchemeHandler {
    private let load: (String) async throws -> Data
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(load: @escaping (String) async throws -> Data) { self.load = load }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        running[id] = Task { @MainActor in
            defer { running[id] = nil }
            let url = task.request.url!
            do {
                let data = try await load(String(url.path.dropFirst()))
                guard !Task.isCancelled else { return }
                let type = UTType(filenameExtension: url.pathExtension)
                let mime = type?.preferredMIMEType ?? "application/octet-stream"
                let text = type?.conforms(to: .text) == true
                task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count,
                                            textEncodingName: text ? "utf-8" : nil))
                task.didReceive(data)
                task.didFinish()
            } catch {
                guard !Task.isCancelled else { return }
                task.didFailWithError(error)
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        running.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }
}
