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
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        if dataProtection { q[kSecUseDataProtectionKeychain as String] = true }
        return q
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
        let t = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return set(t.isEmpty ? nil : Data(t.utf8), for: account)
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
        for dp in [true, false] {
            var q = query(account, dataProtection: dp)
            q[kSecReturnData as String] = true
            var out: AnyObject?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data { return d }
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
        for dp in [true, false] { SecItemDelete(query(account, dataProtection: dp) as CFDictionary) }
        guard let data else { return true }
        for dp in [true, false] {
            var add = query(account, dataProtection: dp)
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
        set { set(newValue.flatMap { $0.isEmpty ? nil : Data($0.utf8) }, for: "anthropic-api-key") }
    }

    static var openAIKey: String? {
        get { data("openai-api-key").flatMap { String(data: $0, encoding: .utf8) } }
        set { set(newValue.flatMap { $0.isEmpty ? nil : Data($0.utf8) }, for: "openai-api-key") }
    }

    static var geminiKey: String? {
        get { data("gemini-api-key").flatMap { String(data: $0, encoding: .utf8) } }
        set { set(newValue.flatMap { $0.isEmpty ? nil : Data($0.utf8) }, for: "gemini-api-key") }
    }

    /// Whether a secret was ever saved under this name, readable right now or not.
    static func exists(_ account: String) -> Bool {
        if SecureEnclaveVault.exists("secret-\(account).se") { return true }
        for dp in [true, false] {
            // Found, or there but not readable now (the device is locked): both mean it exists
            let status = SecItemCopyMatching(query(account, dataProtection: dp) as CFDictionary, nil)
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
            if let k = cachedStorageKey { return k }
            if let d = data("storage-key"), d.count == 32 {
                cachedStorageKey = SymmetricKey(data: d)
                return cachedStorageKey
            }
            guard !exists("storage-key") else { return nil }
            let k = SymmetricKey(size: .bits256)
            // Not saved: not used, or the next launch couldn't open what this one wrote
            guard set(k.withUnsafeBytes { Data($0) }, for: "storage-key") else { return nil }
            cachedStorageKey = k
            return k
        }
    }
    private static let storageKeyLock = NSLock()
    nonisolated(unsafe) private static var cachedStorageKey: SymmetricKey?
}

/// Smith's files: JSON, sealed with AES-GCM (see "Two keys" below), protected on the
/// iPad until the device is first unlocked after a restart, and left out of backups.
nonisolated enum EncryptedFile {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var url = base.appendingPathComponent("Smith", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
        return url
    }

    static func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        raw(name).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    /// Reads on top of `defaults`, so fields added in an update don't wipe saved data.
    static func read<T: Codable>(_ type: T.Type, _ name: String, defaults: T) -> T? {
        raw(name).flatMap { Tolerant.decode(T.self, from: $0, defaults: defaults) }
    }

    // Two keys.
    //  - Settings (what the unlock screen needs: the account's email, the server, the
    //    lock timer) are sealed under the device's storage key.
    //  - Everything personal (the day's picture, journal summaries, memories, letters,
    //    conversation summaries) is sealed under the vault key, which is made from the
    //    Chronicles master key and exists only while Smith is unlocked. A locked Smith
    //    cannot open these files, and neither can anything else on an unlocked device.

    static let personalFiles: Set<String> = ["chronicles.smith", "journal-vault.smith", "about-you.smith",
                                             "conversations.smith", "letters.smith", "smith-cloud.smith",
                                             "reminders.smith", "memory-summary.smith", RequestLogStore.file]
    private static let vaultLock = NSLock()
    nonisolated(unsafe) private static var vault: SymmetricKey?

    /// Set at unlock, cleared at lock.
    static func setVaultKey(_ key: SymmetricKey?) { vaultLock.withLock { vault = key } }
    static var vaultIsOpen: Bool { vaultLock.withLock { vault != nil } }

    private static func key(for name: String) -> SymmetricKey? {
        personalFiles.contains(name) ? vaultLock.withLock { vault } : Keychain.storageKey
    }

    private static func open(_ sealed: Data, _ key: SymmetricKey?) -> Data? {
        guard let key, let box = try? AES.GCM.SealedBox(combined: sealed) else { return nil }
        return try? AES.GCM.open(box, using: key)
    }

    static func raw(_ name: String) -> Data? {
        guard let sealed = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        if let plain = open(sealed, key(for: name)) { return plain }
        // A personal file from before the vault key: still under the device key. Read
        // once (only while unlocked) and saved again under the vault key by the caller.
        if personalFiles.contains(name), vaultIsOpen, let plain = open(sealed, Keychain.storageKey) {
            legacyLock.withLock { _ = legacyRead.insert(name) }
            return plain
        }
        return nil
    }

    private static let legacyLock = NSLock()
    nonisolated(unsafe) private static var legacyRead: Set<String> = []
    /// Personal files just read under the old device key (and so due to be saved again).
    static func takeLegacyReads() -> Set<String> { legacyLock.withLock { let r = legacyRead; legacyRead = []; return r } }

    /// False while the storage key can't be read: nothing can be opened, and nothing may be saved.
    static var isAvailable: Bool { Keychain.storageKey != nil }

    static func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
    }

    /// The last save that didn't reach the disk (nil once a save works again), shown
    /// in the banner so a change that wasn't kept is never silent.
    static var lastWriteError: String? {
        get { errorLock.withLock { writeError } }
        set { errorLock.withLock { writeError = newValue } }
    }
    private static let errorLock = NSLock()
    nonisolated(unsafe) private static var writeError: String?

    /// Whether the file is there, opens, and decodes. A file that is there but doesn't
    /// decode must never be treated as empty: see `SmithStore.openVault`.
    enum Loaded<T> { case missing, unreadable, value(T) }

    static func load<T: Codable>(_ type: T.Type, _ name: String, defaults: T? = nil) -> Loaded<T> {
        guard exists(name) else { return .missing }
        guard let plain = raw(name) else { return .unreadable }
        let value: T? = if let defaults { Tolerant.decode(T.self, from: plain, defaults: defaults) } else { try? JSONDecoder().decode(T.self, from: plain) }
        return value.map(Loaded.value) ?? .unreadable
    }

    @discardableResult
    static func write<T: Encodable>(_ value: T, _ name: String) -> Bool {
        guard let key = key(for: name) else {
            // Locked: nothing personal is written (there is nothing of it in memory to write)
            if !personalFiles.contains(name) { lastWriteError = "Smith’s storage key can’t be read right now." }
            return false
        }
        do {
            let plain = try JSONEncoder().encode(value)
            guard let sealed = try AES.GCM.seal(plain, using: key).combined else { return false }
            let url = folder.appendingPathComponent(name)
            #if os(iOS)
            try sealed.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try sealed.write(to: url, options: .atomic)
            #endif
            lastWriteError = nil
            return true
        } catch {
            lastWriteError = "Couldn’t save \(name): \(error.localizedDescription)"
            return false
        }
    }

    static func delete(_ name: String) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
    }
}

/// The AI Smith uses. With "Use the AI chosen in Chronicles" on (the default), the
/// provider, model and keys selected in Chronicles (In-App AI), held in memory only while
/// unlocked. Otherwise, or when Chronicles has no AI set up, Smith's own choice (Settings → AI).
nonisolated enum APIKeys {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var chronicles: ChroniclesAI?
    nonisolated(unsafe) private static var preferChronicles = true

    static func setChroniclesAI(_ ai: ChroniclesAI?) { lock.withLock { chronicles = ai } }
    static func setPreferChronicles(_ on: Bool) { lock.withLock { preferChronicles = on } }

    /// Chronicles' selection, when Smith is following it right now.
    static var followed: ChroniclesAI? { lock.withLock { preferChronicles ? chronicles : nil } }

    /// Using the Anthropic key from Chronicles.
    static var usingChronicles: Bool { followed?.provider == .anthropic }

    /// Who answers right now: Chronicles' choice, or Smith's own.
    static func provider(_ settings: SmithSettings) -> AIProvider {
        followed?.aiProvider ?? settings.aiProvider
    }

    /// The Anthropic key: Chronicles' (when it uses Anthropic), else the one saved in Smith.
    static func current() -> String? {
        if let ai = followed, ai.provider == .anthropic { return ai.apiKey }
        return Keychain.apiKey
    }

    /// The key saved in Smith for one of its own choices (OpenAI and Gemini: the one saved in Smith).
    static func key(for provider: AIProvider) -> String? {
        switch provider {
        case .anthropic: current()
        case .openai: Keychain.openAIKey
        case .gemini: Keychain.geminiKey
        case .bedrock: followed?.bedrock?.isComplete == true ? "chronicles" : nil
        }
    }

    /// Whether there is what's needed to ask the AI right now.
    static func ready(_ settings: SmithSettings) -> Bool {
        followed != nil || key(for: settings.aiProvider) != nil
    }

    /// The judgment model for attuned replies: GPT-5.5 on the same OpenAI key the replies use.
    /// nil when replies aren't coming from OpenAI (the architecture is validated there only).
    static func judgmentTransport(_ settings: SmithSettings) -> ClaudeTransport? {
        let model = Attunement.judgmentModel(settings.judgmentModel)
        if let ai = followed {
            guard ai.provider == .openai else { return nil }
            return OpenAICompatibleTransport(provider: .openai, apiKey: { ai.apiKey }, model: { model })
        }
        guard settings.aiProvider == .openai, Keychain.openAIKey != nil else { return nil }
        return OpenAICompatibleTransport(provider: .openai, apiKey: { Keychain.openAIKey }, model: { model })
    }

    /// Where every request to the AI goes. Decided when each request is made, so Chronicles'
    /// choice is followed as soon as it arrives (and dropped when Smith locks).
    static func transport(_ settings: SmithSettings) -> ClaudeTransport {
        ChosenTransport(own: settings.aiProvider, openAIModel: settings.openAIModel, geminiModel: settings.geminiModel)
    }

    private struct ChosenTransport: ClaudeTransport {
        let own: AIProvider
        let openAIModel: String
        let geminiModel: String

        func stream(_ request: ClaudeRequest) -> AsyncThrowingStream<SSEEvent, Error> { resolved().stream(request) }

        func resolved() -> ClaudeTransport {
            if let ai = APIKeys.followed {
                switch ai.provider {
                case .anthropic:
                    return URLSessionTransport(apiKey: { APIKeys.current() }, fallbackKey: { APIKeys.fallback() })
                case .openai:
                    return OpenAICompatibleTransport(provider: .openai, apiKey: { ai.apiKey }, model: { ai.model })
                case .bedrock:
                    return BedrockTransport(credentials: { ai.bedrock }, model: { ai.model })
                }
            }
            switch own {
            case .anthropic, .bedrock:
                return URLSessionTransport(apiKey: { APIKeys.current() }, fallbackKey: { APIKeys.fallback() })
            case .openai:
                let model = openAIModel
                return OpenAICompatibleTransport(provider: .openai, apiKey: { Keychain.openAIKey }, model: { model })
            case .gemini:
                let model = geminiModel
                return OpenAICompatibleTransport(provider: .gemini, apiKey: { Keychain.geminiKey }, model: { model })
            }
        }
    }

    /// The key saved in Smith, when `current()` is Chronicles' key: tried if that one is turned down.
    static func fallback() -> String? {
        usingChronicles ? Keychain.apiKey : nil
    }
}
