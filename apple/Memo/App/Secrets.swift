import Foundation
import Security

/// Words that only this device may know, in its keychain. They do not go into a backup or to another device.
enum Secrets {
    private static let service = "net.gumyo.memo"

    private static func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name, kSecUseDataProtectionKeychain: true]
    }

    static func read(_ name: String) -> Data? {
        var found: CFTypeRef?
        let query = query(name).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        return SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess ? found as? Data : nil
    }

    /// Without anything it forgets what was there. Returns whether it worked.
    @discardableResult static func write(_ name: String, _ data: Data?) -> Bool {
        guard let data else { return [errSecSuccess, errSecItemNotFound].contains(SecItemDelete(query(name) as CFDictionary)) }
        let values: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query(name) as CFDictionary, values as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(query(name).merging(values) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
