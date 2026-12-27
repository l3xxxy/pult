import Citadel
import Foundation
import NIOCore
import NIOSSH
import SwiftTerm
import UIKit

/// Терминал одного проекта: Claude Code на компьютере, экран на телефоне.
@MainActor
final class TerminalSession: NSObject, ObservableObject {
    enum State: Equatable { case connecting, live, ended(String?) }

    @Published private(set) var state: State = .connecting
    /// Команда ждёт пароль от связки ключей Mac.
    @Published var asksPassword = false
    private(set) var refused = false
    private var answered = false
    let project: Project
    let view = WheelTerminal(frame: CGRect(x: 0, y: 0, width: 390, height: 600))

    private enum Input { case bytes([UInt8]), resize(cols: Int, rows: Int) }
    private var input: AsyncStream<Input>.Continuation?
    private var task: Task<Void, Never>?
    private var openedBefore = false

    init(project: Project) {
        self.project = project
        super.init()
        view.terminalDelegate = self
        let size = UserDefaults.standard.integer(forKey: "fontSize")
        view.font = UIFont.monospacedSystemFont(ofSize: size > 0 ? CGFloat(size) : 14, weight: .regular)
        view.nativeBackgroundColor = .black
        view.nativeForegroundColor = UIColor(white: 0.92, alpha: 1)
        view.inputAccessoryView = nil // свои клавиши внизу экрана
    }

    func start(_ mac: Mac) {
        guard task == nil else { return }
        state = .connecting
        let (stream, continuation) = AsyncStream<Input>.makeStream()
        input = continuation
        task = Task {
            do {
                let command = try await mac.attachCommand(self.project) ?? self.launchCommand()
                self.openedBefore = true
                try await self.serve(mac, command, stream)
                self.state = .ended(nil)
            } catch is CancellationError {
                self.state = .ended(nil)
            } catch {
                self.state = .ended(Mac.explain(error))
            }
            self.input = nil
            self.task = nil
        }
    }

    func stop() { task?.cancel() }

    /// Закрывает терминал на компьютере и запускает команду с чистого листа.
    func restart(_ mac: Mac) async {
        guard let tool = project.tool else { return }
        let old = task
        old?.cancel()
        await old?.value
        await mac.close(tool)
        view.getTerminal().resetToInitialState()
        start(mac)
    }

    func press(_ bytes: [UInt8]) { input?.yield(.bytes(bytes)) }

    /// Файлы кладёт на компьютер, пути и текст вставляет в поле Claude, потом нажимает Enter.
    func submit(_ text: String, _ files: [Attachment], _ mac: Mac) async throws {
        let paths = try await mac.upload(files)
        var message = project.tool == nil ? text : plain(text)
        for (file, path) in zip(files, paths) {
            if project.tool != nil { // терминалу нужен просто путь
                message += (message.isEmpty ? "" : " ") + quoted(path)
                continue
            }
            guard file.isImage else {
                message += (message.isEmpty ? "" : "\n") + "Файл: \(path)"
                continue
            }
            // Claude сам читает картинку и меняет путь на метку [Image #N]; Enter раньше метки ушёл бы без картинки
            let before = imageLabels()
            paste(path)
            for _ in 0..<80 where imageLabels().subtracting(before).isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        }
        guard state == .live else { throw Lost() }
        if !message.isEmpty { paste(paths.isEmpty || project.tool != nil ? message : " " + message) }
        try await Task.sleep(for: .milliseconds(200))
        press([13])
    }

    private func watchPassword() {
        guard project.tool?.needsKeys == true else { return }
        let t = view.getTerminal()
        let end = (0..<t.rows).compactMap { t.getLine(row: $0)?.translateToString(trimRight: true) }
            .filter { $0.contains { $0 != " " && $0 != "\0" } }.suffix(3).joined()
            .trimmingCharacters(in: .whitespaces.union(.controlCharacters))
        let waits = end.contains("password to unlock") && end.hasSuffix(":")
        if !waits {
            if end.contains("is not correct") { refused = true }
            answered = false
            if asksPassword { asksPassword = false }
        } else if !answered, !asksPassword {
            asksPassword = true
        }
    }

    /// Пароль уходит прямо в запрос команды `security` на Mac; на телефоне не хранится.
    func unlock(_ password: String?) {
        answered = true
        asksPassword = false
        refused = false
        press(password.map { Array($0.utf8) + [13] } ?? [3])
    }

    struct Lost: LocalizedError {
        var errorDescription: String? { "Связь оборвалась до отправки. Черновик сохранён." }
    }

    /// Как вставка: перенос строки внутри не отправит текст раньше времени.
    private func paste(_ text: String) {
        press(Array("\u{1b}[200~\(text.filter { $0 != "\u{1b}" })\u{1b}[201~".utf8))
    }

    private func imageLabels() -> Set<String> {
        let screen = String(decoding: view.getTerminal().getBufferAsData(), as: UTF8.self)
        return Set(screen.matches(of: /\[Image\s*#(\d+)/).map { String($0.1) })
    }

    /// Запасной путь без Herdr. С tmux сессия тоже переживает обрыв, а без него после обрыва продолжаем прошлый разговор.
    private func launchCommand() -> String {
        if let tool = project.tool {
            let folder = tool.folder == Project.everything ? "" : "/" + quoted(tool.folder)
            return " cd ~/\(quoted(Mac.folder))\(folder) && clear\n" + (tool.line.isEmpty ? "" : tool.script + "\n")
        }
        let name = String(project.name.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
        let plain = openedBefore ? "claude --continue || claude" : "claude"
        return " cd ~/\(quoted(Mac.folder))/\(quoted(project.name)) && clear && "
            + "if command -v tmux >/dev/null; then exec tmux new-session -A -s \(quoted("pult-" + name)) claude; "
            + "else \(plain); exit; fi\n"
    }

    private func serve(_ mac: Mac, _ command: String, _ stream: AsyncStream<Input>) async throws {
        let client = try await mac.connection()
        let size = view.getTerminal()
        let request = SSHChannelRequestEvent.PseudoTerminalRequest(
            wantReply: true,
            term: "xterm-256color",
            terminalCharacterWidth: size.cols,
            terminalRowHeight: size.rows,
            terminalPixelWidth: 0,
            terminalPixelHeight: 0,
            terminalModes: .init([:])
        )
        try await client.withPTY(request) { inbound, outbound in
            try await outbound.write(ByteBuffer(string: command))
            await MainActor.run { self.state = .live }
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    for try await chunk in inbound {
                        switch chunk {
                        case .stdout(let b), .stderr(let b):
                            let bytes = Array(b.readableBytesView)
                            await MainActor.run {
                                self.view.feed(byteArray: bytes[...])
                                self.view.arrived()
                                self.watchPassword()
                            }
                        }
                    }
                }
                group.addTask {
                    for await event in stream {
                        switch event {
                        case .bytes(let b): try await outbound.write(ByteBuffer(bytes: b))
                        case .resize(let c, let r):
                            try await outbound.changeSize(cols: c, rows: r, pixelWidth: 0, pixelHeight: 0)
                        }
                    }
                }
                try await group.next()
                group.cancelAll()
            }
        }
    }
}

extension TerminalSession: @preconcurrency TerminalViewDelegate {
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        input?.yield(.resize(cols: newCols, rows: newRows))
    }
    func send(source: TerminalView, data: ArraySlice<UInt8>) { press(Array(data)) }
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        UIApplication.shared.open(url)
    }
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func bell(source: TerminalView) { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    func clipboardCopy(source: TerminalView, content: Data) {
        if let s = String(data: content, encoding: .utf8) { UIPasteboard.general.string = s }
    }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
