import SwiftUI

struct ProjectsView: View {
    @EnvironmentObject private var mac: Mac
    @Environment(\.scenePhase) private var phase
    @State private var showSettings = false
    @State private var search = ""
    @State private var path: [Project] = []
    @State private var closing: Project?
    @State private var invite: Invite?
    @State private var inviteProblem: String?
    @EnvironmentObject private var drafts: Drafts
    @EnvironmentObject private var tools: Tools
    @State private var editing: Edit?

    private struct Edit: Identifiable { let tool: Tool?; var id: String { tool?.id ?? "" } }

    /// «Терминал», сохранённые команды и терминалы, открытые в папках проектов.
    private var lines: [Tool] {
        let known = [Tool.shell] + tools.saved
        let extra = mac.projects.filter { !$0.isEverything }.map(Tool.shell(in:)).filter { mac.open[$0.title] != nil }
        return known + extra
    }

    private var shown: [Project] {
        let single = mac.projects.filter { !$0.isEverything }
        let found = search.isEmpty ? single : single.filter { $0.name.localizedCaseInsensitiveContains(search) }
        // сначала те, где Claude уже запущен; кто ждёт ответа, тот первый
        let running = found.filter { mac.agents[$0.name] != nil }
            .sorted { mac.agents[$0.name]!.status.urgency < mac.agents[$1.name]!.status.urgency }
        return running + found.filter { mac.agents[$0.name] == nil }
    }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("Проекты")
                .navigationDestination(for: Project.self) { TerminalScreen(project: $0) }
                .toolbar {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Настройки")
                }
        }
        .sheet(isPresented: $showSettings, onDismiss: {
            mac.disconnect()
            Task { await mac.reload() }
        }) { SettingsView { i in Task { try? await Task.sleep(for: .milliseconds(600)); invite = i } } }
        .sheet(item: $editing) { ToolEditor(old: $0.tool) }
        .onChange(of: phase, initial: true) { _, now in
            if now == .active { Task { await mac.reload() } }
        }
        .task(id: phase == .active && path.isEmpty) { // статусы, пока список на экране
            guard phase == .active, path.isEmpty else { return }
            while !Task.isCancelled {
                if mac.state == .ready { await mac.refreshAgents() }
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .task(id: mac.state == .ready) { if mac.state == .ready { tools.offerLogs(await mac.history()) } }
        #if DEBUG
        .task { // -pair <ссылка из кода>: проверка без касаний
            guard let link = UserDefaults.standard.string(forKey: "pair").flatMap(URL.init(string:)), let i = Invite(link) else { return }
            do { try await i.accept(); print("PAIR ok") } catch { print("PAIR \(error.localizedDescription)") }
        }
        #endif
        .onOpenURL { url in
            showSettings = false
            if let i = Invite(url) { invite = i } else { inviteProblem = "Это не код подключения к компьютеру." }
        }
        .alert("Подключиться к «\(invite?.name ?? "")»?", isPresented: .init(get: { invite != nil }, set: { if !$0 { invite = nil } }),
               presenting: invite) { i in
            Button("Подключиться") { Task { await join(i) } }
            Button("Отмена", role: .cancel) {}
        } message: { i in Text("\(i.user)@\(i.hosts.first ?? "")\nСоглашайтесь, только если этот код показал ваш компьютер.") }
        .alert("Не подключилось", isPresented: .init(get: { inviteProblem != nil }, set: { if !$0 { inviteProblem = nil } })) {
            Button("Понятно") {}
        } message: { Text(inviteProblem ?? "") }
        .confirmationDialog("Завершить Claude в «\(closing?.title ?? "")»?",
                            isPresented: .init(get: { closing != nil }, set: { if !$0 { closing = nil } }),
                            titleVisibility: .visible, presenting: closing) { p in
            Button("Завершить", role: .destructive) {
                if let a = mac.agents[p.name] { Task { await mac.close(a) } }
            }
        } message: { _ in Text("Если он сейчас работает, работа прервётся.") }
        #if DEBUG
        .onAppear { if let line = try? DeviceKey.publicLine() { print("PULT_KEY \(line)") } }
        // для проверки из командной строки: simctl launch … -open имя_проекта
        .onChange(of: mac.projects) { _, all in
            if path.isEmpty, let name = UserDefaults.standard.string(forKey: "open"),
               let p = all.first(where: { $0.name == name }) ?? lines.first(where: { $0.title == name })?.project { path = [p] }
        }
        #endif
    }

    private func join(_ i: Invite) async {
        do {
            try await i.accept()
            path = []
            mac.disconnect()
            await mac.reload()
        } catch { inviteProblem = Mac.explain(error) }
    }

    private func link(_ p: Project) -> some View {
        NavigationLink(value: p) { ProjectRow(project: p, status: mac.agents[p.name]?.status, draft: drafts.has(p)) }
            .contextMenu {
                Button { path = [Tool.shell(in: p).project] } label: { Label("Терминал в этой папке", systemImage: "terminal") }
            }
            .swipeActions(edge: .leading) {
                Button { path = [Tool.shell(in: p).project] } label: { Label("Терминал", systemImage: "terminal") }.tint(.blue)
            }
            .swipeActions {
                if mac.agents[p.name] != nil {
                    Button("Завершить") { closing = p }.tint(.red)
                }
            }
    }

    private func link(_ t: Tool) -> some View {
        NavigationLink(value: t.project) {
            HStack {
                Image(systemName: t.line.isEmpty ? "terminal" : "play.rectangle").foregroundStyle(.orange).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.headline).lineLimit(1)
                    if !t.line.isEmpty { Text(t.line).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                if mac.open[t.title] != nil {
                    Label("открыт", systemImage: "circle.fill").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
        .swipeActions {
            if mac.open[t.title] != nil { Button("Завершить") { Task { await mac.close(t) } }.tint(.red) }
            if tools.saved.contains(t) {
                Button("Удалить") {
                    tools.remove(t)
                    Task { await mac.close(t) }
                }.tint(.gray)
                Button("Изменить") { editing = Edit(tool: t) }.tint(.orange)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if !Mac.configured {
            ContentUnavailableView {
                Label("Компьютер не подключён", systemImage: "desktopcomputer")
            } description: {
                Text("Укажите адрес компьютера и добавьте на него ключ этого телефона.")
            } actions: {
                Button("Настроить") { showSettings = true }.buttonStyle(.borderedProminent)
            }
        } else if case .failed(let why) = mac.state, mac.projects.isEmpty {
            ContentUnavailableView {
                Label("Нет связи", systemImage: "wifi.slash")
            } description: {
                Text(why)
            } actions: {
                Button("Повторить") { Task { await mac.reload() } }.buttonStyle(.borderedProminent)
            }
        } else if mac.projects.isEmpty, mac.state == .connecting {
            ProgressView("Подключаюсь…")
        } else {
            List {
                if search.isEmpty, let all = mac.projects.first(where: \.isEverything) {
                    Section { link(all) }
                    Section("Терминал и команды") {
                        ForEach(lines) { link($0) }
                        Button { editing = Edit(tool: nil) } label: { Label("Добавить команду", systemImage: "plus") }
                    }
                }
                Section("Проекты") { ForEach(shown) { link($0) } }
            }
                .searchable(text: $search, prompt: "Найти проект")
                .refreshable { await mac.reload() }
        }
    }
}

private struct ProjectRow: View {
    let project: Project
    let status: Agent.Status?
    let draft: Bool

    private var badge: (String, String, Color)? {
        switch status {
        case .blocked: ("ждёт ответа", "exclamationmark.bubble.fill", .orange)
        case .working: ("работает", "gearshape.2.fill", .blue)
        case .done: ("готово", "checkmark.circle.fill", .green)
        case .idle: ("открыт", "circle.fill", .secondary)
        case .unknown, nil: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(project.title).font(.headline).lineLimit(1)
                if draft { Image(systemName: "pencil").foregroundStyle(.secondary).accessibilityLabel("Есть черновик") }
                Spacer()
                if let (text, icon, color) = badge {
                    Label(text, systemImage: icon).labelStyle(.titleAndIcon).font(.caption).foregroundStyle(color)
                }
            }
            HStack(spacing: 6) {
                if !project.branch.isEmpty {
                    Image(systemName: "arrow.triangle.branch").imageScale(.small)
                    Text(project.branch)
                    Text("·")
                }
                if project.isEverything {
                    Text("Claude видит всю папку \(Mac.folder)")
                } else {
                    Text(project.changed, format: .relative(presentation: .named))
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.vertical, 4)
    }
}
