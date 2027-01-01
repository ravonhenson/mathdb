import Foundation
import Observation
import Security

/// The user's own Claude Console API key: whether there is one, and where it's kept. It
/// stays in this iPad's Keychain and is sent only to Anthropic.
@MainActor
@Observable
final class ClaudeAccount {
    static let shared = ClaudeAccount()

    private(set) var isConnected = false

    /// The Keychain item's name. Scenarios use their own, so they never touch the user's key.
    @ObservationIgnored var service = "com.ravonhenson.mathdb.claude" {
        didSet { isConnected = key != nil }
    }

    init() { isConnected = key != nil }

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "api-key"]
    }

    var key: String? {
        var query = query
        query[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Checks the key with Anthropic, then keeps it. The check costs nothing.
    func connect(_ key: String) async throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        try await ClaudeClient.check(key: key)
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData] = Data(key.utf8)
        // Not in backups or on other devices.
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw ClaudeError.keychain(status) }
        isConnected = true
    }

    func disconnect() {
        SecItemDelete(query as CFDictionary)
        isConnected = key != nil
    }
}
