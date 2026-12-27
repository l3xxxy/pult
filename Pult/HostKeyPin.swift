import Citadel
import Foundation
import NIOCore
import NIOSSH

/// Запоминает ключ компьютера при первом подключении и не пускает, если потом он другой.
final class HostKeyPin: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let storeKey: String

    init(host: String, port: Int) { storeKey = Self.storeKey(host, port) }

    static func storeKey(_ host: String, _ port: Int) -> String { "hostkey.\(host):\(port)" }
    static func forget(host: String, port: Int) {
        UserDefaults.standard.removeObject(forKey: storeKey(host, port))
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let seen = String(openSSHPublicKey: hostKey)
        if let known = UserDefaults.standard.string(forKey: storeKey), known != seen {
            validationCompletePromise.fail(Changed())
            return
        }
        UserDefaults.standard.set(seen, forKey: storeKey)
        validationCompletePromise.succeed(())
    }

    struct Changed: LocalizedError {
        var errorDescription: String? {
            "Ключ компьютера изменился. Если вы его не меняли, это может быть чужой компьютер."
        }
    }
}
