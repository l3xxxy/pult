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
    let workspace: String?

    enum CodingKeys: String, CodingKey {
        case cwd, status = "agent_status", pane = "pane_id", terminal = "terminal_id", workspace = "workspace_id"
    }
}

extension Mac {
    private struct Reply<T: Decodable>: Decodable { let result: T }
    private struct Agents: Decodable { let agents: [Agent] }
    private struct Panes: Decodable { let panes: [Agent] }
    private struct Workspaces: Decodable {
        struct One: Decodable {
            let id: String, label: String?
            enum CodingKeys: String, CodingKey { case id = "workspace_id", label }
        }
        let workspaces: [One]
    }
    private struct Info: Decodable {
        struct Process: Decodable {
            let front: Int?, shell: Int?
            enum CodingKeys: String, CodingKey { case front = "foreground_process_group_id", shell = "shell_pid" }
        }
        let info: Process
        enum CodingKeys: String, CodingKey { case info = "process_info" }
    }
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
        try Self.parse(try await sh("\(Self.herdr) \(command)"))
    }

    private static func parse<T: Decodable>(_ s: String) throws -> T {
        try JSONDecoder().decode(Reply<T>.self, from: Data(s.utf8)).result
    }

    /// Папка проекта → его Claude; если их несколько, тот, кому нужнее внимание.
    func refreshAgents() async {
        // оба ответа одной командой: список на экране обновляется каждые три секунды
        guard herdrInstalled, let out = try? await sh("\(Self.herdr) workspace list && \(Self.herdr) agent list"),
              case let parts = out.split(separator: "\n").map(String.init), parts.count == 2,
              let spaces: Workspaces = try? Self.parse(parts[0]), let list: Agents = try? Self.parse(parts[1]) else {
            if !agents.isEmpty { agents = [:] }
            if !open.isEmpty { open = [:] }
            return
        }
        var tabs: [String: String] = [:]
        for w in spaces.workspaces {
            if let l = w.label, l.hasPrefix(Tool.mark) { tabs[String(l.dropFirst(Tool.mark.count))] = w.id }
        }
        if tabs != open { open = tabs }
        let mine = Set(tabs.values)
        var fresh: [String: Agent] = [:]
        for a in list.agents where !mine.contains(a.workspace ?? "") { // Codex в «Терминале» не Claude проекта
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
        if let tool = project.tool {
            terminal = try await openTool(tool)
        } else if let agent = agents[project.name] {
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

    /// Терминал с этим названием; если команда в нём закончилась, запускает её снова.
    private func openTool(_ tool: Tool) async throws -> String {
        var pane: Agent
        var busy = false
        if let id = open[tool.title], let old = try await ask("pane list", Panes.self).panes.first(where: { $0.workspace == id }) {
            pane = old
            let now = try await ask("pane process-info --pane \(quoted(old.pane))", Info.self).info
            busy = now.front != now.shell
        } else {
            pane = try await ask(
                "workspace create --cwd \(quoted(tool.folder == Project.everything ? root : "\(root)/\(tool.folder)")) "
                    + "--label \(quoted(tool.label)) --no-focus",
                Created.self).root
        }
        if !busy, !tool.line.isEmpty { _ = try await sh("\(Self.herdr) pane run \(quoted(pane.pane)) \(quoted(tool.script))") }
        return pane.terminal
    }

    func close(_ tool: Tool) async {
        await refreshAgents()
        guard let id = open[tool.title] else { return }
        _ = try? await sh("\(Self.herdr) workspace close \(quoted(id))")
        await refreshAgents()
    }

    /// Команды, которые на компьютере запускали не раз, частые первыми. Строки с секретами не берём.
    func history() async -> [String] {
        let script = "tail -n 5000 ~/.zsh_history ~/.bash_history 2>/dev/null | LC_ALL=C sed -E 's/^: [0-9]+:[0-9]+;//' "
            + "| LC_ALL=C grep -E '^[ -~]{8,160}$' | grep -viE 'token|secret|passw|api_?key|bearer|://[^ ]*:[^ ]*@' "
            + "| sort | uniq -c | sort -rn | awk '$1 > 1' | head -300 | sed -E 's/^ *[0-9]+ //'"
        return (try? await sh(script).split(separator: "\n").map(String.init)) ?? []
    }

    func close(_ agent: Agent) async {
        _ = try? await sh("\(Self.herdr) pane close \(quoted(agent.pane))")
        await refreshAgents()
    }
}
