import Foundation
import CryptoKit
import LocalAuthentication

/// Secrets locked to this device's Secure Enclave.
///
/// The Secure Enclave makes a P-256 key that never leaves the chip; Smith
/// only holds an opaque handle that works on this device's chip and nowhere
/// else. A secret is sealed to it with ECIES (a one-time P-256 key, ECDH,
/// HKDF-SHA256, AES-GCM), and only that sealed copy is saved. Copied to
/// another device, the files open nothing.
///
/// Two locks:
///  - `device`: opens without a prompt (Smith's storage key, sync key, API key)
///  - `presence`: needs Face ID / Touch ID each time; the device passcode is not
///    enough (the quick-unlock copy of the Chronicles key)
nonisolated enum SecureEnclaveVault {
    enum Lock: String { case device, presence }

    static var isAvailable: Bool { SecureEnclave.isAvailable }

    /// The presence key made before biometry-only ("se-presence.handle") allowed the
    /// device passcode; a new key under the stricter rule gets a new name.
    private static func handleURL(_ lock: Lock) -> URL {
        EncryptedFile.folder.appendingPathComponent(lock == .presence ? "se-presence-2.handle" : "se-\(lock.rawValue).handle")
    }

    /// Touch ID / Face ID is set up on this device.
    static var hasBiometry: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) }

    private static func accessControl(_ lock: Lock) throws -> SecAccessControl {
        var error: Unmanaged<CFError>?
        // Presence: the fingerprints or face enrolled now, and nothing else. The device
        // passcode is not enough (someone who knows it would get the Chronicles key),
        // and enrolling a new finger makes the sealed copy unusable.
        let flags: SecAccessControlCreateFlags = lock == .presence ? [.privateKeyUsage, .biometryCurrentSet] : [.privateKeyUsage]
        guard let control = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, flags, &error) else {
            if let error { throw error.takeRetainedValue() as Error }
            throw CocoaError(.featureUnsupported)
        }
        return control
    }

    /// The lock's key: loaded from its handle, or made (once) inside the chip.
    ///
    /// A new key is only ever made when no handle was saved. A handle that is there but
    /// can't be read right now is an error: making a new one over it would leave
    /// everything sealed to the old key unopenable for good.
    private static func key(_ lock: Lock, context: LAContext? = nil) throws -> SecureEnclave.P256.KeyAgreement.PrivateKey {
        let url = handleURL(lock)
        func saved() throws -> SecureEnclave.P256.KeyAgreement.PrivateKey? {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: Data(contentsOf: url), authenticationContext: context)
        }
        if let savedKey = try saved() { return savedKey }
        // Making the key is serialised, so two first uses can't each write a handle
        return try makeLock.withLock {
            if let savedKey = try saved() { return savedKey }
            let newKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: accessControl(lock), authenticationContext: context)
            try write(newKey.dataRepresentation, to: url)
            return newKey
        }
    }
    private static let makeLock = NSLock()

    private static func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    private static let hkdfInfo = Data("smith:se-wrap:v1".utf8)

    /// Seals with the lock's public key (no prompt needed to seal).
    static func seal(_ plaintext: Data, lock: Lock) throws -> Data {
        let recipient = try key(lock).publicKey
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: recipient)
        let wrappingKey = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephemeral.publicKey.x963Representation, sharedInfo: hkdfInfo, outputByteCount: 32)
        let sealedBox = try AES.GCM.seal(plaintext, using: wrappingKey)
        // Always there with the default 12-byte nonce; never assumed
        guard let combined = sealedBox.combined else { throw CocoaError(.coderInvalidValue) }
        return ephemeral.publicKey.x963Representation + combined
    }

    /// Opens inside the chip. With the presence lock, the system asks for Face ID / Touch ID.
    static func open(_ sealed: Data, lock: Lock, reason: String? = nil, context given: LAContext? = nil) throws -> Data {
        guard sealed.count > 65 + 28 else { throw CocoaError(.coderReadCorrupt) }
        // A context that has already been through Touch ID / Face ID isn't asked again
        let context = given ?? LAContext()
        if let reason { context.localizedReason = reason }
        let privateKey = try key(lock, context: lock == .presence ? context : nil)
        let ephemeralPublicKey = try P256.KeyAgreement.PublicKey(x963Representation: sealed.prefix(65))
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: ephemeralPublicKey)
        let wrappingKey = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephemeralPublicKey.x963Representation, sharedInfo: hkdfInfo, outputByteCount: 32)
        return try AES.GCM.open(AES.GCM.SealedBox(combined: sealed.dropFirst(65)), using: wrappingKey)
    }

    // MARK: sealed files

    static func fileURL(_ name: String) -> URL { EncryptedFile.folder.appendingPathComponent(name) }

    static func store(_ data: Data?, name: String, lock: Lock) throws {
        let url = fileURL(name)
        guard let data else { try? FileManager.default.removeItem(at: url); return }
        try write(try seal(data, lock: lock), to: url)
    }

    static func load(name: String, lock: Lock, reason: String? = nil, context: LAContext? = nil) throws -> Data? {
        guard let sealed = try? Data(contentsOf: fileURL(name)) else { return nil }
        return try open(sealed, lock: lock, reason: reason, context: context)
    }

    static func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: fileURL(name).path) }

    /// "Erase everything": every sealed secret and both key handles go.
    static func eraseAll() {
        let folder = EncryptedFile.folder
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasSuffix(".se") || name.hasSuffix(".handle") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// A short check that sealing and opening work on this device (no prompt).
    static func selfTest() -> Bool {
        guard isAvailable else { return false }
        let probe = Data("smith".utf8)
        return (try? open(seal(probe, lock: .device), lock: .device)) == probe
    }
}
