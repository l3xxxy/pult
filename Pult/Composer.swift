import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Строка сообщения: текст, голос, фото, камера и файлы.
struct Composer: View {
    @ObservedObject var session: TerminalSession
    @EnvironmentObject private var mac: Mac
    @EnvironmentObject private var drafts: Drafts
    @StateObject private var dictation = Dictation()
    @Environment(\.scenePhase) private var phase
    @State private var picked: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showCamera = false
    @State private var showFiles = false
    @State private var sending = false
    @State private var asksAnyway = false
    @State private var problem: String?

    private var project: Project { session.project }
    private var isShell: Bool { project.tool != nil }
    private var files: [Attachment] { drafts.files[project.name] ?? [] }
    private var text: String { (drafts.texts[project.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool { !text.isEmpty || !files.isEmpty }

    var body: some View {
        VStack(spacing: 8) {
            if !files.isEmpty { strip }
            if dictation.stage == .recording { recording } else { message }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(white: 0.09))
        .disabled(sending)
        .photosPicker(isPresented: $showPhotos, selection: $picked, maxSelectionCount: 10, matching: .images)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { for i in items { await addPhoto(i) } }
        }
        .fullScreenCover(isPresented: $showCamera) {
            Camera { if let image = $0 { attach(image) } }.ignoresSafeArea()
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true, onCompletion: addFiles)
        .onChange(of: phase) { _, now in if now == .background { finishDictation() } }
        .onDisappear { finishDictation() }
        .onChange(of: dictation.problem) { _, p in if let p { problem = p; dictation.problem = nil } }
        .alert("Не получилось", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            if dictation.kept {
                Button("Распознать ещё раз") { dictation.recognize(names, heard) }
                Button("Закрыть", role: .cancel) {}
            } else {
                Button("Понятно") {}
            }
        } message: { Text(problem ?? "") }
        .confirmationDialog("Claude ждёт ответа на вопрос", isPresented: $asksAnyway, titleVisibility: .visible) {
            Button("Всё равно отправить", role: .destructive) { Task { await send(anyway: true) } }
        } message: {
            Text("Отправка нажмёт Enter и может согласиться с тем, что сейчас выбрано. Ответьте стрелками и ⏎ над полем.")
        }
        #if DEBUG
        .task { // -voice <wav>: распознавание без микрофона
            guard let path = UserDefaults.standard.string(forKey: "voice") else { return }
            do {
                let began = Date()
                let words = try await Speech.transcribe(URL(fileURLWithPath: path), names: names)
                print("VOICE \(String(format: "%.1f", Date().timeIntervalSince(began))) s: \(words)")
                heard(words)
            } catch { print("VOICE \(Mac.explain(error))") }
        }
        .task { // -say "текст" и -attach photo: проверка без касаний
            let d = UserDefaults.standard
            guard d.string(forKey: "say") != nil || d.string(forKey: "attach") != nil else { return }
            if d.string(forKey: "attach") != nil {
                let image = UIGraphicsImageRenderer(size: .init(width: 600, height: 400)).image { c in
                    UIColor.blue.setFill(); c.fill(.init(x: 0, y: 0, width: 600, height: 400))
                    UIColor.yellow.setFill(); c.cgContext.fillEllipse(in: .init(x: 200, y: 100, width: 200, height: 200))
                }
                attach(image)
                drafts.add(Attachment(name: "заметка 1.txt", data: Data("Кодовое слово: маяк\n".utf8), picture: nil), project)
            }
            if let say = d.string(forKey: "say") { drafts.set(say, project) }
            try? await Task.sleep(for: .seconds(11))
            if d.string(forKey: "keep") == nil { await send() }
        }
        #endif
    }

    private var message: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                Button { showPhotos = true } label: { Label("Фото", systemImage: "photo") }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { showCamera = true } label: { Label("Камера", systemImage: "camera") }
                }
                Button { showFiles = true } label: { Label("Файл", systemImage: "doc") }
            } label: { circle("plus", Color(white: 0.25)) }
                .accessibilityLabel("Прикрепить")
            TextField(dictation.stage == .recognizing ? "Распознаю…" : isShell ? "Команда" : "Сообщение для Claude",
                      text: drafts.text(project), axis: .vertical)
                .autocorrectionDisabled(isShell)
                .textInputAutocapitalization(isShell ? .never : .sentences)
                .lineLimit(1...6)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(white: 0.17), in: .rect(cornerRadius: 20))
            if sending || dictation.stage == .recognizing {
                ProgressView().frame(width: 42, height: 42)
            } else {
                Button { Task { await dictation.start() } } label: { circle("mic.fill", Color(white: 0.25)) }
                    .accessibilityLabel("Наговорить")
                if ready {
                    Button { Task { await send() } } label: { circle("arrow.up", .orange) }
                        .accessibilityLabel("Отправить")
                        .disabled(session.state != .live)
                }
            }
        }
    }

    private var recording: some View {
        HStack(spacing: 8) {
            Button { dictation.cancel() } label: { circle("xmark", Color(white: 0.25)) }.accessibilityLabel("Отменить запись")
            HStack(spacing: 3) {
                ForEach(Array(dictation.levels.enumerated()), id: \.offset) { _, level in
                    Capsule().fill(.orange).frame(width: 3, height: 4 + 26 * level)
                }
                Spacer(minLength: 6)
                Text(String(format: "%d:%02d", dictation.seconds / 60, dictation.seconds % 60))
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(Color(white: 0.17), in: .capsule)
            Button { finishDictation() } label: { circle("checkmark", .orange) }.accessibilityLabel("Закончить запись")
        }
    }

    private func finishDictation() { dictation.finish(names, heard) }
    /// Названия проектов подсказывают модели, как их писать.
    private var names: [String] { Array(mac.projects.map(\.name).filter { $0 != Project.everything }.prefix(12)) }

    /// Дописывает к тому, что уже набрано.
    private func heard(_ words: String) {
        drafts.set(text.isEmpty ? words : text + " " + words, project)
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(files) { f in
                    Group {
                        if let p = f.picture {
                            Image(uiImage: p).resizable().scaledToFill()
                        } else {
                            VStack(spacing: 4) {
                                Image(systemName: "doc")
                                Text(f.name).font(.caption2).lineLimit(1).truncationMode(.middle)
                            }.padding(6)
                        }
                    }
                    .frame(width: 64, height: 64)
                    .background(Color(white: 0.2))
                    .clipShape(.rect(cornerRadius: 10))
                    .overlay(alignment: .topTrailing) {
                        Button { drafts.remove(f, project) } label: {
                            Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.7)).padding(3)
                        }
                        .accessibilityLabel("Убрать \(f.name)")
                    }
                }
            }
        }
    }

    private func circle(_ icon: String, _ color: Color) -> some View {
        Image(systemName: icon).font(.headline).foregroundStyle(.white)
            .frame(width: 42, height: 42).background(color, in: .circle)
    }

    private func send(anyway: Bool = false) async {
        guard ready, !sending else { return }
        sending = true
        defer { sending = false }
        await mac.refreshAgents()
        if !anyway, mac.agents[project.name]?.status == .blocked { asksAnyway = true; return }
        do {
            try await session.submit(text, files, mac)
            drafts.clear(project)
        } catch { problem = Mac.explain(error) } // черновик остаётся
    }

    private func attach(_ image: UIImage) {
        if let a = Attachment.photo(image, files.filter(\.isImage).count + 1) { drafts.add(a, project) }
    }

    private func addPhoto(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
            problem = "Не удалось прочитать фото."
            return
        }
        attach(image)
    }

    private func addFiles(_ result: Result<[URL], Error>) {
        do {
            for url in try result.get() {
                let open = url.startAccessingSecurityScopedResource()
                defer { if open { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 50 << 20 else { problem = "«\(url.lastPathComponent)» больше 50 МБ."; continue }
                let data = try Data(contentsOf: url)
                if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true, let image = UIImage(data: data) {
                    attach(image)
                } else {
                    drafts.add(Attachment(name: url.lastPathComponent, data: data, picture: nil), project)
                }
            }
        } catch { problem = error.localizedDescription }
    }
}

private struct Camera: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Delegate { Delegate { done($0); dismiss() } }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}

    final class Delegate: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(_ done: @escaping (UIImage?) -> Void) { self.done = done }
        func imagePickerController(_ p: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done(info[.originalImage] as? UIImage)
        }
        func imagePickerControllerDidCancel(_ p: UIImagePickerController) { done(nil) }
    }
}
