import CryptoKit
import Foundation
import Testing
@testable import SmithCore

/// Known-answer vectors from Chronicles' own TypeScript crypto
/// (chronicles/shared/scripts/emit-vectors.ts).
private enum Vectors {
    static let all: JSONValue = {
        let url = Bundle.module.url(forResource: "chronicles-vectors", withExtension: "json", subdirectory: "Fixtures")!
        return try! JSONValue.parse(try! Data(contentsOf: url))
    }()

    static func key(_ name: String) -> SymmetricKey {
        SymmetricKey(data: try! ChroniclesCrypto.base64Decode(all[name]!.string!))
    }
    static var masterKey: SymmetricKey { key("masterKey") }
    static var oldMasterKey: SymmetricKey { key("oldMasterKey") }
    static var post: JSONValue { all["post"]! }
    static var settings: [JSONValue] { all["settings"]!.array! }
    static var records: [JSONValue] { all["records"]!.array! }
    static var wraps: [JSONValue] { all["wrap"]!.array! }

    static var wire: EncryptedPost {
        let postWire = post["wire"]!
        return EncryptedPost(contentEncrypted: postWire["contentEncrypted"]!.string!, contentIv: postWire["contentIv"]!.string!,
                             metadataEncrypted: postWire["metadataEncrypted"]!.string!, metadataIv: postWire["metadataIv"]!.string!)
    }
}

private func raw(_ key: SymmetricKey) -> Data { key.withUnsafeBytes { Data($0) } }
private func decodedBase64(_ base64Text: String) -> Data { try! ChroniclesCrypto.base64Decode(base64Text) }

/// Flip one bit of a base64 value's last byte (the end of the GCM tag), or of byte `at`.
private func tampered(_ base64Text: String, at index: Int? = nil) -> String {
    var bytes = decodedBase64(base64Text)
    bytes[index ?? bytes.count - 1] ^= 0x01
    return bytes.base64EncodedString()
}

@Suite struct ChroniclesCryptoVectorTests {
    @Test func authSecretMatchesChronicles() throws {
        for vector in Vectors.all["authSecret"]!.array! {
            let secret = try ChroniclesCrypto.authSecret(
                password: vector["password"]!.string!, email: vector["email"]!.string!,
                iterations: vector["iterations"]!.int!, asTyped: vector["asTyped"]!.bool!)
            #expect(secret == vector["secret"]!.string!)
        }
    }

    @Test func masterKeyUnwrapsFromEveryWrap() throws {
        // Includes the as-typed (pre-normalization) wrap, which only the fallback opens
        for wrapVector in Vectors.wraps {
            let key = try ChroniclesCrypto.unwrapMasterKey(
                password: wrapVector["password"]!.string!, salt: wrapVector["salt"]!.string!, iv: wrapVector["iv"]!.string!,
                wrapped: wrapVector["wrapped"]!.string!, iterations: wrapVector["iterations"]!.int!)
            #expect(raw(key) == raw(Vectors.masterKey))
        }
    }

    @Test func wrapRefusesWrongPasswordAndBadParameters() throws {
        let wrapVector = Vectors.wraps[0]
        let salt = wrapVector["salt"]!.string!, iv = wrapVector["iv"]!.string!, wrapped = wrapVector["wrapped"]!.string!
        #expect(throws: ChroniclesCryptoError.decryptFailed) {
            try ChroniclesCrypto.unwrapMasterKey(password: "wrong", salt: salt, iv: iv, wrapped: wrapped, iterations: 600_000)
        }
        #expect(throws: ChroniclesCryptoError.invalidIterations) {
            try ChroniclesCrypto.unwrapMasterKey(password: "x", salt: salt, iv: iv, wrapped: wrapped, iterations: 599_999)
        }
        #expect(throws: ChroniclesCryptoError.invalidIterations) {
            try ChroniclesCrypto.unwrapMasterKey(password: "x", salt: salt, iv: iv, wrapped: wrapped, iterations: 2_000_001)
        }
        #expect(throws: ChroniclesCryptoError.invalidSalt) {
            try ChroniclesCrypto.unwrapMasterKey(password: "x", salt: Data(count: 15).base64EncodedString(), iv: iv, wrapped: wrapped, iterations: 600_000)
        }
    }

    @Test func nfkcComparisonUsesBytes() {
        // Canonically equal to "Café", so Swift's == would call these the same
        #expect(ChroniclesCrypto.legacyPasswordForm("Cafe\u{301}") == "Cafe\u{301}")
        #expect(ChroniclesCrypto.legacyPasswordForm("Caf\u{E9}") == nil)
        #expect(ChroniclesCrypto.legacyPasswordForm("plain ascii") == nil)
    }

    @Test func decryptsPostVector() throws {
        let postVector = Vectors.post
        let (content, metadata) = try ChroniclesCrypto.decryptPost(Vectors.wire, id: postVector["id"]!.int!, keys: [Vectors.masterKey])
        #expect(content == postVector["content"]!.string!)
        #expect(metadata == postVector["metadata"]!)
        #expect(metadata["_taxonomyId"] == 7)
        #expect(metadata["_customFields"]?["tags"] == ["walk", "river"])
    }

    @Test func encryptsPostExactlyLikeChronicles() throws {
        let postVector = Vectors.post, postWire = Vectors.wire
        let mine = try ChroniclesCrypto.encryptPost(
            content: postVector["content"]!.string!, metadataPlaintext: Data(postVector["metadataPlaintext"]!.string!.utf8),
            id: postVector["id"]!.int!, key: Vectors.masterKey, contentIV: decodedBase64(postWire.contentIv), metadataIV: decodedBase64(postWire.metadataIv))
        #expect(mine == postWire)
        // Swift's own JSON (sorted keys) differs in bytes but opens to the same value
        let viaJSONValue = try ChroniclesCrypto.encryptPost(
            content: postVector["content"]!.string!, metadata: postVector["metadata"]!, id: postVector["id"]!.int!, key: Vectors.masterKey,
            contentIV: decodedBase64(postWire.contentIv), metadataIV: decodedBase64(postWire.metadataIv))
        #expect(viaJSONValue.contentEncrypted == postWire.contentEncrypted)
        #expect(try ChroniclesCrypto.decryptPost(viaJSONValue, id: postVector["id"]!.int!, keys: [Vectors.masterKey]).metadata == postVector["metadata"]!)
    }

    @Test func decryptsAndSealsEverySetting() throws {
        #expect(Vectors.settings.count == 5)
        for settingVector in Vectors.settings {
            let key = settingVector["key"]!.string!, sealed = settingVector["sealed"]!
            #expect(settingVector["aad"]!.string! == ChroniclesCrypto.settingAAD(key))
            #expect(try ChroniclesCrypto.openSetting(key: key, sealed: sealed, keys: [Vectors.masterKey]) == settingVector["value"]!)
            let mine = try ChroniclesCrypto.sealSetting(key: key, plaintext: Data(settingVector["plaintext"]!.string!.utf8),
                                                        masterKey: Vectors.masterKey, iv: decodedBase64(sealed["iv"]!.string!))
            #expect(mine == sealed)
        }
    }

    @Test func decryptsAndSealsEveryRecord() throws {
        for recordVector in Vectors.records {
            let kind = recordVector["kind"]!.string!, id = recordVector["id"]!.string!
            let key = recordVector["key"]!.string! == "oldMasterKey" ? Vectors.oldMasterKey : Vectors.masterKey
            #expect(recordVector["aad"]!.string! == ChroniclesCrypto.recordAAD(kind: kind, id: id))
            // During a re-key every record is tried with [new, old]
            let opened = try ChroniclesCrypto.openRecord(kind: kind, id: id, payload: recordVector["payload"]!.string!,
                                                         iv: recordVector["iv"]!.string!, keys: [Vectors.masterKey, Vectors.oldMasterKey])
            #expect(opened == recordVector["record"]!)
            let mine = try ChroniclesCrypto.sealRecord(kind: kind, id: id, plaintext: Data(recordVector["plaintext"]!.string!.utf8),
                                                       key: key, iv: decodedBase64(recordVector["iv"]!.string!))
            #expect(mine == SealedRecord(payload: recordVector["payload"]!.string!, iv: recordVector["iv"]!.string!))
        }
    }

    @Test func recordIDsMatchChronicles() throws {
        let kinds = Vectors.records.map { $0["kind"]!.string! }
        #expect(kinds.contains(ChroniclesCrypto.RecordKind.topic))
        #expect(kinds.contains(ChroniclesCrypto.RecordKind.dose))
        #expect(kinds.contains(ChroniclesCrypto.RecordKind.bills))
        #expect(ChroniclesCrypto.topicRecordID(12) == Vectors.records[0]["id"]!.string!)
        #expect(try ChroniclesCrypto.doseRecordID(uuid: "3f2a9c1e-8b4d-4e7f-9a12-5c6d7e8f9a0b", date: "2026-11-25")
                == Vectors.records[1]["id"]!.string!)
        #expect(throws: ChroniclesCryptoError.invalidID) {
            try ChroniclesCrypto.doseRecordID(uuid: "3f2a9c1e-8b4d-4e7f-9a12-5c6d7e8f9a0b|x", date: "2026-11-25")
        }
    }

    @Test func oldKeyRecordNeedsOldKey() throws {
        let recordVector = Vectors.records[3]
        #expect(recordVector["key"]!.string! == "oldMasterKey")
        #expect(throws: ChroniclesCryptoError.decryptFailed) {
            try ChroniclesCrypto.openRecord(kind: recordVector["kind"]!.string!, id: recordVector["id"]!.string!, payload: recordVector["payload"]!.string!,
                                            iv: recordVector["iv"]!.string!, keys: [Vectors.masterKey])
        }
    }
}

@Suite struct ChroniclesCryptoRoundTripTests {
    let key = SymmetricKey(size: .bits256)

    @Test func postRoundTrip() throws {
        let metadata: JSONValue = ["_taxonomyId": 3, "_customFields": ["a": [1, 2.5, "x", nil, true]], "title": "Héllo / there"]
        let firstSealed = try ChroniclesCrypto.encryptPost(content: "Body ✓", metadata: metadata, id: 9, key: key)
        let secondSealed = try ChroniclesCrypto.encryptPost(content: "Body ✓", metadata: metadata, id: 9, key: key)
        #expect(firstSealed.contentIv != secondSealed.contentIv && firstSealed.contentEncrypted != secondSealed.contentEncrypted)
        let back = try ChroniclesCrypto.decryptPost(firstSealed, id: 9, keys: [SymmetricKey(size: .bits256), key])
        #expect(back.content == "Body ✓")
        #expect(back.metadata == metadata)
    }

    @Test func nonObjectMetadataOpensAsEmpty() throws {
        let sealedPost = try ChroniclesCrypto.encryptPost(content: "c", metadata: ["a", "b"], id: 1, key: key)
        #expect(try ChroniclesCrypto.decryptPost(sealedPost, id: 1, keys: [key]).metadata == .object([:]))
    }

    @Test func settingAndRecordRoundTrip() throws {
        let sealed = try ChroniclesCrypto.sealSetting(key: "displayName", value: "Henry", masterKey: key)
        #expect(sealed["v"] == 2)
        #expect(try ChroniclesCrypto.openSetting(key: "displayName", sealed: sealed, keys: [key]) == "Henry")
        let billRecord: JSONValue = ["name": "Rent", "amount": 1200, "autopay": false]
        let sealedBill = try ChroniclesCrypto.sealRecord(kind: "bills", id: "abc", record: billRecord, key: key)
        #expect(try ChroniclesCrypto.openRecord(kind: "bills", id: "abc", payload: sealedBill.payload, iv: sealedBill.iv, keys: [key]) == billRecord)
    }

    @Test func masterKeyWrapRoundTrip() throws {
        let password = "Cafe\u{301} ﬁle"
        let wrappedKey = try ChroniclesCrypto.wrapMasterKey(key, password: password, salt: Data(repeating: 9, count: 16))
        let back = try ChroniclesCrypto.unwrapMasterKey(password: password, salt: wrappedKey.salt, iv: wrappedKey.iv, wrapped: wrappedKey.wrapped, iterations: 600_000)
        #expect(raw(back) == raw(key))
    }
}

@Suite struct ChroniclesCryptoRefusalTests {
    let masterKey = Vectors.masterKey

    @Test func postBoundToIdAndOtherIV() throws {
        let postWire = Vectors.wire, id = Vectors.post["id"]!.int!
        #expect(throws: ChroniclesCryptoError.decryptFailed) { try ChroniclesCrypto.decryptPost(postWire, id: id + 1, keys: [masterKey]) }
        // Swapping the halves, or pairing with another IV, breaks both AADs
        var swapped = postWire
        swapped.contentEncrypted = postWire.metadataEncrypted; swapped.metadataEncrypted = postWire.contentEncrypted
        swapped.contentIv = postWire.metadataIv; swapped.metadataIv = postWire.contentIv
        #expect(throws: ChroniclesCryptoError.decryptFailed) { try ChroniclesCrypto.decryptPost(swapped, id: id, keys: [masterKey]) }
        // A wrong AAD on one half alone: the content opens only with the metadata IV named in its AAD
        let otherIV = Data(repeating: 1, count: 12).base64EncodedString()
        #expect(throws: ChroniclesCryptoError.decryptFailed) {
            try ChroniclesCrypto.open(ciphertext: postWire.contentEncrypted, iv: postWire.contentIv,
                                      aad: ChroniclesCrypto.postAAD(part: .content, id: id, otherIV: otherIV), keys: [masterKey])
        }
        #expect(throws: ChroniclesCryptoError.decryptFailed) { try ChroniclesCrypto.decryptPost(postWire, id: id, keys: [SymmetricKey(size: .bits256)]) }
        #expect(throws: ChroniclesCryptoError.noKeys) { try ChroniclesCrypto.decryptPost(postWire, id: id, keys: []) }
        #expect(throws: ChroniclesCryptoError.invalidID) { try ChroniclesCrypto.decryptPost(postWire, id: 0, keys: [masterKey]) }
    }

    @Test func settingBoundToKey() throws {
        let settingVector = Vectors.settings[0]
        #expect(throws: ChroniclesCryptoError.decryptFailed) {
            try ChroniclesCrypto.openSetting(key: "timezone", sealed: settingVector["sealed"]!, keys: [masterKey])
        }
        // An unbound (pre-v2) value is refused
        var sealedFields = settingVector["sealed"]!.object!
        sealedFields["v"] = nil
        #expect(throws: ChroniclesCryptoError.invalidSealedValue) {
            try ChroniclesCrypto.openSetting(key: settingVector["key"]!.string!, sealed: .object(sealedFields), keys: [masterKey])
        }
    }

    @Test func recordBoundToKindAndId() throws {
        let recordVector = Vectors.records[2]
        let payload = recordVector["payload"]!.string!, iv = recordVector["iv"]!.string!
        #expect(throws: ChroniclesCryptoError.decryptFailed) {
            try ChroniclesCrypto.openRecord(kind: "budget", id: recordVector["id"]!.string!, payload: payload, iv: iv, keys: [masterKey])
        }
        #expect(throws: ChroniclesCryptoError.decryptFailed) {
            try ChroniclesCrypto.openRecord(kind: "bills", id: "other", payload: payload, iv: iv, keys: [masterKey])
        }
    }

    @Test func tamperingFails() throws {
        let recordVector = Vectors.records[0], kind = recordVector["kind"]!.string!, id = recordVector["id"]!.string!
        let payload = recordVector["payload"]!.string!, iv = recordVector["iv"]!.string!
        for tamperedPayload in [tampered(payload), tampered(payload, at: 0)] {
            #expect(throws: ChroniclesCryptoError.decryptFailed) {
                try ChroniclesCrypto.openRecord(kind: kind, id: id, payload: tamperedPayload, iv: iv, keys: [masterKey])
            }
        }
        #expect(throws: ChroniclesCryptoError.decryptFailed) {
            try ChroniclesCrypto.openRecord(kind: kind, id: id, payload: payload, iv: tampered(iv), keys: [masterKey])
        }
        var tamperedWire = Vectors.wire
        tamperedWire.metadataEncrypted = tampered(tamperedWire.metadataEncrypted)
        #expect(throws: ChroniclesCryptoError.decryptFailed) {
            try ChroniclesCrypto.decryptPost(tamperedWire, id: Vectors.post["id"]!.int!, keys: [masterKey])
        }
    }

    @Test func base64urlRejected() throws {
        #expect(throws: ChroniclesCryptoError.invalidBase64) { try ChroniclesCrypto.base64Decode("ab-_") }
        #expect(throws: ChroniclesCryptoError.invalidBase64) { try ChroniclesCrypto.base64Decode("YQ==\n") }
        // A record whose payload is the same bytes in base64url is refused, not opened
        let recordVector = Vectors.records.first { candidate in candidate["payload"]!.string!.contains(where: { $0 == "+" || $0 == "/" }) }!
        let base64URLPayload = recordVector["payload"]!.string!.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        #expect(throws: ChroniclesCryptoError.invalidBase64) {
            try ChroniclesCrypto.openRecord(kind: recordVector["kind"]!.string!, id: recordVector["id"]!.string!, payload: base64URLPayload,
                                            iv: recordVector["iv"]!.string!, keys: [masterKey])
        }
    }
}
