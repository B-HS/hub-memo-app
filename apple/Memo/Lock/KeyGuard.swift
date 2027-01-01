import LocalAuthentication
import MemoKit
import SwiftUI

/// Keeps the keys of the locked memos behind the finger or the face of the user, when they want that. The keys lie in the keychain of this device,
/// and the system gives them out only after it has seen the user. When another finger or face is added, they are gone.
@Observable final class KeyGuard {
    struct Kind {
        let name: String
        let icon: IconName
    }

    /// What this device can recognize the user by.
    static var kind: Kind? {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
        return switch context.biometryType {
        case .faceID: Kind(name: "Face ID", icon: .scanFace)
        case .touchID: Kind(name: "Touch ID", icon: .fingerprintPattern)
        case .opticID: Kind(name: "Optic ID", icon: .eye)
        default: nil
        }
    }

    private(set) var isOn: Bool
    /// Whether a locked memo asks for the finger or the face at once. After the user has said no it waits for the button.
    var asksByItself: Bool { isOn && !hasRefused && Self.kind != nil }
    private var hasRefused = false
    private let name: String
    private let defaults: UserDefaults

    init(userId: String, defaults: UserDefaults) {
        name = "locked-memos-\(userId)"
        self.defaults = defaults
        isOn = defaults.bool(forKey: DeviceKey.opensWithBody)
    }

    private nonisolated static func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "net.gumyo.memo.lock", kSecAttrAccount: name, kSecUseDataProtectionKeychain: true]
    }

    /// Keeps the keys that are open now. Returns whether it worked.
    @discardableResult func keep(_ keys: [String: Data]) -> Bool {
        guard !keys.isEmpty, let data = try? JSONEncoder().encode(keys),
            let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil)
        else { return false }
        SecItemDelete(Self.query(name) as CFDictionary)
        let item = Self.query(name).merging([kSecValueData: data, kSecAttrAccessControl: access]) { $1 }
        setOn(SecItemAdd(item as CFDictionary, nil) == errSecSuccess)
        return isOn
    }

    func forget() {
        SecItemDelete(Self.query(name) as CFDictionary)
        setOn(false)
    }

    private func setOn(_ isOn: Bool) {
        self.isOn = isOn
        defaults.set(isOn, forKey: DeviceKey.opensWithBody)
    }

    /// Asks the user, and gives nothing when they say no.
    func read(reason: String) async -> [String: Data]? {
        let name = name
        let (status, data) = await Task.detached { () -> (OSStatus, Data?) in
            let context = LAContext()
            context.localizedReason = reason
            var found: CFTypeRef?
            let query = Self.query(name).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne, kSecUseAuthenticationContext: context]) { $1 }
            let status = SecItemCopyMatching(query as CFDictionary, &found)
            return (status, found as? Data)
        }.value
        hasRefused = status != errSecSuccess
        if status == errSecItemNotFound { setOn(false) }
        return data.flatMap { try? JSONDecoder().decode([String: Data].self, from: $0) }
    }

    func handleOpen() { hasRefused = false }
}
