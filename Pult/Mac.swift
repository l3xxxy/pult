import Citadel
import Foundation
import NIOCore

struct Project: Identifiable, Hashable {
    let name: String
    let changed: Date
    let branch: String
    var tool: Tool?
    var id: String { name }

    /// Вся папка проектов сразу: один Claude видит их все.
    static let everything = "."
    var isEverything: Bool { name == Self.everything }
    var title: String { tool?.title ?? (isEverything ? "Все проекты" : name) }
    /// Проект, в чьей папке всё происходит.
    var place: Project { tool.map { Project(name: $0.folder, changed: changed, branch: "") } ?? self }
}

/// Одинарные кавычки для shell: имя папки не должно стать командой.
func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

/// Компьютер, к которому подключаемся: одно SSH-соединение на всё приложение.
@MainActor
final class Mac: ObservableObject {
    enum State: Equatable { case idle, connecting, ready, failed(String) }

    @Published private(set) var state: State = .idle
    @Published private(set) var projects: [Project] = []
    @Published var agents: [String: Agent] = [:]
    /// Открытые терминалы без Claude: название → вкладка Herdr.
    @Published var open: [String: String] = [:]
    /// Полный путь к папке проектов на компьютере.
    private(set) var root = ""
    private(set) var herdrInstalled = false

    private var client: SSHClient?
    private var pending: Task<SSHClient, Error>?

    static var host: String { UserDefaults.standard.string(forKey: "host") ?? "" }
    static var user: String { UserDefaults.standard.string(forKey: "user") ?? "" }
    static var port: Int { Int(UserDefaults.standard.string(forKey: "port") ?? "") ?? 22 }
    /// Папка с проектами относительно домашней.
    static var folder: String {
        let f = UserDefaults.standard.string(forKey: "folder") ?? ""
        return f.isEmpty ? "dev" : f
    }
    static var configured: Bool { !host.isEmpty && !user.isEmpty }

    func reload() async {
        guard Self.configured else { state = .idle; return }
        if projects.isEmpty { state = .connecting }
        do {
            projects = try await listProjects()
            state = .ready
            await refreshAgents()
        } catch {
            state = .failed(Self.explain(error))
        }
    }

    func disconnect() {
        let old = client
        client = nil
        pending = nil
        projects = []
        agents = [:]
        open = [:]
        root = ""
        Task { try? await old?.close() }
    }

    /// Живое соединение; если оно оборвалось (телефон спал), подключается заново.
    func connection() async throws -> SSHClient {
        if let client, client.isConnected { return client }
        if let pending { return try await pending.value }
        let task = Task { () throws -> SSHClient in
            let key = try DeviceKey.load()
            return try await SSHClient.connect(
                host: Self.host,
                port: Self.port,
                authenticationMethod: .ed25519(username: Self.user, privateKey: key),
                hostKeyValidator: .custom(HostKeyPin(host: Self.host, port: Self.port)),
                reconnect: .never,
                connectTimeout: .seconds(10)
            )
        }
        pending = task
        defer { pending = nil }
        let fresh = try await task.value
        client = fresh
        return fresh
    }

    func run(_ command: String, limit: Int = 1 << 20) async throws -> String {
        let out = try await connection().executeCommand(command, maxResponseSize: limit)
        return String(buffer: out)
    }

    private func listProjects() async throws -> [Project] {
        let script = """
        \(Self.path)
        cd ~/\(quoted(Self.folder)) || exit 1
        pwd -P
        command -v herdr >/dev/null && echo yes || echo no
        for d in */; do
          [ -d "$d" ] || continue
          t=$(stat -f %m "$d" "$d.git/index" 2>/dev/null | sort -rn | head -1)
          b=$(git -C "$d" branch --show-current 2>/dev/null)
          printf '%s\\t%s\\t%s\\n' "${d%/}" "$t" "$b"
        done
        """
        let lines = try await run("/bin/sh -c \(quoted(script))").split(separator: "\n").map(String.init)
        guard lines.count >= 2 else { return [] }
        root = lines[0]
        herdrInstalled = lines[1] == "yes"
        let list: [Project] = lines.dropFirst(2)
            .compactMap { (line: String) -> Project? in
                let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard f.count == 3 else { return nil }
                return Project(name: f[0], changed: Date(timeIntervalSince1970: Double(f[1]) ?? 0), branch: f[2])
            }
            .sorted { $0.changed > $1.changed }
        return [Project(name: Project.everything, changed: list.first?.changed ?? .now, branch: "")] + list
    }

    static func explain(_ error: Error) -> String {
        if let e = error as? LocalizedError, let text = e.errorDescription { return text }
        let raw = String(describing: error)
        if raw.contains("CommandFailed") { return "Команда на компьютере завершилась с ошибкой. Попробуйте ещё раз." }
        if raw.contains("allAuthenticationOptionsFailed") {
            return "Компьютер не принял ключ. Добавьте ключ телефона в ~/.ssh/authorized_keys."
        }
        if raw.contains("onnect") { return "Компьютер не отвечает. Проверьте адрес и что включён удалённый вход." }
        return raw
    }
}
