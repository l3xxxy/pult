import SwiftUI

struct SettingsView: View {
    var found: (Invite) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @AppStorage("host") private var host = ""
    @AppStorage("port") private var port = "22"
    @AppStorage("user") private var user = ""
    @AppStorage("folder") private var folder = "dev"
    @AppStorage("fontSize") private var fontSize = 14
    @State private var scanning = false
    @State private var copied = false
    @State private var confirmForget = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if Scanner.available {
                        Button { scanning = true } label: { Label("Сканировать код", systemImage: "qrcode.viewfinder") }
                    }
                } header: { Text("Подключение по QR-коду") } footer: {
                    Text("На компьютере, в папке pult, выполните tools/pair.swift. Код можно навести и обычной камерой iPhone.")
                }
                Section("Терминал") { Stepper("Размер текста: \(fontSize)", value: $fontSize, in: 9...20) }
                Section("Компьютер") {
                    field("Адрес", "имя или IP", $host)
                    field("Порт", "22", $port).keyboardType(.numberPad)
                    field("Пользователь", "имя на Mac", $user)
                    field("Папка проектов", "dev", $folder)
                }
                Section {
                    switch Result(catching: DeviceKey.publicLine) {
                    case .success(let line):
                        Text(line).font(.caption.monospaced()).textSelection(.enabled)
                        Button(copied ? "Скопировано" : "Скопировать ключ") {
                            UIPasteboard.general.string = line
                            copied = true
                        }
                    case .failure(let error):
                        Text(error.localizedDescription).foregroundStyle(.red)
                    }
                } header: {
                    Text("Ключ этого телефона, если без QR")
                } footer: {
                    Text("Добавьте строку в файл ~/.ssh/authorized_keys на компьютере. Это открытая часть ключа, её можно пересылать.")
                }
                Section {
                    Button("Забыть ключ компьютера", role: .destructive) { confirmForget = true }
                } footer: {
                    Text("Нужно, только если вы переустановили систему на компьютере.")
                }
            }
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Готово") { dismiss() } }
            .sheet(isPresented: $scanning) {
                Scanner { invite in
                    scanning = false
                    dismiss()
                    found(invite)
                }.ignoresSafeArea()
            }
            .confirmationDialog("Забыть ключ компьютера?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Забыть", role: .destructive) { HostKeyPin.forget(host: host, port: Int(port) ?? 22) }
            }
        }
    }

    private func field(_ title: String, _ prompt: String, _ value: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(prompt, text: value)
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }
}
