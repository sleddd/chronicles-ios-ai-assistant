import Foundation
import Security
import CryptoKit
import SmithCore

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
    static func takeLegacyReads() -> Set<String> { legacyLock.withLock { let justRead = legacyRead; legacyRead = []; return justRead } }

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
