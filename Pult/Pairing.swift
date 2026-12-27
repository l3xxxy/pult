import CryptoKit
import Foundation
import Network
import SwiftUI
import VisionKit

/// Приглашение из QR-кода, который показывает tools/pair.swift на компьютере.
/// Секрет из кода по сети не передаётся: им подписан ключ телефона, поэтому подменить ключ по дороге нельзя.
struct Invite: Identifiable {
    let hosts: [String], port: Int, user: String, name: String, hostKey: String
    fileprivate let secret: SymmetricKey, door: UInt16
    var id: String { hosts.joined() + user }

    init?(_ url: URL) {
        guard url.scheme == "pult", url.host() == "pair",
              let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let v = Dictionary(q.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        guard let h = v["h"], !h.isEmpty, let p = v["p"].flatMap(Int.init), (1...65535).contains(p),
              let u = v["u"], !u.isEmpty, let k = v["k"], Data(base64Encoded: k) != nil,
              let t = v["t"].flatMap({ Data(base64Encoded: $0) }), t.count == 32,
              let d = v["d"].flatMap(UInt16.init) else { return nil }
        hosts = h.split(separator: ",").map(String.init)
        port = p; user = u; name = v["n"] ?? h; hostKey = "ssh-ed25519 " + k
        secret = SymmetricKey(data: t); door = d
    }

    /// Отдаёт компьютеру открытый ключ телефона и запоминает адрес, который ответил.
    func accept() async throws {
        let key = try DeviceKey.publicLine()
        var last: Error = Problem.silent
        for host in hosts {
            do {
                let reply = try await talk(host, ["key": key, "sign": sign(key)])
                guard reply["sign"] == sign("ok " + key) else { throw Problem.refused(reply["error"]) }
                let d = UserDefaults.standard
                d.set(host, forKey: "host"); d.set(String(port), forKey: "port"); d.set(user, forKey: "user")
                d.set(hostKey, forKey: HostKeyPin.storeKey(host, port))
                return
            } catch { last = error }
        }
        throw last
    }

    private func sign(_ s: String) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: Data(s.utf8), using: secret)).base64EncodedString()
    }

    private func talk(_ host: String, _ message: [String: String]) async throws -> [String: String] {
        let c = NWConnection(host: .init(host), port: .init(rawValue: door)!, using: .tcp)
        let line = try JSONEncoder().encode(message) + Data("\n".utf8)
        defer { c.cancel() }
        return try await withThrowingTaskGroup(of: [String: String].self) { group in
            group.addTask {
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
                        var once: CheckedContinuation<Void, Error>? = k
                        c.stateUpdateHandler = { s in
                            switch s {
                            case .ready: once?.resume(); once = nil
                            case .failed(let e): once?.resume(throwing: e); once = nil
                            case .cancelled: once?.resume(throwing: Problem.silent); once = nil
                            default: break
                            }
                        }
                        c.start(queue: .main)
                    }
                    try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
                        c.send(content: line, completion: .contentProcessed { e in
                            if let e { k.resume(throwing: e) } else { k.resume() }
                        })
                    }
                    let data = try await withCheckedThrowingContinuation { (k: CheckedContinuation<Data, Error>) in
                        c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { d, _, _, e in
                            if let d { k.resume(returning: d) } else { k.resume(throwing: e ?? Problem.silent) }
                        }
                    }
                    return try JSONDecoder().decode([String: String].self, from: data)
                } onCancel: { c.cancel() }
            }
            group.addTask { try await Task.sleep(for: .seconds(4)); throw Problem.silent }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    enum Problem: LocalizedError {
        case silent, refused(String?)
        var errorDescription: String? {
            switch self {
            case .silent: "Компьютер не ответил. Телефон и компьютер должны быть в одной сети, а окно с кодом открыто."
            case .refused(let why): why ?? "Компьютер не принял код. Запустите его заново."
            }
        }
    }
}

/// Сканер QR-кода внутри приложения. Обычная камера iPhone тоже подойдёт.
struct Scanner: UIViewControllerRepresentable {
    let found: (Invite) -> Void
    static var available: Bool { DataScannerViewController.isSupported }

    func makeCoordinator() -> Delegate { Delegate(found) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let c = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: DataScannerViewController, context: Context) { try? c.startScanning() }
    static func dismantleUIViewController(_ c: DataScannerViewController, coordinator: Delegate) { c.stopScanning() }

    final class Delegate: NSObject, DataScannerViewControllerDelegate {
        private var found: ((Invite) -> Void)?
        init(_ found: @escaping (Invite) -> Void) { self.found = found }
        func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in items {
                if let url = code.payloadStringValue.flatMap(URL.init(string:)), let invite = Invite(url) {
                    found?(invite); found = nil
                }
            }
        }
    }
}
