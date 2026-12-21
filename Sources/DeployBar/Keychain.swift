import Foundation
import Security

enum Keychain {
    private static func query(_ origin: URL) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "app.deploybar.mac.coolify",
         kSecAttrAccount as String: origin.absoluteString]
    }
    static func read(_ origin: URL) throws -> String? {
        var q = query(origin)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let value = result as? Data,
              let token = String(data: value, encoding: .utf8) else { throw CoolifyError.keychain(status) }
        return token
    }
    static func save(_ token: String, for origin: URL) throws {
        var q = query(origin)
        let attributes = [kSecValueData as String: Data(token.utf8)]
        var status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            q.merge(attributes) { _, value in value }
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CoolifyError.keychain(status) }
    }
}
