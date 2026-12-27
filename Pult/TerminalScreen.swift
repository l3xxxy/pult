import SwiftTerm
import SwiftUI

struct TerminalScreen: View {
    @EnvironmentObject private var mac: Mac
    @Environment(\.scenePhase) private var phase
    @StateObject private var session: TerminalSession
    @State private var showFiles = UserDefaults.standard.string(forKey: "file") != nil // -file: только для проверки

    @State private var typing = false
    @State private var password = ""

    init(project: Project) { _session = StateObject(wrappedValue: TerminalSession(project: project)) }

    var body: some View {
        VStack(spacing: 0) {
            TerminalHost(view: session.view)
                .padding(.horizontal, 4)
                .overlay { overlay }
            keys
            Composer(session: session)
        }
        .background(.black)
        .navigationTitle(session.project.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            if session.project.tool?.line.isEmpty == false {
                Button { Task { await session.restart(mac) } } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Запустить заново")
            }
            Button { showFiles = true } label: { Image(systemName: "folder") }.accessibilityLabel("Файлы")
        }
        .alert(session.refused ? "Пароль не подошёл" : "Пароль от Mac", isPresented: $session.asksPassword) {
            SecureField("Пароль", text: $password).keyboardType(.asciiCapable) // латиница, даже если включена русская раскладка
            Button("Открыть") { answer(password) }
            Button("Отмена", role: .cancel) { answer(nil) }
        } message: {
            Text("Команде нужен вход, сохранённый на Mac, а пароли там сейчас заперты. На телефоне пароль не сохранится.")
        }
        .sheet(isPresented: $showFiles) { FilesView(project: session.project.place) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
        .onAppear { session.start(mac) }
        .onDisappear { session.stop() }
        .onChange(of: phase) { _, now in
            if now == .active { session.start(mac) } // после сна телефона связь могла оборваться
        }
    }

    private func answer(_ word: String?) {
        session.unlock(word)
        password = ""
    }

    @ViewBuilder private var overlay: some View {
        switch session.state {
        case .connecting: ProgressView("Подключаюсь…").padding().background(.thinMaterial, in: .rect(cornerRadius: 12))
        case .live: EmptyView()
        case .ended(let why):
            VStack(spacing: 12) {
                Text(why ?? "Сессия закончилась").multilineTextAlignment(.center)
                Button("Открыть снова") { session.start(mac) }.buttonStyle(.borderedProminent)
            }
            .padding(20)
            .background(.thinMaterial, in: .rect(cornerRadius: 16))
            .padding()
        }
    }

    /// Клавиши, которых нет на клавиатуре телефона, а терминалу они нужны. Справа всегда на месте кнопка самой клавиатуры.
    private var keys: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if session.project.tool != nil { key("ctrl-c", [3]) }
                    key("esc", [27])
                    key("↑", [27, 91, 65])
                    key("↓", [27, 91, 66])
                    key("⏎", [13])
                    key("tab", [9])
                    key("⇧tab", [27, 91, 90])
                    if session.project.tool == nil { key("ctrl-c", [3]) } else { key("ctrl-d", [4]) }
                    key("/", [47])
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            Button {
                if typing {
                    session.view.window?.endEditing(true) // и из терминала, и из поля сообщения
                } else {
                    _ = session.view.becomeFirstResponder()
                }
            } label: {
                Image(systemName: typing ? "keyboard.chevron.compact.down" : "keyboard")
                    .frame(width: 48, height: 36)
                    .background(Color(white: typing ? 0.32 : 0.2), in: .rect(cornerRadius: 8))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .accessibilityLabel(typing ? "Убрать клавиатуру" : "Показать клавиатуру")
        }
        .background(Color(white: 0.09))
    }

    private func key(_ title: String, _ bytes: [UInt8]) -> some View {
        Button { session.press(bytes) } label: {
            Text(title)
                .font(.callout.monospaced())
                .frame(minWidth: 44, minHeight: 36)
                .padding(.horizontal, 4)
                .background(Color(white: 0.2), in: .rect(cornerRadius: 8))
        }
        .foregroundStyle(.white)
        .disabled(session.state != .live)
    }
}

private struct TerminalHost: UIViewRepresentable {
    let view: TerminalView
    func makeUIView(context: Context) -> TerminalView { view }
    func updateUIView(_ uiView: TerminalView, context: Context) {}
}
