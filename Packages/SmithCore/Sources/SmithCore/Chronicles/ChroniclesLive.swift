import Foundation
import CryptoKit

// Smith as a Chronicles app: sign in with the Chronicles password, read and
// write through the public API with an assistant session, encrypting and
// decrypting on the device. The master key and the session token live only in
// memory (`ChroniclesSession`); nothing here writes either to disk.

// MARK: - Transport

public struct HTTPResponse: Sendable {
    public var status: Int
    public var body: JSONValue
    public init(status: Int, body: JSONValue) { self.status = status; self.body = body }
}

/// One HTTP call. The real one uses URLSession; tests use a fake Chronicles.
public protocol ChroniclesTransport: Sendable {
    func send(method: String, path: String, body: JSONValue?, token: String?) async throws -> HTTPResponse
}

public struct URLSessionChroniclesTransport: ChroniclesTransport {
    public let baseURL: URL
    let session: URLSession
    public init(baseURL: URL, session: URLSession = URLSessionChroniclesTransport.privateSession) { self.baseURL = baseURL; self.session = session }

    /// No cache, no cookies, no saved credentials: the shared session would keep
    /// answers (and the requests' Authorization headers) in a cache file on disk.
    public static let privateSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration)
    }()

    public func send(method: String, path: String, body: JSONValue?, token: String?) async throws -> HTTPResponse {
        try await send(method: method, path: path, body: body, token: token, retriesLeft: 2)
    }

    private func send(method: String, path: String, body: JSONValue?, token: String?, retriesLeft: Int) async throws -> HTTPResponse {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw ChroniclesError.badURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("Smith/1.0", forHTTPHeaderField: "user-agent")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
        if let body { request.httpBody = try body.encoded(sortedKeys: false) }
        // Never keep or send cookies: an assistant session is a Bearer token only
        request.httpShouldHandleCookies = false
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = data.isEmpty ? JSONValue.null : ((try? JSONValue.parse(data)) ?? .string(String(data: data, encoding: .utf8) ?? ""))
        if status == 429, let retryAfter = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "retry-after"),
           let retrySeconds = Double(retryAfter), retrySeconds.isFinite, retrySeconds <= 5, retriesLeft > 0 {
            // A short wait at least, and only a couple of tries: a server that keeps
            // answering "retry after 0" must not keep this going for ever
            try await Task.sleep(for: .seconds(max(0.5, retrySeconds)))
            return try await send(method: method, path: path, body: body, token: token, retriesLeft: retriesLeft - 1)
        }
        return HTTPResponse(status: status, body: json)
    }
}

public enum ChroniclesError: LocalizedError, Equatable {
    case badURL
    case signInFailed(String)
    case locked
    case refused(String)
    case server(Int, String)
    case notFound(String)
    case missingTopic(String)
    /// 429: the day's entries are used up, or Chronicles' list of changes the app made is full.
    case limit(String)
    /// 409: Chronicles is moving the journal to a new key; try again once it's done.
    case rekeying(String)
    /// The journal is under a new key now: the key in memory no longer opens it.
    case keyChanged

    /// For the model: says what kind of failure it was, never the server's own text
    /// (that text would be the server writing into Smith's instructions).
    public var forModel: String {
        switch self {
        case .locked: "Smith is locked; they need to unlock first."
        case .refused: "Chronicles didn't allow that."
        case .notFound: "That wasn't found in Chronicles."
        case .missingTopic(let topicName): "There's no \(topicName) topic in their Chronicles yet."
        case .limit: "Chronicles has had as many changes as it takes for now."
        case .rekeying, .keyChanged: "Chronicles is busy changing its key; try again later."
        case .badURL, .signInFailed, .server: "Chronicles couldn't be reached."
        }
    }

    public var errorDescription: String? {
        switch self {
        case .badURL: "The Chronicles address in Settings isn’t valid."
        case .signInFailed(let message): message
        case .locked: "Smith is locked. Unlock with your Chronicles password."
        case .refused(let message): message
        case .server(let statusCode, let message): "Chronicles answered \(statusCode): \(message)"
        case .notFound(let message): message
        case .missingTopic(let topicName): "Your Chronicles has no \(topicName) topic yet. Open Chronicles once to create it."
        case .limit(let message): message
        case .rekeying(let message): message
        case .keyChanged: "Chronicles moved your journal to a new key. Unlock with your password to carry on."
        }
    }
}

// MARK: - Session (memory only)

/// An unlocked connection: the assistant session token and the master key. Memory only.
public struct ChroniclesSession: Sendable {
    public let email: String
    public let token: String
    let keys: [SymmetricKey]
    public init(email: String, token: String, keys: [SymmetricKey]) { self.email = email; self.token = token; self.keys = keys }
    var key: SymmetricKey { keys[0] }
    /// The key Smith's saved files are sealed under while this account is unlocked:
    /// made from the master key, so the files open only when Smith itself is unlocked
    /// (not merely the device), and never for another account.
    public var vaultKey: SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: keys[0], salt: Data("smith:vault:v1".utf8),
                               info: Data(ChroniclesCrypto.normalizeEmail(email).utf8), outputByteCount: 32)
    }

    /// The raw key, only to seal it to the Secure Enclave for a quick unlock.
    public var keyData: Data { keys[0].withUnsafeBytes { Data($0) } }

    /// Is this session still good? (Revoked, idle, expired, or the app switched off in Chronicles → false.)
    public func isAlive(_ client: ChroniclesClient) async -> Bool {
        (try? await client.call("GET", "/api/auth/me", nil, self)) != nil
    }

    /// The same check, saying why it failed: `ChroniclesError.locked` means the session
    /// has ended; anything else (offline, a busy server, a re-key under way) means
    /// it couldn't be asked just now, and the session may still be good.
    public func checkAlive(_ client: ChroniclesClient) async throws {
        try await client.call("GET", "/api/auth/me", nil, self)
    }
}

public enum SignInResult: Sendable {
    case unlocked(ChroniclesSession)
    /// Two-factor: ask for the code, then call `finishTwoFactor`.
    case needsCode(pendingToken: String)
}

public struct ChroniclesClient: Sendable {
    public let transport: ChroniclesTransport
    public init(transport: ChroniclesTransport) { self.transport = transport }

    // MARK: sign-in

    public func signIn(email: String, password: String) async throws -> SignInResult {
        let secret = try ChroniclesCrypto.authSecret(password: password, email: email)
        var response = try await transport.send(method: "POST", path: "/api/auth/login",
                                         body: ["email": .string(email), "authSecret": .string(secret), "client": "smith"], token: nil)
        // Older accounts: the sign-in secret was made from the password as typed
        if response.status == 401, let legacy = ChroniclesCrypto.legacyPasswordForm(password) {
            let legacySecret = try ChroniclesCrypto.authSecret(password: legacy, email: email, asTyped: true)
            response = try await transport.send(method: "POST", path: "/api/auth/login",
                                         body: ["email": .string(email), "authSecret": .string(legacySecret), "client": "smith"], token: nil)
        }
        if response.status == 200, response.body["requires2FA"]?.bool == true, let pending = response.body["pendingToken"]?.string {
            return .needsCode(pendingToken: pending)
        }
        return .unlocked(try session(from: response, email: email, password: password))
    }

    public func finishTwoFactor(pendingToken: String, code: String, email: String, password: String) async throws -> ChroniclesSession {
        let response = try await transport.send(method: "POST", path: "/api/auth/login/2fa",
                                         body: ["pendingToken": .string(pendingToken), "code": .string(code), "client": "smith"], token: nil)
        return try session(from: response, email: email, password: password)
    }

    func session(from response: HTTPResponse, email: String, password: String) throws -> ChroniclesSession {
        guard response.status == 200 else {
            let serverMessage = response.body["error"]?.string ?? "Sign-in failed."
            throw ChroniclesError.signInFailed(response.status == 401 ? "That email or password didn’t work." : serverMessage)
        }
        guard let token = response.body["token"]?.string, let encryption = response.body["encryption"],
              let salt = encryption["kekSalt"]?.string, let wrapped = encryption["encryptedMasterKey"]?.string,
              let iv = encryption["kekWrapIv"]?.string, let iterations = encryption["kekIterations"]?.int else {
            throw ChroniclesError.signInFailed("Chronicles didn’t send what Smith needs. Is the Chronicles AI app switched on?")
        }
        let masterKey = try ChroniclesCrypto.unwrapMasterKey(password: password, salt: salt, iv: iv, wrapped: wrapped, iterations: iterations)
        return ChroniclesSession(email: email, token: token, keys: [masterKey])
    }

    public func signOut(_ session: ChroniclesSession) async {
        _ = try? await transport.send(method: "POST", path: "/api/auth/logout", body: [:], token: session.token)
    }

    // MARK: calls

    @discardableResult
    func call(_ method: String, _ path: String, _ body: JSONValue? = nil, _ session: ChroniclesSession, allow: Set<Int> = [200, 201]) async throws -> HTTPResponse {
        let response = try await transport.send(method: method, path: path, body: body, token: session.token)
        if response.status == 401 { throw ChroniclesError.locked }
        if response.status == 403 { throw ChroniclesError.refused(response.body["error"]?.string ?? "Not allowed.") }
        // Not worth retrying soon: the day's limit, or the change list needs clearing in Chronicles
        if response.status == 429 { throw ChroniclesError.limit(response.body["error"]?.string ?? "Chronicles asked the app to slow down.") }
        // Moving to a new key: everything waits until it's done
        if response.status == 409, let message = response.body["error"]?.string, message.localizedCaseInsensitiveContains("new key") { throw ChroniclesError.rekeying(message) }
        if response.status == 404, !allow.contains(404) { throw ChroniclesError.notFound(response.body["error"]?.string ?? "Not found.") }
        guard allow.contains(response.status) else { throw ChroniclesError.server(response.status, response.body["error"]?.string ?? "") }
        return response
    }
}

// MARK: - Reading

/// A decrypted entry, held in memory while unlocked.
public struct LiveEntry: Sendable, Equatable {
    public var id: Int
    public var content: String
    public var metadata: JSONValue
    public var createdAt: String
    public var updatedAt: String
    public init(id: Int, content: String, metadata: JSONValue, createdAt: String, updatedAt: String) {
        self.id = id; self.content = content; self.metadata = metadata; self.createdAt = createdAt; self.updatedAt = updatedAt
    }
}

extension ChroniclesClient {
    func decryptEntry(_ row: JSONValue, _ session: ChroniclesSession) -> LiveEntry? {
        guard let id = row["id"]?.int, let contentEncrypted = row["contentEncrypted"]?.string, let contentIV = row["contentIv"]?.string,
              let metadataEncrypted = row["metadataEncrypted"]?.string, let metadataIV = row["metadataIv"]?.string else { return nil }
        let post = EncryptedPost(contentEncrypted: contentEncrypted, contentIv: contentIV, metadataEncrypted: metadataEncrypted, metadataIv: metadataIV)
        guard let (content, metadata) = try? ChroniclesCrypto.decryptPost(post, id: id, keys: session.keys) else { return nil }
        return LiveEntry(id: id, content: content, metadata: metadata,
                         createdAt: metadata["_createdAt"]?.string ?? row["createdAt"]?.string ?? "",
                         updatedAt: row["updatedAt"]?.string ?? "")
    }

    /// Rows that should open but don't mean the key changed (a re-key finished):
    /// never let them silently drop out of Smith's picture of the day.
    func openAll(_ rows: [JSONValue], _ session: ChroniclesSession) throws -> [LiveEntry] {
        var openedEntries: [LiveEntry] = []
        var failed = 0
        for row in rows {
            if let openedEntry = decryptEntry(row, session) { openedEntries.append(openedEntry) } else if row["contentEncrypted"]?.string != nil { failed += 1 }
        }
        if failed > 0, failed * 4 >= rows.count || openedEntries.isEmpty { throw ChroniclesError.keyChanged }
        return openedEntries
    }

    public func allEntries(_ session: ChroniclesSession) async throws -> (entries: [LiveEntry], cursor: String?) {
        let cursor = try await call("GET", "/api/entries/cursor", nil, session).body["cursor"]?.string
        var loadedEntries: [LiveEntry] = []
        var offset = 0
        var pages = 0
        while true {
            pages += 1
            guard pages <= Self.maxPages else { throw ChroniclesError.server(0, "Chronicles kept sending more pages than Smith will read.") }
            let response = try await call("GET", "/api/entries?v=2&limit=2000&offset=\(offset)", nil, session)
            let rows = response.body["entries"]?.array ?? []
            loadedEntries += try openAll(rows, session)
            offset += rows.count
            if response.body["more"]?.bool != true || rows.isEmpty { break }
        }
        return (loadedEntries, cursor)
    }

    public enum Changes: Sendable { case reset, changed(entries: [LiveEntry], deleted: [Int], cursor: String) }

    public func changes(since cursor: String, _ session: ChroniclesSession) async throws -> Changes {
        let response = try await call("GET", "/api/entries/changes?since=\(cursor)", nil, session)
        if response.body["reset"]?.bool == true { return .reset }
        return .changed(entries: try openAll(response.body["entries"]?.array ?? [], session),
                        deleted: (response.body["deleted"]?.array ?? []).compactMap(\.int),
                        cursor: response.body["cursor"]?.string ?? cursor)
    }

    /// One entry, or nil when it's gone or hidden from AI (the server answers 404 for both).
    public func entry(id: Int, _ session: ChroniclesSession) async throws -> LiveEntry? {
        let response = try await call("GET", "/api/entries/\(id)", nil, session, allow: [200, 404])
        return response.status == 200 ? decryptEntry(response.body, session) : nil
    }

    public func visibleIDs(_ session: ChroniclesSession) async throws -> Set<Int> {
        Set((try await call("GET", "/api/entries/visible-ids", nil, session).body["ids"]?.array ?? []).compactMap(\.int))
    }

    /// `sealed`: the name was opened with the account's key, which binds it to this id.
    /// A readable name is the server's word alone, so once the account has any sealed
    /// topic, readable ones are left out: otherwise the server could call the Journal
    /// topic "Smith memories" (or "Task") and have its entries read as something
    /// that is sent to the model.
    public func topics(_ session: ChroniclesSession) async throws -> [(id: Int, name: String, sealed: Bool, icon: String?)] {
        let rows = try await call("GET", "/api/topics", nil, session).body.array ?? []
        let anySealed = rows.contains { $0["payload"]?.string != nil }
        // Each sealed name is opened once
        var topicList: [(id: Int, name: String, sealed: Bool, icon: String?)] = []
        for row in rows {
            guard let id = row["id"]?.int else { continue }
            if let payload = row["payload"]?.string, let iv = row["iv"]?.string,
               let record = try? ChroniclesCrypto.openRecord(kind: ChroniclesCrypto.RecordKind.topic, id: ChroniclesCrypto.topicRecordID(id), payload: payload, iv: iv, keys: session.keys) {
                topicList.append((id, record["name"]?.string ?? "", true, record["icon"]?.string))
            } else if !anySealed, let name = row["name"]?.string {
                topicList.append((id, name, false, row["icon"]?.string))
            }
        }
        // Sealed topics, and none of them opens: the key changed
        if anySealed, !topicList.contains(where: \.sealed) { throw ChroniclesError.keyChanged }
        return topicList
    }

    /// The settings an assistant session can read, opened. Sealed ones are decrypted; plain ones passed through.
    public func settings(_ session: ChroniclesSession) async throws -> [String: JSONValue] {
        let rows = try await call("GET", "/api/settings", nil, session).body.array ?? []
        var openedSettings: [String: JSONValue] = [:]
        for row in rows {
            guard let key = row["key"]?.string, let value = row["value"] else { continue }
            if value["ciphertext"] != nil, value["iv"] != nil {
                if let opened = try? ChroniclesCrypto.openSetting(key: key, sealed: value, keys: session.keys) { openedSettings[key] = opened }
            } else if key == "accentColor", let colour = value.string, ChroniclesLiveSync.accentHex(colour) != nil {
                // The accent colour (Settings → Theme): Chronicles keeps it readable. Only a hex
                // colour is taken; it decides nothing but how things look
                openedSettings[key] = value
            } else if key == Self.readablePrivacyKey {
                // The one setting meant to be readable: the server's own copy of the
                // "Don't share with AI" choices, which can only add to what is hidden.
                // Everything else Smith reads (the name, habits, goal categories, the home
                // city, the AI key) Chronicles stores sealed only, so a readable value
                // for any of them is the server's own words and is not believed.
                openedSettings[key] = value
            }
        }
        return openedSettings
    }

    /// A list that is still "not finished" after this many pages isn't a real list.
    static let maxPages = 500

    /// The "Don't share with AI" choices, sealed with the account's key (what Smith believes).
    static let sealedPrivacyKey = "aiPrivacySealed"
    /// The server's readable copy of them (it can only add to what is hidden).
    static let readablePrivacyKey = "aiPrivacy"


    /// Dose records (last ~60 days are kept later), or [] when doses are kept from AI.
    public func doses(_ session: ChroniclesSession) async throws -> [JSONValue] {
        let response: HTTPResponse
        do { response = try await call("GET", "/api/doses/all", nil, session) } catch ChroniclesError.refused { return [] }
        return (response.body["records"]?.array ?? []).compactMap { row in
            guard let id = row["id"]?.string, let date = row["date"]?.string, let payload = row["payload"]?.string, let iv = row["iv"]?.string,
                  let recordID = try? ChroniclesCrypto.doseRecordID(uuid: id, date: date),
                  var doseRecord = try? ChroniclesCrypto.openRecord(kind: ChroniclesCrypto.RecordKind.dose, id: recordID, payload: payload, iv: iv, keys: session.keys).object
            else { return nil }
            doseRecord["id"] = .string(id); doseRecord["date"] = .string(date)
            return .object(doseRecord)
        }
    }

    /// Bills (decrypted, with their ids), or [] when bills are kept from AI.
    public func bills(_ session: ChroniclesSession) async throws -> [JSONValue] {
        var billRecords: [JSONValue] = []
        var offset = 0
        var pages = 0
        while true {
            pages += 1
            guard pages <= Self.maxPages else { throw ChroniclesError.server(0, "Chronicles kept sending more pages than Smith will read.") }
            let response: HTTPResponse
            do { response = try await call("GET", "/api/finance/bills?v=2&offset=\(offset)", nil, session) } catch ChroniclesError.refused { return [] }
            let rows = response.body["records"]?.array ?? []
            for row in rows {
                guard let id = row["id"]?.string, let payload = row["payload"]?.string, let iv = row["iv"]?.string,
                      var billRecord = try? ChroniclesCrypto.openRecord(kind: "bills", id: id, payload: payload, iv: iv, keys: session.keys).object else { continue }
                billRecord["id"] = .string(id)
                billRecords.append(.object(billRecord))
            }
            offset += rows.count
            if response.body["more"]?.bool != true || rows.isEmpty { break }
        }
        return billRecords
    }
}

/// A place from Chronicles' dashboard (Open-Meteo geocoding, like Chronicles).
public struct HomePlace: Codable, Equatable, Sendable {
    public var name: String
    public var latitude: Double
    public var longitude: Double
    public var timezone: String?
    public init(name: String, latitude: Double, longitude: Double, timezone: String?) {
        self.name = name; self.latitude = latitude; self.longitude = longitude; self.timezone = timezone
    }
    init?(_ place: JSONValue?) {
        guard let place, let name = place["name"]?.string, let latitude = place["latitude"]?.double, let longitude = place["longitude"]?.double,
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        self.init(name: name, latitude: latitude, longitude: longitude, timezone: place["timezone"]?.string)
    }
}

// MARK: - Live sync

/// Keeps Smith's snapshot current from the live account while unlocked.
/// Plan data stays in memory. Journal entries are summarized as they arrive (for the
/// digest) and held in memory too, so Smith can read and search them while unlocked;
/// an entry hidden from AI in Chronicles is never held. Nothing of them is written to disk.
public actor ChroniclesLiveSync {
    public let client: ChroniclesClient
    var session: ChroniclesSession
    var entries: [Int: LiveEntry] = [:]
    /// The journal and plain-topic entries (the person's own writing), by id: memory only,
    /// gone with the actor when Smith locks.
    var journalEntries: [Int: LiveEntry] = [:]
    var cursor: String?
    var topicNames: [Int: String] = [:]
    /// Topics whose names were opened with the account's key (see `ChroniclesClient.topics`).
    var sealedTopicIDs: Set<Int> = []
    /// Every topic id seen on a topic row or on an entry. A "new" topic id the server
    /// hands out must not be one of these (see `ChroniclesWriter.createTopic`).
    var seenTopicIDs: Set<Int> = []
    /// The account's sealed "Don't share with AI" choices as last opened (kept by the
    /// app between launches). If the server stops sending them, or sends an older or
    /// unreadable copy, these still hold.
    var rememberedPrivacy: JSONValue?
    /// The highest revision seen of the AI key setting. Chronicles numbers each save
    /// of it (`_rev`, inside the sealed value), so an older number is an old copy replayed.
    var aiConfigRevision: Double

    public init(client: ChroniclesClient, session: ChroniclesSession, rememberedPrivacy: JSONValue? = nil, aiConfigRevision: Double = 0) {
        self.client = client; self.session = session; self.rememberedPrivacy = rememberedPrivacy; self.aiConfigRevision = aiConfigRevision
    }

    /// The background Chronicles shows anyone who hasn't picked one (its DEFAULT_WALLPAPER).
    static let defaultWallpaper = "own-4d55c7f5-19c5-4921-9dad-be2b7720b1ac"

    /// The photo for the saved `wallpaper` setting, read as Chronicles reads it: a photo's id;
    /// "none" for no background (nil); never chosen, "default", or a choice with a photo of
    /// their own (an object, or "custom", which Smith can't show yet) for the default photo.
    /// Only ids of letters, digits, - and _ are kept, since the id becomes part of an address.
    static func wallpaperID(_ saved: JSONValue?) -> String? {
        let choice = saved?.string ?? saved?["choice"]?.string
        switch choice {
        case "none": return nil
        case nil, "", "default", "custom": return defaultWallpaper
        case let id?:
            guard id.count <= 120, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return defaultWallpaper }
            return id
        }
    }

    /// Their own background photo: the JPEG Chronicles keeps in the sealed `wallpaperCopy`
    /// setting, used only while their own photo is the background and the copy was made
    /// from that very photo (an older copy is not shown).
    static func wallpaperPhoto(_ saved: JSONValue?, copy: JSONValue?) -> Data? {
        guard saved?["choice"]?.string == "custom", let photoKey = saved?["custom"]?["key"]?.string,
              copy?["source"]?.string == photoKey, let base64 = copy?["jpeg"]?.string, base64.count <= 100_000,
              let jpeg = Data(base64Encoded: base64), jpeg.starts(with: [0xFF, 0xD8, 0xFF]) else { return nil }
        return jpeg
    }

    /// A "#rrggbb" or "#rgb" colour, lowercased, or nil.
    static func accentHex(_ text: String) -> String? {
        let lower = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard lower.hasPrefix("#"), [4, 7].contains(lower.count), lower.dropFirst().allSatisfy(\.isHexDigit) else { return nil }
        return lower
    }

    static func revision(_ setting: JSONValue?) -> Double { setting?["_rev"]?.double ?? 0 }

    /// Topic ids already in use, as far as this device has seen.
    public func knownTopicIDs() -> Set<Int> { seenTopicIDs.union(topicNames.keys) }

    public struct Result: Sendable {
        public var snapshot: ChroniclesSnapshot
        /// Journal entries new or changed since the last refresh (memory only: summarize, then let go).
        public var journal: [TransientJournalEntry]
        /// Journal entry ids that no longer exist or are now hidden from AI.
        public var removedJournalIDs: Set<String>
        /// Everything was loaded: journal records not in `journal` are gone.
        public var isFullLoad: Bool
        /// Topics the account keeps from AI (Settings → In-App AI).
        public var hiddenTopicIDs: Set<Int>
        /// Features the account keeps from AI ("habits", "doses", "bills", "vision").
        public var hiddenFeatures: Set<String> = []
        /// The account's own Anthropic key (Chronicles' In-App AI), when it uses
        /// Anthropic and has AI on. Memory only; nothing else from that setting is kept.
        public var anthropicKey: String? { ai?.provider == .anthropic ? ai?.apiKey : nil }
        /// The AI selected in Chronicles (provider, model and keys), when AI is on there.
        /// Memory only; nothing else from that setting is kept.
        public var ai: ChroniclesAI?
        /// The dashboard's first place (Chronicles' home city), for the weather.
        public var homePlace: HomePlace?
        /// The wallpaper chosen in Chronicles (Settings → Theme → Background): a photo id, or nil for none.
        public var wallpaper: String?
        /// The accent chosen in Chronicles (a hex colour), or nil when none is saved.
        public var accentColor: String?
        /// Their own background photo (a JPEG), when that is the background and Chronicles has
        /// saved its copy for Smith; nil otherwise.
        public var wallpaperPhoto: Data?
        /// Smith's own records (memories, letters, summaries) as they are in Chronicles.
        public var smithRecords: [RemoteSmithRecord] = []
        /// Smith's topics that exist, by name.
        public var smithTopicIDs: [String: Int] = [:]
        /// Plan-change records still in the old "Smith changes" topic, to move to AI Memory.
        public var legacyChanges: [Int] = []
        /// How many entries are still in each of Smith's old topics (only those that exist).
        /// One at 0 is empty and can be deleted in Chronicles.
        public var legacyLeft: [String: Int] = [:]
        /// The sealed "Don't share with AI" choices now believed, for the app to keep.
        public var sealedPrivacy: JSONValue?
        public var aiConfigRevision: Double = 0
    }

    var journalIDs: Set<Int> = []
    /// The topics kept from AI as of the last refresh.
    var hiddenTopics: Set<Int> = []
    /// The ids the AI app could see when last asked (a refresh or `hasChanges`).
    var lastVisibleIDs: Set<Int>?

    /// Past this many entries shared with AI again at once, everything is loaded afresh instead of one by one.
    static let refetchLimit = 40

    /// What the account keeps from AI, read from an entry once it is decrypted:
    /// its own "Hide from AI" switch, or a topic on the "Don't share with AI"
    /// list. The server already leaves these out; this is Smith's own check, so
    /// an entry the server sent by mistake still never reaches the snapshot,
    /// the summaries or the model.
    static func keptFromAI(_ entry: LiveEntry, hiddenTopics: Set<Int>) -> Bool {
        if entry.metadata["_aiHidden"]?.bool == true { return true }
        guard let topic = ExportParser.topicNumber(entry.metadata) else { return false }
        return hiddenTopics.contains(topic)
    }

    /// The topics and features the account keeps from AI, from both stored copies.
    /// The sealed copy (only the account's key writes it) is what Smith believes;
    /// the server's readable copy can only add to it. So a server that trimmed its
    /// own copy still can't have Smith hold, or send to a model, what was hidden.
    static func keptFromAI(_ settings: [String: JSONValue]) -> (topics: Set<Int>, features: Set<String>) {
        var topics = Set<Int>(), features = Set<String>()
        for key in [ChroniclesClient.sealedPrivacyKey, ChroniclesClient.readablePrivacyKey] {
            topics.formUnion((settings[key]?["hiddenTopicIds"]?.array ?? []).compactMap(\.int))
            features.formUnion((settings[key]?["hiddenFeatures"]?.array ?? []).compactMap(\.string))
        }
        return (topics, features)
    }

    /// First load or after a reset: everything. Later: just what changed.
    ///
    /// All or nothing: the entries held, the journal ids and the cursor are worked on as
    /// copies and kept only once every request has succeeded. A refresh that fails part
    /// way leaves them as they were, so the next one is sent the same changes again
    /// (otherwise a journal entry edited, deleted or hidden from AI in between would
    /// never be reported, and its summary would stay on the device).
    public func refresh(now: Date = Date()) async throws -> Result {
        var entries = self.entries, journalIDs = self.journalIDs, cursor = self.cursor
        var journalEntries = self.journalEntries
        let journalBefore = self.journalIDs
        let topics = try await client.topics(session)
        topicNames = Dictionary(topics.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        sealedTopicIDs = Set(topics.filter(\.sealed).map(\.id))
        seenTopicIDs.formUnion(topicNames.keys)
        // First, so every entry taken below is checked against the account's choices
        var settings = try await client.settings(session)
        // The sealed choices fail closed. Missing, unreadable, or older than the copy last
        // opened here: what was hidden then stays hidden (the two are joined, so a
        // genuine newer copy that hides more still counts).
        let sealedNow = settings[ChroniclesClient.sealedPrivacyKey]
        if let before = rememberedPrivacy {
            // (A copy with no revision at all is from before they were numbered: older than any numbered one)
            let older = Self.revision(sealedNow) < Self.revision(before)
            if sealedNow == nil || older {
                var joined = before.object ?? [:]
                for listKey in ["hiddenTopicIds", "hiddenFeatures"] {
                    joined[listKey] = .array((before[listKey]?.array ?? []) + (sealedNow?[listKey]?.array ?? []))
                }
                settings[ChroniclesClient.sealedPrivacyKey] = .object(joined)
            } else {
                rememberedPrivacy = sealedNow
            }
        } else if let sealedNow {
            rememberedPrivacy = sealedNow
        }
        // The AI key setting the same way: an older copy (a key since replaced, or AI
        // since switched off) is not used
        if let aiConfig = settings["aiConfig"] {
            if Self.revision(aiConfig) < aiConfigRevision { settings["aiConfig"] = nil } else { aiConfigRevision = Self.revision(aiConfig) }
        }
        let privacyChoices = Self.keptFromAI(settings)
        let hiddenTopics = privacyChoices.topics
        // A feature kept from AI: its records are never asked for or held, whatever the server would send
        if privacyChoices.features.contains("habits") { settings["habitLog"] = nil }
        if privacyChoices.features.contains("vision") { settings["goalCategories"] = nil }
        var changedJournal: [LiveEntry] = []
        var removed = Set<Int>()

        func isJournal(_ entry: LiveEntry) -> Bool {
            let widget = entry.metadata["_widgetType"]?.string
            if widget == "saved-chat" || widget == "wellness-checkin" { return false }
            let topicID = ExportParser.topicNumber(entry.metadata)
            return ExportParser.kind(of: topicID.flatMap { topicNames[$0] }) == nil
        }
        func take(_ entry: LiveEntry) {
            if let topicID = ExportParser.topicNumber(entry.metadata) { seenTopicIDs.insert(topicID) }
            // Kept from AI: never held, whatever the server sent
            if Self.keptFromAI(entry, hiddenTopics: hiddenTopics) {
                entries[entry.id] = nil; journalEntries[entry.id] = nil
                if journalIDs.remove(entry.id) != nil { removed.insert(entry.id) }
                return
            }
            if isJournal(entry) {
                journalIDs.insert(entry.id)
                entries[entry.id] = nil
                journalEntries[entry.id] = entry
                changedJournal.append(entry)
            } else {
                journalIDs.remove(entry.id)
                journalEntries[entry.id] = nil
                entries[entry.id] = entry
            }
        }

        var needsFullLoad = cursor == nil
        var visibleNow: Set<Int>?
        if let lastCursor = cursor {
            switch try await client.changes(since: lastCursor, session) {
            case .reset: needsFullLoad = true
            case .changed(let changed, let deleted, let nextCursor):
                changed.forEach(take)
                for id in deleted { entries[id] = nil; journalEntries[id] = nil; if journalIDs.remove(id) != nil { removed.insert(id) } }
                cursor = nextCursor
                // Hidden from AI since: drop it (the change feed doesn't say so)
                let visible = try await client.visibleIDs(session)
                visibleNow = visible
                for id in Set(entries.keys).subtracting(visible) { entries[id] = nil }
                for id in journalIDs.subtracting(visible) { journalIDs.remove(id); journalEntries[id] = nil; removed.insert(id) }
                // Shared with AI again since: the entry itself didn't change, so the
                // change feed never sends it. Whatever is visible and not held is fetched
                let missing = visible.subtracting(entries.keys).subtracting(journalIDs)
                if missing.count > Self.refetchLimit {
                    needsFullLoad = true
                } else {
                    for id in missing.sorted() {
                        if let refetched = try await client.entry(id: id, session) { take(refetched) }
                    }
                }
            }
        }
        // A topic put on the list since: what is held from it goes (the server's
        // list says so too; this doesn't wait for it)
        for (id, heldEntry) in entries where Self.keptFromAI(heldEntry, hiddenTopics: hiddenTopics) { entries[id] = nil }
        for (id, heldEntry) in journalEntries where Self.keptFromAI(heldEntry, hiddenTopics: hiddenTopics) { journalEntries[id] = nil; journalIDs.remove(id); removed.insert(id) }
        if needsFullLoad {
            let (allLoaded, freshCursor) = try await client.allEntries(session)
            // Everything is read again: what the change feed gave above is in it too
            entries = [:]; journalIDs = []; journalEntries = [:]; changedJournal = []
            allLoaded.forEach(take)
            removed = journalBefore.subtracting(journalIDs)
            cursor = freshCursor
            visibleNow = Set(allLoaded.map(\.id))
        }

        let doses = privacyChoices.features.contains("doses") ? [] : try await client.doses(session)
        let bills = privacyChoices.features.contains("bills") ? [] : try await client.bills(session)

        // Everything arrived: now it is kept
        self.entries = entries; self.journalIDs = journalIDs; self.journalEntries = journalEntries; self.cursor = cursor
        self.hiddenTopics = hiddenTopics
        self.lastVisibleIDs = visibleNow

        // The same document shape as Export All, so the same privacy filters apply
        let entryJSON: [JSONValue] = (Array(entries.values) + changedJournal).map { entry in
            ["id": .number(Double(entry.id)), "content": .string(entry.content), "metadata": entry.metadata,
             "createdAt": .string(entry.createdAt), "updatedAt": .string(entry.updatedAt)]
        }
        let exportDocument: JSONValue = [
            "app": "chronicles", "kind": "full-export", "version": 1,
            "exportedAt": .string(SmithRecord.iso.string(from: now)),
            "entries": .array(entryJSON),
            "topics": .array(topics.map { topic in
                var record: [String: JSONValue] = ["id": .number(Double(topic.id)), "name": .string(topic.name)]
                if let icon = topic.icon { record["icon"] = .string(icon) }
                return .object(record)
            }),
            "medicationDoseLogs": .array(doses.map { dose in
                ["id": dose["id"] ?? .null, "date": dose["date"] ?? .null, "medicationPostId": dose["medicationPostId"] ?? .null,
                 "scheduledTime": dose["scheduledTime"] ?? .null, "status": dose["status"] ?? .null, "asNeeded": dose["asNeeded"] ?? false]
            }),
            "settings": .object(settings),
            "finance": ["bills": .array(bills)],
        ]
        let parsed = try ExportParser.parse(exportDocument, now: now)
        var result = Result(snapshot: parsed.snapshot, journal: parsed.journal, removedJournalIDs: Set(removed.map(String.init)),
                            isFullLoad: needsFullLoad, hiddenTopicIDs: hiddenTopics, hiddenFeatures: privacyChoices.features, ai: ChroniclesAI.from(settings["aiConfig"]),
                            homePlace: HomePlace(settings["dashboardConfig"]?["places"]?.array?.first),
                            wallpaper: Self.wallpaperID(settings["wallpaper"]),
                            wallpaperPhoto: Self.wallpaperPhoto(settings["wallpaper"], copy: settings["wallpaperCopy"]))
        // Smith's own topics and what's in them (newest first)
        // Only a sealed name makes a topic one of Smith's
        for (id, name) in topicNames where sealedTopicIDs.contains(id) { if let smithTopicName = SmithTopics.which(name) { result.smithTopicIDs[smithTopicName] = id } }
        result.sealedPrivacy = rememberedPrivacy
        result.accentColor = settings["accentColor"]?.string.flatMap(Self.accentHex)
        result.aiConfigRevision = aiConfigRevision
        let smithTopic = Dictionary(result.smithTopicIDs.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        let legacyLetters = Set(topicNames.filter { sealedTopicIDs.contains($0.key) && SmithTopics.isLegacyLetters($0.value) }.keys)
        for (name, _) in result.smithTopicIDs where SmithTopics.isLegacy(name) { result.legacyLeft[name] = 0 }
        for entry in entries.values {
            guard let topicID = ExportParser.topicNumber(entry.metadata), let name = smithTopic[topicID], SmithTopics.isLegacy(name) else { continue }
            result.legacyLeft[name, default: 0] += 1
            if name == SmithTopics.changes { result.legacyChanges.append(entry.id) }
        }
        result.smithRecords = entries.values.compactMap { entry -> (Date, RemoteSmithRecord)? in
            guard let topicID = ExportParser.topicNumber(entry.metadata) else { return nil }
            // In the old "Letters" topic only what Smith itself made is Smith's; the rest is the person's own
            let inLetters = smithTopic[topicID] == nil && legacyLetters.contains(topicID)
                && entry.metadata["_customFields"]?["smithKind"]?.string == "letter"
            guard let topic = smithTopic[topicID] ?? (inLetters ? SmithTopics.letters : nil) else { return nil }
            // Anything still in one of Smith's old topics moves to AI Memory
            let misplaced = inLetters || SmithTopics.isLegacy(topic)
            let updated = SmithRecord.date(.string(entry.updatedAt)) ?? SmithRecord.date(.string(entry.createdAt)) ?? .distantPast
            guard let record = SmithRecord.from(content: entry.content, metadata: entry.metadata, topic: topic, entryID: entry.id, updatedAt: updated) else { return nil }
            let owned = entry.metadata["_customFields"]?["smithKind"]?.string != nil
            return (updated, RemoteSmithRecord(entryID: entry.id, record: record, owned: owned, misplaced: misplaced,
                                                oldTopic: misplaced ? (inLetters ? SmithTopics.legacyLetters : topic) : nil))
        }.sorted { $0.0 > $1.0 }.map(\.1)
        return result
    }

    /// Whether Chronicles has anything new since the last refresh: two light requests,
    /// nothing opened or kept (the refresh itself takes the changes).
    ///
    /// The change feed says what was edited or deleted. It does not say when an entry
    /// was hidden from AI or shared again (the entry itself didn't change), so the list
    /// of ids the AI app may see is compared with the one seen last time.
    public func hasChanges() async -> Bool {
        guard let lastCursor = cursor else { return true }
        guard let response = try? await client.call("GET", "/api/entries/changes?since=\(lastCursor)", nil, session) else { return false }
        if response.body["reset"]?.bool == true { return true }
        if !(response.body["entries"]?.array ?? []).isEmpty || !(response.body["deleted"]?.array ?? []).isEmpty { return true }
        guard let visible = try? await client.visibleIDs(session) else { return false }
        defer { lastVisibleIDs = visible }
        if let last = lastVisibleIDs { return last != visible }
        return false
    }

    /// The entries held, with whatever Chronicles has changed since the last refresh
    /// laid over them (read, not kept: the next refresh takes the changes properly).
    /// For "is there one already?" checks made just before creating something.
    private func heldAndChangedSince() async -> [LiveEntry] {
        guard let lastCursor = cursor, case .changed(let changed, let deleted, _)? = try? await client.changes(since: lastCursor, session) else {
            return Array(entries.values)
        }
        var held = entries
        for id in deleted { held[id] = nil }
        for changedEntry in changed { held[changedEntry.id] = Self.keptFromAI(changedEntry, hiddenTopics: hiddenTopics) ? nil : changedEntry }
        return Array(held.values)
    }

    /// The entry id of the wellness check-in for a day, if there is one: among the
    /// entries held, or made in Chronicles since the last refresh.
    public func wellnessEntryID(day: String) async -> Int? {
        func find(_ list: some Sequence<LiveEntry>) -> Int? {
            list.first { entry in
                entry.metadata["_widgetType"]?.string == "wellness-checkin" && entry.metadata["_customFields"]?["date"]?.string == day
            }?.id
        }
        if let id = find(entries.values) { return id }
        return find(await heldAndChangedSince())
    }

    /// Every entry held (all of them shared with AI), journal and topic entries alike.
    public func visibleEntries() -> [LiveEntry] { Array(entries.values) + Array(journalEntries.values) }
    /// Topic names by id, as of the last refresh.
    public func topicNameList() -> [Int: String] { topicNames }

    /// The entry as it is held (from the last refresh; writes read their own fresh copy).
    func entry(_ id: Int) -> LiveEntry? { entries[id] }

    /// Their journal, searched here on the device: the entries held (everything Chronicles
    /// lets the AI app see), newest first, less any in a "never mention" topic. Returns
    /// the hits within the query's limit, and how many matched in all.
    public func searchJournal(_ query: JournalQuery, neverMention: Set<String> = []) -> (hits: [JournalHit], total: Int) {
        var matched: [(created: String, hit: JournalHit)] = []
        for entry in journalEntries.values {
            let topicID = ExportParser.topicNumber(entry.metadata)
            if let entryTopicID = topicID, neverMention.contains(String(entryTopicID)) { continue }
            let topic = topicID.flatMap { topicNames[$0] } ?? "Journal"
            let tags = EntryTags.of(entry.metadata["_customFields"])
            let text = ExportParser.plainText(fromHTML: entry.content)
            if text == "[Decryption failed]" { continue }
            let day = entry.createdAt.count >= 10 ? String(entry.createdAt.prefix(10)) : ""
            guard JournalSearch.matches(query, day: day, topic: topic, tags: tags, text: text) else { continue }
            matched.append((entry.createdAt, JournalHit(id: entry.id, day: day, topic: topic, tags: tags, text: text)))
        }
        matched.sort { $0.created != $1.created ? $0.created > $1.created : $0.hit.id > $1.hit.id }
        return (Array(matched.prefix(query.limit).map(\.hit)), matched.count)
    }
    public func topicID(named names: [String]) -> Int? {
        let wanted = Set(names.map { $0.lowercased() })
        return topicNames.first { wanted.contains($0.value.trimmingCharacters(in: .whitespaces).lowercased()) }?.key
    }
    public func currentSession() -> ChroniclesSession { session }

    /// A medication's name and fields, for its per-dose nutrients.
    public func medication(_ id: Int) -> (name: String, fields: JSONValue)? {
        guard let medicationEntry = entries[id] else { return nil }
        let customFields = medicationEntry.metadata["_customFields"] ?? [:]
        let name = customFields["medicationName"]?.string ?? ExportParser.plainText(fromHTML: medicationEntry.content).split(separator: "\n").first.map(String.init) ?? "Medication"
        return (name.isEmpty ? "Medication" : name, customFields)
    }

    /// Whether a Meals row is already linked to this taken dose (held, or added since the last refresh).
    public func hasDoseLink(_ key: String) async -> Bool {
        await doseLinkEntryID(key) != nil
    }

    /// The Meals row linked to a dose, if there is one (held, or added since the last refresh).
    public func doseLinkEntryID(_ key: String) async -> Int? {
        if let id = entries.values.first(where: { $0.metadata["_doseLink"]?.string == key })?.id { return id }
        return await heldAndChangedSince().first { $0.metadata["_doseLink"]?.string == key }?.id
    }
}
