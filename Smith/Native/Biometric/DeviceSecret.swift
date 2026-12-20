import Foundation
import Security
import CryptoKit
import LocalAuthentication

/// The device secret behind Face ID / Touch ID (`biometric.*` on the bridge). Chronicles
/// wraps its master key with these 32 random bytes, so unlocking takes a touch instead
/// of the password. The secret never leaves this device and is never logged.
///
/// Where it is kept:
///  - **The Keychain** (iPhone, iPad, and a Mac whose build may use the data-protection
///    keychain): a generic password, this device only, with access control
///    `.biometryCurrentSet`. Enrolling a new face or finger makes it unreadable for good.
///  - **Sealed to the Secure Enclave** (a Mac built with a Personal Team, which gets
///    `errSecMissingEntitlement` from the data-protection keychain): the secret is sealed
///    to a Secure Enclave key made with the same `.biometryCurrentSet` rule
///    (`EnclaveSealedSecret`), and only the sealed copy is saved.
/// Which one holds it is remembered in UserDefaults (the place, never the secret).
nonisolated enum DeviceSecret {
    /// The words under the Face ID / Touch ID prompt.
    static let unlockReason = "Unlock Chronicles"
    static let secretByteCount = 32

    private static let keychainService = "com.fastandcurious.smith.device-unlock"
    private static let keychainAccount = "chronicles-device-secret"
    private static let storageKey = "deviceSecret.storage"

    enum Storage: String { case keychain, enclave }

    /// The error texts the bridge answers with. Exactly `notFound` means there is no secret
    /// any more (never saved, cleared, or made unreadable by a change of face or finger):
    /// Chronicles then deletes its wrap. Every other text means "not this time" (cancelled,
    /// not recognised, locked out), and Chronicles keeps the wrap.
    enum Failure: LocalizedError, Equatable {
        case notFound
        case cancelled
        case notRecognised
        case biometryUnavailable
        case couldNotSave(OSStatus)
        case couldNotRead(OSStatus)

        var errorDescription: String? {
            switch self {
            case .notFound: return "notFound"
            case .cancelled: return "Cancelled."
            case .notRecognised: return "Not recognised."
            case .biometryUnavailable: return "Face ID or Touch ID isn't set up on this device."
            case .couldNotSave(let status): return "The secret couldn't be saved (\(status))."
            case .couldNotRead(let status): return "The secret couldn't be read (\(status))."
            }
        }
    }

    // MARK: Status

    struct Status: Equatable {
        /// The device has Face ID or Touch ID hardware.
        let available: Bool
        /// "faceID", "touchID" or "none".
        let kind: String
        /// A face or finger is enrolled, so the secret can be read.
        let enrolled: Bool

        var bridgeValue: [String: Any] { ["available": available, "kind": kind, "enrolled": enrolled] }
    }

    static func status() -> Status {
        let context = LAContext()
        var evaluationError: NSError?
        let canEvaluate = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &evaluationError)
        // biometryType is filled in by canEvaluatePolicy, enrolled or not
        let kind = kindName(context.biometryType)
        let notEnrolled = (evaluationError?.code == LAError.biometryNotEnrolled.rawValue)
        return Status(available: kind != "none" && (canEvaluate || notEnrolled),
                      kind: kind,
                      enrolled: canEvaluate)
    }

    static func kindName(_ biometryType: LABiometryType) -> String {
        switch biometryType {
        case .faceID: return "faceID"
        case .touchID: return "touchID"
        default: return "none"
        }
    }

    // MARK: Save, read, clear

    /// Makes a new secret, keeps it behind biometrics (replacing any earlier one), and
    /// returns it. Saving needs no prompt.
    static func save() throws -> Data {
        guard status().enrolled else { throw Failure.biometryUnavailable }
        var secretBytes = Data(count: secretByteCount)
        let randomStatus = secretBytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, secretByteCount, buffer.baseAddress!)
        }
        guard randomStatus == errSecSuccess else { throw Failure.couldNotSave(randomStatus) }
        clear()
        let addStatus = keychainAdd(secretBytes)
        if addStatus == errSecSuccess {
            UserDefaults.standard.set(Storage.keychain.rawValue, forKey: storageKey)
            return secretBytes
        }
        // A Mac built with a Personal Team can't use the data-protection keychain
        if addStatus == errSecMissingEntitlement, EnclaveSealedSecret.isAvailable {
            do {
                try EnclaveSealedSecret.store(secretBytes)
                UserDefaults.standard.set(Storage.enclave.rawValue, forKey: storageKey)
                return secretBytes
            } catch {
                throw Failure.couldNotSave(errSecMissingEntitlement)
            }
        }
        throw Failure.couldNotSave(addStatus)
    }

    /// Asks for Face ID / Touch ID and returns the secret. Blocks while the prompt shows:
    /// call it off the main thread.
    static func read() throws -> Data {
        switch storage {
        case .enclave:
            return try EnclaveSealedSecret.load(reason: unlockReason)
        case .keychain, nil:
            return try keychainRead()
        }
    }

    /// Deletes the secret, wherever it is kept.
    static func clear() {
        SecItemDelete(keychainQuery() as CFDictionary)
        EnclaveSealedSecret.remove()
        UserDefaults.standard.removeObject(forKey: storageKey)
    }

    private static var storage: Storage? {
        UserDefaults.standard.string(forKey: storageKey).flatMap(Storage.init(rawValue:))
    }

    // MARK: Keychain

    private static func keychainQuery() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: keychainService,
         kSecAttrAccount as String: keychainAccount,
         kSecUseDataProtectionKeychain as String: true]
    }

    private static func keychainAdd(_ secretBytes: Data) -> OSStatus {
        var creationError: Unmanaged<CFError>?
        guard let accessControl = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, &creationError) else {
            creationError?.release()
            return errSecParam
        }
        var attributes = keychainQuery()
        attributes[kSecValueData as String] = secretBytes
        attributes[kSecAttrAccessControl as String] = accessControl
        attributes[kSecAttrSynchronizable as String] = false
        return SecItemAdd(attributes as CFDictionary, nil)
    }

    private static func keychainRead() throws -> Data {
        let context = LAContext()
        context.localizedReason = unlockReason
        var search = keychainQuery()
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        search[kSecUseAuthenticationContext as String] = context
        var foundItem: AnyObject?
        let readStatus = SecItemCopyMatching(search as CFDictionary, &foundItem)
        switch readStatus {
        case errSecSuccess:
            guard let secretBytes = foundItem as? Data, secretBytes.count == secretByteCount else {
                throw Failure.couldNotRead(errSecDecode)
            }
            return secretBytes
        // A biometryCurrentSet item whose enrolment changed reads as not found too
        case errSecItemNotFound: throw Failure.notFound
        case errSecUserCanceled: throw Failure.cancelled
        case errSecAuthFailed: throw Failure.notRecognised
        default: throw Failure.couldNotRead(readStatus)
        }
    }
}

/// The Mac fallback: a secret sealed to a Secure Enclave key that only Face ID / Touch ID
/// (the enrolment of now) can use. Ported from the old SecureEnclaveVault's presence lock:
/// ECIES (a one-time P-256 key, ECDH, HKDF-SHA256, AES-GCM); the enclave key's handle and
/// the sealed secret are files in Application Support, useless on any other device.
nonisolated enum EnclaveSealedSecret {
    static var isAvailable: Bool { SecureEnclave.isAvailable }

    private static let hkdfInfo = Data("smith:device-secret:v1".utf8)

    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("DeviceUnlock", isDirectory: true)
    }
    private static var keyHandleURL: URL { folder.appendingPathComponent("enclave-key.handle") }
    private static var sealedSecretURL: URL { folder.appendingPathComponent("device-secret.sealed") }

    static func store(_ secretBytes: Data) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A new enclave key for each new secret: the old one goes with the old secret
        var creationError: Unmanaged<CFError>?
        guard let accessControl = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], &creationError) else {
            if let creationError { throw creationError.takeRetainedValue() as Error }
            throw CocoaError(.featureUnsupported)
        }
        let enclaveKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: accessControl)
        let ephemeralKey = P256.KeyAgreement.PrivateKey()
        let sharedSecret = try ephemeralKey.sharedSecretFromKeyAgreement(with: enclaveKey.publicKey)
        let wrappingKey = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: ephemeralKey.publicKey.x963Representation, sharedInfo: hkdfInfo, outputByteCount: 32)
        guard let sealedBox = try AES.GCM.seal(secretBytes, using: wrappingKey).combined else {
            throw CocoaError(.coderInvalidValue)
        }
        try enclaveKey.dataRepresentation.write(to: keyHandleURL, options: .atomic)
        try (ephemeralKey.publicKey.x963Representation + sealedBox).write(to: sealedSecretURL, options: .atomic)
    }

    /// Opens the secret inside the chip; the system asks for Touch ID first.
    static func load(reason: String) throws -> Data {
        guard let keyHandle = try? Data(contentsOf: keyHandleURL),
              let sealed = try? Data(contentsOf: sealedSecretURL) else { throw DeviceSecret.Failure.notFound }
        guard sealed.count > 65 + 28 else { throw DeviceSecret.Failure.couldNotRead(errSecDecode) }
        let context = LAContext()
        context.localizedReason = reason
        let enclaveKey: SecureEnclave.P256.KeyAgreement.PrivateKey
        do {
            enclaveKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: keyHandle, authenticationContext: context)
        } catch {
            // The enrolment changed: the key can never be used again, so the secret is gone
            throw DeviceSecret.Failure.notFound
        }
        do {
            let ephemeralPublicKey = try P256.KeyAgreement.PublicKey(x963Representation: sealed.prefix(65))
            let sharedSecret = try enclaveKey.sharedSecretFromKeyAgreement(with: ephemeralPublicKey)
            let wrappingKey = sharedSecret.hkdfDerivedSymmetricKey(
                using: SHA256.self, salt: ephemeralPublicKey.x963Representation, sharedInfo: hkdfInfo, outputByteCount: 32)
            return try AES.GCM.open(AES.GCM.SealedBox(combined: sealed.dropFirst(65)), using: wrappingKey)
        } catch let laError as LAError {
            switch laError.code {
            case .userCancel, .appCancel, .systemCancel: throw DeviceSecret.Failure.cancelled
            case .authenticationFailed: throw DeviceSecret.Failure.notRecognised
            case .biometryNotEnrolled, .biometryNotAvailable: throw DeviceSecret.Failure.biometryUnavailable
            default: throw DeviceSecret.Failure.couldNotRead(errSecAuthFailed)
            }
        } catch {
            let nsError = error as NSError
            if nsError.domain == LAErrorDomain, nsError.code == LAError.userCancel.rawValue { throw DeviceSecret.Failure.cancelled }
            throw DeviceSecret.Failure.couldNotRead(errSecAuthFailed)
        }
    }

    static func remove() {
        try? FileManager.default.removeItem(at: keyHandleURL)
        try? FileManager.default.removeItem(at: sealedSecretURL)
    }
}
