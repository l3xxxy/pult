import CryptoKit
import Foundation
import Security

/// SSH-ключ этого телефона. Секретная часть лежит в Keychain и телефон не покидает.
enum DeviceKey {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "pult.ssh-key",
        kSecAttrAccount: "device",
    ]

    static func load() throws -> Curve25519.Signing.PrivateKey {
        var read = query
        read[kSecReturnData] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
            return try Curve25519.Signing.PrivateKey(rawRepresentation: data)
        }
        // новый ключ создаём, только если старого точно нет, а не при любой ошибке Keychain
        guard status == errSecItemNotFound else { throw KeychainError(status: status) }

        let key = Curve25519.Signing.PrivateKey()
        var add = query
        add[kSecValueData] = key.rawRepresentation
        add[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else { throw KeychainError(status: added) }
        return key
    }

    /// Строка для ~/.ssh/authorized_keys на компьютере.
    static func publicLine() throws -> String {
        var blob = Data()
        for part in [Data("ssh-ed25519".utf8), try load().publicKey.rawRepresentation] {
            withUnsafeBytes(of: UInt32(part.count).bigEndian) { blob.append(contentsOf: $0) }
            blob.append(part)
        }
        return "ssh-ed25519 \(blob.base64EncodedString()) pult-iphone"
    }

    struct KeychainError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "Keychain не отдал ключ (код \(status))" }
    }
}
