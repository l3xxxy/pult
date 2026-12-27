#!/usr/bin/env swift
// Показывает QR-код для подключения телефона: swift tools/pair.swift
// Код действует 5 минут и срабатывает один раз. Ключ телефона дописывается в ~/.ssh/authorized_keys.
import AppKit
import CoreImage
import CryptoKit
import Foundation
import Network

setvbuf(stdout, nil, _IOLBF, 0)
let env = ProcessInfo.processInfo.environment
func fail(_ s: String) -> Never { print(s); exit(1) }

func addresses() -> [String] {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return [] }
    defer { freeifaddrs(list) }
    var out: [String] = []
    for i in sequence(first: list!, next: { $0.pointee.ifa_next }) {
        guard let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) else { continue }
        var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        getnameinfo(a, socklen_t(a.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST)
        let ip = String(cString: name)
        if !ip.hasPrefix("127."), !ip.hasPrefix("169.254.") { out.append(ip) }
    }
    // адрес Tailscale (100.64.0.0/10) первым: он работает и вне дома
    func tail(_ ip: String) -> Bool {
        let p = ip.split(separator: ".").compactMap { Int($0) }
        return p.count == 4 && p[0] == 100 && (64...127).contains(p[1])
    }
    return out.filter(tail) + out.filter { !tail($0) }
}

let hosts = env["PULT_HOSTS"]?.components(separatedBy: ",") ?? addresses()
guard !hosts.isEmpty else { fail("Компьютер не в сети.") }
let port = env["PULT_PORT"] ?? "22"
let keyFile = env["PULT_HOST_KEY"] ?? "/etc/ssh/ssh_host_ed25519_key.pub"
guard let hostKey = (try? String(contentsOfFile: keyFile, encoding: .utf8))?.split(separator: " "), hostKey.count >= 2 else {
    fail("Нет ключа компьютера. Включите «Удалённый вход»: Системные настройки, Основные, Общий доступ.")
}
let keys = URL(fileURLWithPath: env["PULT_AUTHORIZED_KEYS"] ?? NSHomeDirectory() + "/.ssh/authorized_keys")
let secret = SymmetricKey(size: .bits256)
func sign(_ s: String) -> String { Data(HMAC<SHA256>.authenticationCode(for: Data(s.utf8), using: secret)).base64EncodedString() }

func allow(_ line: String) throws {
    let fm = FileManager.default, dir = keys.deletingLastPathComponent()
    if !fm.fileExists(atPath: dir.path) {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    if !fm.fileExists(atPath: keys.path) {
        guard fm.createFile(atPath: keys.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteNoPermission) }
    }
    let old = try String(contentsOf: keys, encoding: .utf8)
    if old.contains(line.split(separator: " ")[1]) { return }
    let file = try FileHandle(forWritingTo: keys) // дописываем, чужие ключи не трогаем
    try file.seekToEnd()
    try file.write(contentsOf: Data(((old.isEmpty || old.hasSuffix("\n") ? "" : "\n") + line + "\n").utf8))
    try file.close()
}

func answer(_ data: Data) -> (reply: [String: String], done: Bool) {
    guard let m = try? JSONDecoder().decode([String: String].self, from: data), let key = m["key"], let s = m["sign"],
          let mac = Data(base64Encoded: s),
          HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: Data(key.utf8), using: secret),
          key.range(of: "^ssh-ed25519 [A-Za-z0-9+/]{68} [A-Za-z0-9._-]{1,40}$", options: .regularExpression) != nil
    else { return (["error": "Код не подошёл. Отсканируйте свежий."], false) }
    do { try allow(key) } catch { return (["error": "Не удалось записать ключ: \(error.localizedDescription)"], false) }
    return (["sign": sign("ok " + key)], true)
}

func show(_ text: String) {
    let f = CIFilter(name: "CIQRCodeGenerator")!
    f.setValue(Data(text.utf8), forKey: "inputMessage")
    f.setValue("L", forKey: "inputCorrectionLevel")
    let image = f.outputImage!, n = Int(image.extent.width)
    if let path = env["PULT_LINK_FILE"] { try? text.write(toFile: path, atomically: true, encoding: .utf8) }
    var px = [UInt8](repeating: 255, count: n * n)
    CIContext().render(image, toBitmap: &px, rowBytes: n, bounds: image.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
    func dark(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < n && y < n && px[y * n + x] < 128 }
    for y in stride(from: -2, to: n + 2, by: 2) {
        var row = ""
        for x in -2..<(n + 2) {
            switch (dark(x, y), dark(x, y + 1)) {
            case (true, true): row += "█"
            case (true, false): row += "▀"
            case (false, true): row += "▄"
            default: row += " "
            }
        }
        print("\u{1b}[30;107m\(row)\u{1b}[0m") // чёрным по белому при любой теме терминала
    }
}

let listener = try NWListener(using: .tcp)
var wrong = 0
listener.newConnectionHandler = { c in
    c.start(queue: .main)
    c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
        let (reply, done) = answer(data ?? Data())
        let line = (try? JSONEncoder().encode(reply)) ?? Data()
        c.send(content: line, completion: .contentProcessed { _ in
            c.cancel()
            if done { print("\nТелефон подключён. Его ключ в \(keys.path)"); exit(0) }
            wrong += 1
            if wrong >= 5 { fail("\nСлишком много неверных попыток, код отменён.") }
        })
    }
}
listener.stateUpdateHandler = { s in
    if case .failed(let e) = s { fail("Не удалось открыть порт: \(e)") }
    guard case .ready = s, let door = listener.port?.rawValue else { return }
    var c = URLComponents()
    c.scheme = "pult"; c.host = "pair"
    c.queryItems = ["h": hosts.joined(separator: ","), "p": port, "u": NSUserName(), "n": Host.current().localizedName ?? "Mac",
                    "k": String(hostKey[1]), "t": secret.withUnsafeBytes { Data($0) }.base64EncodedString(), "d": String(door)]
        .sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
    show(c.url!.absoluteString)
    print("Наведите камеру iPhone на код. Он действует 5 минут и срабатывает один раз.")
}
listener.start(queue: .main)
DispatchQueue.main.asyncAfter(deadline: .now() + 300) { fail("\nВремя вышло. Запустите ещё раз.") }
dispatchMain()
