import Foundation
import Security
import CryptoKit
import SmithCore

/// Smith's secrets on this device: the AI keys and the storage key. Each is saved as
/// a copy sealed to the Secure Enclave where there is one (see `data`), else in this
/// device's Keychain. Never synced, never in backups.
nonisolated enum Keychain {
    private static let service = "com.fastandcurious.smith"
    /// Every secret Smith saves, for "Erase everything".
    private static let accounts = ["anthropic-api-key", "openai-api-key", "gemini-api-key", "elevenlabs-api-key", "storage-key", "sync-key"]

    // Read secrets are kept in memory: a read is a file plus a Secure Enclave key
    // agreement, and the AI keys are asked for on every request and every sentence spoken.
    // Only a secret that was read is kept; "not there" is asked again each time.
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: [String: Data] = [:]

    // iPad: the data-protection keychain. Mac: that keychain needs an entitlement a
    // Personal Team build doesn't get (it fails with errSecMissingEntitlement), so
    // the Mac falls back to the login keychain, which sandboxed apps can use as is.

    private static func query(_ account: String, dataProtection: Bool) -> [String: Any] {
        var attributes: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                         kSecAttrAccount as String: account]
        if dataProtection { attributes[kSecUseDataProtectionKeychain as String] = true }
        return attributes
    }

    // Where the Secure Enclave is available (every Apple-silicon Mac and iPad),
    // a secret is saved only as a copy sealed to this device's chip
    // (SecureEnclaveVault, .device lock); the Keychain is the fallback.
    // A secret still in the Keychain from before moves over on first read.

    static func data(_ account: String) -> Data? {
        if let held = cacheLock.withLock({ cache[account] }) { return held }
        let read = stored(account)
        if let read { cacheLock.withLock { cache[account] = read } }
        return read
    }

    private static func stored(_ account: String) -> Data? {
        let file = "secret-\(account).se"
        if SecureEnclaveVault.isAvailable {
            if let sealed = try? SecureEnclaveVault.load(name: file, lock: .device) { return sealed }
            if let legacy = keychainData(account) {
                if (try? SecureEnclaveVault.store(legacy, name: file, lock: .device)) != nil { _ = keychainSet(nil, for: account) }
                return legacy
            }
            return nil
        }
        return keychainData(account)
    }

    /// Saves a typed secret (an API key), without the spaces or line breaks a paste brings
    /// along; empty removes it. False when it couldn't be saved.
    static func saveText(_ text: String?, for account: String) -> Bool {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return set(trimmed.isEmpty ? nil : Data(trimmed.utf8), for: account)
    }

    /// "Erase everything": every saved secret goes, wherever it is kept.
    static func eraseAll() {
        storageKeyLock.withLock { cachedStorageKey = nil }
        cacheLock.withLock { cache = [:] }
        for account in accounts { _ = keychainSet(nil, for: account) }
        SecureEnclaveVault.eraseAll()
    }

    @discardableResult
    static func set(_ data: Data?, for account: String) -> Bool {
        cacheLock.withLock { cache[account] = nil }
        if SecureEnclaveVault.isAvailable {
            do {
                try SecureEnclaveVault.store(data, name: "secret-\(account).se", lock: .device)
                _ = keychainSet(nil, for: account)
                return true
            } catch {
                // Fall through to the Keychain
            }
        }
        return keychainSet(data, for: account)
    }

    /// Where the secrets are kept on this device, for Settings.
    static var storageDescription: String {
        SecureEnclaveVault.isAvailable ? "Locked to this device’s Secure Enclave" : "In this device’s Keychain (no Secure Enclave)"
    }

    private static func keychainData(_ account: String) -> Data? {
        for dataProtection in [true, false] {
            var search = query(account, dataProtection: dataProtection)
            search[kSecReturnData as String] = true
            var foundItem: AnyObject?
            if SecItemCopyMatching(search as CFDictionary, &foundItem) == errSecSuccess, let secret = foundItem as? Data { return secret }
        }
        return nil
    }

    /// The last Keychain status, for the self-test.
    static var lastError: OSStatus {
        get { cacheLock.withLock { lastStatus } }
        set { cacheLock.withLock { lastStatus = newValue } }
    }
    nonisolated(unsafe) private static var lastStatus: OSStatus = errSecSuccess

    private static func keychainSet(_ data: Data?, for account: String) -> Bool {
        for dataProtection in [true, false] { SecItemDelete(query(account, dataProtection: dataProtection) as CFDictionary) }
        guard let data else { return true }
        for dataProtection in [true, false] {
            var add = query(account, dataProtection: dataProtection)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            add[kSecAttrSynchronizable as String] = false
            let status = SecItemAdd(add as CFDictionary, nil)
            lastError = status
            if status == errSecSuccess { return true }
        }
        return false
    }

    static var apiKey: String? {
        get { data("anthropic-api-key").flatMap { String(data: $0, encoding: .utf8) } }
        set { set(newValue.flatMap { key in key.isEmpty ? nil : Data(key.utf8) }, for: "anthropic-api-key") }
    }

    static var openAIKey: String? {
        get { data("openai-api-key").flatMap { String(data: $0, encoding: .utf8) } }
        set { set(newValue.flatMap { key in key.isEmpty ? nil : Data(key.utf8) }, for: "openai-api-key") }
    }

    static var geminiKey: String? {
        get { data("gemini-api-key").flatMap { String(data: $0, encoding: .utf8) } }
        set { set(newValue.flatMap { key in key.isEmpty ? nil : Data(key.utf8) }, for: "gemini-api-key") }
    }

    /// Whether a secret was ever saved under this name, readable right now or not.
    static func exists(_ account: String) -> Bool {
        if SecureEnclaveVault.exists("secret-\(account).se") { return true }
        for dataProtection in [true, false] {
            // Found, or there but not readable now (the device is locked): both mean it exists
            let status = SecItemCopyMatching(query(account, dataProtection: dataProtection) as CFDictionary, nil)
            if status == errSecSuccess || status == errSecInteractionNotAllowed { return true }
        }
        return false
    }

    /// The key that encrypts Smith's files. Made once per device.
    ///
    /// nil when a key was saved but can't be read right now (Smith started while the
    /// device was locked, say). A new key is only ever made when none was saved:
    /// making one because a read failed would leave every file unreadable for good.
    static var storageKey: SymmetricKey? {
        storageKeyLock.withLock {
            if let cached = cachedStorageKey { return cached }
            if let keyData = data("storage-key"), keyData.count == 32 {
                cachedStorageKey = SymmetricKey(data: keyData)
                return cachedStorageKey
            }
            guard !exists("storage-key") else { return nil }
            let newKey = SymmetricKey(size: .bits256)
            // Not saved: not used, or the next launch couldn't open what this one wrote
            guard set(newKey.withUnsafeBytes { Data($0) }, for: "storage-key") else { return nil }
            cachedStorageKey = newKey
            return newKey
        }
    }
    private static let storageKeyLock = NSLock()
    nonisolated(unsafe) private static var cachedStorageKey: SymmetricKey?
}
