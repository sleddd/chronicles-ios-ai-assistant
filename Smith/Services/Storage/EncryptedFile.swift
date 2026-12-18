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
        raw(name).flatMap { plain in try? JSONDecoder().decode(T.self, from: plain) }
    }

    /// Reads on top of `defaults`, so fields added in an update don't wipe saved data.
    static func read<T: Codable>(_ type: T.Type, _ name: String, defaults: T) -> T? {
        raw(name).flatMap { plain in Tolerant.decode(T.self, from: plain, defaults: defaults) }
    }

    // Two keys.
    //  - Settings (what the unlock screen needs: the account's email, the server, the
    //    lock timer) are sealed under the device's storage key.
    //  - Everything personal (the day's picture, journal summaries, memories, letters,
    //    conversation summaries, the companion questionnaire's answers and the companion
    //    formed from them) is sealed under the vault key, which is made from the
    //    Chronicles master key and exists only while Smith is unlocked. A locked Smith
    //    cannot open these files, and neither can anything else on an unlocked device.

    static let personalFiles: Set<String> = ["chronicles.smith", "journal-vault.smith", "about-you.smith",
                                             "conversations.smith", "letters.smith", "smith-cloud.smith",
                                             "reminders.smith", "memory-summary.smith", "drafts.smith", RequestLogStore.file,
                                             "companion-identity.smith", "raised-recently.smith", "recall-index.smith",
                                             "conversation-under-way.smith", "chats-to-save.smith"]
    private static let vaultLock = NSLock()
    nonisolated(unsafe) private static var vault: SymmetricKey?

    /// Set at unlock, cleared at lock.
    static func setVaultKey(_ key: SymmetricKey?) { vaultLock.withLock { vault = key } }
    static var vaultIsOpen: Bool { vaultLock.withLock { vault != nil } }

    private static func key(for name: String) -> SymmetricKey? {
        personalFiles.contains(name) ? vaultLock.withLock { vault } : Keychain.storageKey
    }

    // Each file is sealed to its own name (AES-GCM's authenticated data), so one file's sealed
    // bytes copied over another's don't open as it. Files sealed before this, without the name,
    // still open with the same key, and are sealed again (see `resealRaw`).

    /// How a file was sealed: bound to its name (as everything is written now), without the
    /// name, or (a personal file from before the vault key) under the device's storage key.
    enum SealForm { case nameBound, unbound, deviceKey }

    private static func authenticatingData(for name: String) -> Data { Data("smith:file:v2:\(name)".utf8) }

    private static func open(_ sealed: Data, _ key: SymmetricKey?, boundTo name: String?) -> Data? {
        guard let key, let sealedBox = try? AES.GCM.SealedBox(combined: sealed) else { return nil }
        if let name { return try? AES.GCM.open(sealedBox, using: key, authenticating: authenticatingData(for: name)) }
        return try? AES.GCM.open(sealedBox, using: key)
    }

    /// Until every personal file has been sealed again under the vault key, bound to its name,
    /// one still under the old device key is accepted (and sealed again). Once they all have
    /// been (`SmithSettings.vaultFilesNameBound`), it no longer is.
    static var acceptsLegacyDeviceKey: Bool {
        get { legacyLock.withLock { legacyDeviceKeyAccepted } }
        set { legacyLock.withLock { legacyDeviceKeyAccepted = newValue } }
    }
    nonisolated(unsafe) private static var legacyDeviceKeyAccepted = true

    /// The file's contents and how it was sealed; nil when it isn't there or won't open.
    private static func opened(_ name: String) -> (plain: Data, form: SealForm)? {
        guard let sealed = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        let fileKey = key(for: name)
        if let plain = open(sealed, fileKey, boundTo: name) { return (plain, .nameBound) }
        if let plain = open(sealed, fileKey, boundTo: nil) { return (plain, .unbound) }
        // A personal file from before the vault key: still under the device key. Read
        // (only while unlocked) and sealed again under the vault key.
        if personalFiles.contains(name), vaultIsOpen, acceptsLegacyDeviceKey,
           let plain = open(sealed, Keychain.storageKey, boundTo: nil) { return (plain, .deviceKey) }
        return nil
    }

    static func raw(_ name: String) -> Data? {
        guard let openedFile = opened(name) else { return nil }
        if openedFile.form != .nameBound { legacyLock.withLock { _ = legacyRead.insert(name) } }
        return openedFile.plain
    }

    private static let legacyLock = NSLock()
    nonisolated(unsafe) private static var legacyRead: Set<String> = []
    /// Files just read in an older form (and so due to be sealed again).
    static func takeLegacyReads() -> Set<String> { legacyLock.withLock { let justRead = legacyRead; legacyRead = []; return justRead } }

    /// Seals a file again, as it is now written (its key, bound to its name), with exactly the
    /// contents it has. True when the file is now in that form (it already was, or was just
    /// rewritten); false when it isn't there, won't open, or couldn't be written. A file that
    /// won't open is left exactly as it is.
    @discardableResult
    static func resealRaw(_ name: String) -> Bool {
        writeLock.withLock {
            guard let openedFile = opened(name) else { return false }
            if openedFile.form == .nameBound { return true }
            return writeSealed(openedFile.plain, name)
        }
    }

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
        let plain: Data
        do { plain = try JSONEncoder().encode(value) } catch {
            lastWriteError = "Couldn’t save \(name): \(error.localizedDescription)"
            return false
        }
        return writeLock.withLock { writeSealed(plain, name) }
    }

    /// One write (or reseal) at a time, so a reseal never puts back what a write just replaced.
    private static let writeLock = NSLock()

    /// Seals and writes; the caller holds `writeLock`.
    private static func writeSealed(_ plain: Data, _ name: String) -> Bool {
        guard let key = key(for: name) else {
            // Locked: nothing personal is written (there is nothing of it in memory to write)
            if !personalFiles.contains(name) { lastWriteError = "Smith’s storage key can’t be read right now." }
            return false
        }
        do {
            guard let sealed = try AES.GCM.seal(plain, using: key, authenticating: authenticatingData(for: name)).combined else { return false }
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
