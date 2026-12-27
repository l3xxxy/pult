import Foundation

/// Claude, который живёт в Herdr на компьютере и не зависит от связи с телефоном.
struct Agent: Decodable, Hashable {
    enum Status: String, Decodable { case blocked, done, working, idle, unknown
        init(from d: Decoder) throws { self = Status(rawValue: try d.singleValueContainer().decode(String.self)) ?? .unknown }
        /// Чем меньше, тем раньше стоит обратить внимание.
        var urgency: Int { switch self { case .blocked: 0; case .done: 1; case .working: 2; case .idle: 3; case .unknown: 4 } }
    }
    let cwd: String?
    let status: Status
    let pane: String
    let terminal: String

    enum CodingKeys: String, CodingKey {
        case cwd, status = "agent_status", pane = "pane_id", terminal = "terminal_id"
    }
}

extension Mac {
    private struct Reply<T: Decodable>: Decodable { let result: T }
    private struct Agents: Decodable { let agents: [Agent] }
    private struct Created: Decodable {
        let root: Agent
        enum CodingKeys: String, CodingKey { case root = "root_pane" }
    }

    /// Команды по SSH идут без настроек оболочки, поэтому путь к Homebrew добавляем сами.
    static let path = "PATH=/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH; export PATH; "

    private static var herdr: String {
        let session = UserDefaults.standard.string(forKey: "herdrSession") ?? ""
        return session.isEmpty ? "herdr" : "herdr --session \(quoted(session))"
    }

    private func sh(_ script: String) async throws -> String {
        try await run("/bin/sh -c \(quoted(Self.path + script))")
    }

    private func ask<T: Decodable>(_ command: String, _: T.Type) async throws -> T {
        try JSONDecoder().decode(Reply<T>.self, from: Data(try await sh("\(Self.herdr) \(command)").utf8)).result
    }

    /// Папка проекта → его Claude; если их несколько, тот, кому нужнее внимание.
    func refreshAgents() async {
        guard herdrInstalled, let list = try? await ask("agent list", Agents.self).agents else {
            if !agents.isEmpty { agents = [:] }
            return
        }
        var fresh: [String: Agent] = [:]
        for a in list {
            guard let cwd = a.cwd, cwd == root || cwd.hasPrefix(root + "/") else { continue }
            let name = cwd.dropFirst(root.count).split(separator: "/").first.map(String.init) ?? Project.everything
            if let other = fresh[name], other.status.urgency <= a.status.urgency { continue }
            fresh[name] = a
        }
        if fresh != agents { agents = fresh }
    }

    /// Команда, которая показывает Claude этого проекта. `nil`, если Herdr на компьютере не установлен.
    func attachCommand(_ project: Project) async throws -> String? {
        if root.isEmpty { await reload() }
        guard herdrInstalled else { return nil }
        // сервер Herdr живёт отдельно от SSH; если его нет, поднимаем и ждём до пяти секунд
        _ = try await sh("""
        up() { \(Self.herdr) status server | grep -q '^status: running'; }
        up && exit 0
        trap '' HUP # nohup на macOS без терминала не работает
        \(Self.herdr) server </dev/null >/dev/null 2>&1 &
        for i in 1 2 3 4 5 6 7 8 9 10; do sleep 0.5; up && exit 0; done
        exit 1
        """)
        await refreshAgents()
        let terminal: String
        if let agent = agents[project.name] {
            terminal = agent.terminal
        } else {
            let made = try await ask(
                "workspace create --cwd \(quoted(project.isEverything ? root : "\(root)/\(project.name)")) "
                    + "--label \(quoted(project.isEverything ? Self.folder : project.name)) --no-focus",
                Created.self).root
            // exec: когда Claude закроют, вкладка закроется вместе с ним
            _ = try await sh("\(Self.herdr) pane run \(quoted(made.pane)) 'exec claude'")
            terminal = made.terminal
        }
        return " \(Self.path)clear; exec \(Self.herdr) terminal attach \(quoted(terminal)) --takeover\n"
    }

    func close(_ agent: Agent) async {
        _ = try? await sh("\(Self.herdr) pane close \(quoted(agent.pane))")
        await refreshAgents()
    }
}
