import SwiftUI

/// Терминал без Claude: пустой или с готовой командой, например логами. Живёт на компьютере и отличается названием.
struct Tool: Codable, Hashable, Identifiable {
    var title: String
    var line = ""
    /// Имя проекта, в папке которого открыть.
    var folder = Project.everything
    /// Нужны ли пароли из связки ключей Mac. Не задано: решаем по команде.
    var keys: Bool?
    var id: String { title }

    var needsKeys: Bool { keys ?? Self.usuallyNeedsKeys(line) }
    static func usuallyNeedsKeys(_ line: String) -> Bool { line.contains("heroku") }

    /// Для входа по SSH связка ключей заперта. Тогда терминал сначала просит пароль, а команда идёт сразу следом.
    var script: String {
        guard needsKeys else { return line }
        var chain = ""
        #if DEBUG
        chain = UserDefaults.standard.string(forKey: "keychain").map { " " + quoted($0) } ?? ""
        #endif
        return "clear; until security show-keychain-info\(chain) >/dev/null 2>&1; do security unlock-keychain\(chain) || sleep 1; done; clear; \(line)"
    }

    static let shell = Tool(title: "Терминал")
    static func shell(in p: Project) -> Tool { p.isEverything ? shell : Tool(title: "Терминал: \(p.name)", folder: p.name) }

    /// Подпись вкладки в Herdr: по ней находим терминал после обрыва связи.
    static let mark = "Пульт: "
    var label: String { Self.mark + title }
    var project: Project { Project(name: "tool:" + title, changed: .now, branch: "", tool: self) }
}

/// Команды, сохранённые на телефоне.
@MainActor
final class Tools: ObservableObject {
    @Published private(set) var saved = UserDefaults.standard.data(forKey: "tools")
        .flatMap { try? JSONDecoder().decode([Tool].self, from: $0) } ?? []

    func put(_ tool: Tool, insteadOf old: Tool?) {
        if let i = saved.firstIndex(where: { $0.id == old?.id }) { saved[i] = tool } else { saved.append(tool) }
        store()
    }
    /// Логи Heroku, которые уже смотрели на компьютере, становятся готовыми кнопками. Удалённая кнопка не возвращается.
    func offerLogs(_ history: [String]) {
        var offered = UserDefaults.standard.stringArray(forKey: "offeredLogs") ?? []
        for line in history {
            guard let app = line.firstMatch(of: /^heroku logs\b.*?\s(?:-a|--app)[ =]?([a-z][a-z0-9-]+)/).map({ String($0.1) }),
                  !offered.contains(app) else { continue }
            offered.append(app)
            let title = "Логи \(app)"
            if !saved.contains(where: { $0.line.contains(app) }), !taken(title, by: nil) {
                saved.append(Tool(title: title, line: "heroku logs --tail -n 1000 -a \(app)"))
            }
        }
        UserDefaults.standard.set(offered, forKey: "offeredLogs")
        store()
    }

    func remove(_ tool: Tool) { saved.removeAll { $0.id == tool.id }; store() }
    func taken(_ title: String, by tool: Tool?) -> Bool {
        title != tool?.title && (title.hasPrefix(Tool.shell.title) || saved.contains { $0.title == title })
    }
    private func store() { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: "tools") }
}

struct ToolEditor: View {
    let old: Tool?
    @EnvironmentObject private var mac: Mac
    @EnvironmentObject private var tools: Tools
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var line = ""
    @State private var folder = Project.everything
    @State private var keys: Bool?
    @State private var past: [String] = []

    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var command: String { plain(line).trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hints: [String] {
        let words = command.lowercased().split(separator: " ")
        return Array(past.filter { p in p != command && words.allSatisfy { p.lowercased().contains($0) } }.prefix(12))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Название, например «Логи сайта»", text: $title)
                    TextField("Команда", text: $line, axis: .vertical)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker("Папка", selection: $folder) {
                        ForEach(mac.projects) { Text($0.isEverything ? Mac.folder : $0.name).tag($0.name) }
                    }
                } footer: {
                    if tools.taken(name, by: old) { Text("Такое название уже занято.").foregroundStyle(.red) }
                }
                Section {
                    Toggle("Нужны пароли Mac", isOn: .init(get: { keys ?? Tool.usuallyNeedsKeys(line) }, set: { keys = $0 }))
                } footer: {
                    Text("Для команд, которые входят в сервисы, например Heroku. Если пароли на Mac заперты, Пульт сначала попросит их открыть.")
                }
                if !hints.isEmpty {
                    Section("Из истории терминала") {
                        ForEach(hints, id: \.self) { h in
                            Button { line = h } label: { Text(h).font(.callout.monospaced()).lineLimit(2) }.foregroundStyle(.primary)
                        }
                    }
                }
            }
            .navigationTitle(old == nil ? "Новая команда" : "Команда")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { save() }.disabled(name.isEmpty || command.isEmpty || tools.taken(name, by: old))
                }
            }
            .onAppear { if let old { (title, line, folder, keys) = (old.title, old.line, old.folder, old.keys) } }
            .task { past = await mac.history() }
        }
    }

    private func save() {
        let fresh = Tool(title: name, line: command, folder: folder, keys: keys)
        if let old, old != fresh { Task { await mac.close(old) } } // прежняя команда больше не нужна
        tools.put(fresh, insteadOf: old)
        dismiss()
    }
}

/// Клавиатура iPhone ставит типографские кавычки и тире, а командам нужны обычные.
func plain(_ s: String) -> String {
    var s = s
    for (a, b) in [("“", "\""), ("”", "\""), ("„", "\""), ("‘", "'"), ("’", "'"), ("—", "--"), ("…", "...")] {
        s = s.replacingOccurrences(of: a, with: b)
    }
    return s
}
