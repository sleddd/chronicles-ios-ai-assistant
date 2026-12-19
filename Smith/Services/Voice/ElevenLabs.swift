import Foundation
import SmithCore

/// ElevenLabs voices (optional, your own key). What Smith says aloud — and a
/// Henry letter when you press Hear it — is sent to ElevenLabs to become
/// speech. Nothing else is. The key is sealed to this device (Keychain enum).
nonisolated enum ElevenLabs {
    struct Voice: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        let category: String
        let detail: String
    }

    enum Model: String, CaseIterable, Codable, Sendable {
        /// The models that perform audio tags ([laughs], [warmly]).
        var performsEmotes: Bool { self == .v4 || self == .v4Turbo }

        case v4Turbo = "eleven_v4_turbo"
        case v4 = "eleven_v4"
        case flash = "eleven_flash_v2_5"
        case multilingual = "eleven_multilingual_v2"

        var label: String {
            switch self {
            case .v4Turbo: "Eleven v4 Turbo (fast, natural)"
            case .v4: "Eleven v4 (most expressive, slower)"
            case .flash: "Flash v2.5 (fastest)"
            case .multilingual: "Multilingual v2 (steady, long-form)"
            }
        }
    }

    /// How much the voice is allowed to move: ElevenLabs' stability, the other way up.
    /// Low stability lets the voice laugh, sigh and change tone with the words and the
    /// audio tags; high keeps it even, and flat.
    enum Expression: String, Codable, CaseIterable, Sendable {
        case expressive, natural, steady
        var stability: Double {
            switch self { case .expressive: 0.0; case .natural: 0.5; case .steady: 1.0 }
        }
        var label: String {
            switch self {
            case .expressive: "Expressive (laughs, sighs, changes of tone)"
            case .natural: "Natural"
            case .steady: "Steady (even, little emotion)"
            }
        }
    }

    static let base = URL(string: "https://api.elevenlabs.io")!

    static var apiKey: String? {
        get { Keychain.data("elevenlabs-api-key").flatMap { keyData in String(data: keyData, encoding: .utf8) } }
        set { Keychain.set(newValue.flatMap { key in key.isEmpty ? nil : Data(key.utf8) }, for: "elevenlabs-api-key") }
    }

    enum Failure: LocalizedError {
        case noKey, http(Int, String), badAddress
        var errorDescription: String? {
            switch self {
            case .noKey: "Add your ElevenLabs key in Settings."
            case .badAddress: "Smith couldn’t make the address to reach ElevenLabs."
            case .http(let status, let message): status == 401 ? "ElevenLabs didn’t accept that key." : "ElevenLabs answered \(status): \(message)"
            }
        }
    }

    /// Every voice on the account (premade, cloned, designed), a page at a time.
    static func voices(key: String) async throws -> [Voice] {
        var voices: [Voice] = []
        var token: String?
        repeat {
            let queryItems = [URLQueryItem(name: "page_size", value: "100"), URLQueryItem(name: "sort", value: "name")]
                + (token.map { pageToken in [URLQueryItem(name: "next_page_token", value: pageToken)] } ?? [])
            var request = URLRequest(url: try address("/v2/voices", queryItems: queryItems))
            request.setValue(key, forHTTPHeaderField: "xi-api-key")
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONValue.parse(data)) ?? .null
            guard status == 200 else { throw Failure.http(status, json["detail"]?["message"]?.string ?? json["detail"]?.string ?? "") }
            for voiceJSON in json["voices"]?.array ?? [] {
                guard let voiceID = voiceJSON["voice_id"]?.string, let name = voiceJSON["name"]?.string else { continue }
                let labels = (voiceJSON["labels"]?.object ?? [:]).values.compactMap(\.string).prefix(3).joined(separator: ", ")
                voices.append(Voice(id: voiceID, name: name, category: voiceJSON["category"]?.string ?? "", detail: labels))
            }
            token = json["has_more"]?.bool == true ? json["next_page_token"]?.string : nil
        } while token != nil
        return voices
    }

    /// One piece of speech as MP3. `previous` is what was just said, so the
    /// voice carries on in the same tone instead of starting fresh.
    static func speech(_ text: String, voice: String, model: Model, expression: Expression = .natural, previous: String?, key: String) async throws -> Data {
        var request = URLRequest(url: try address("/v1/text-to-speech/\(voice)", queryItems: [URLQueryItem(name: "output_format", value: "mp3_44100_128")]))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("audio/mpeg", forHTTPHeaderField: "accept")
        var body: [String: JSONValue] = ["text": .string(text), "model_id": .string(model.rawValue),
                                         "voice_settings": ["stability": .number(expression.stability), "similarity_boost": 0.75]]
        if let previous, !previous.isEmpty { body["previous_text"] = .string(String(previous.suffix(600))) }
        request.httpBody = try JSONValue.object(body).encoded(sortedKeys: false)
        var attempt = 0
        while true {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // 429 = busy (too many at once, or a moment's rate limit): wait and try again, a few times
            if status == 429, attempt < 3 {
                attempt += 1
                let retryAfter = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "retry-after").flatMap(Double.init) ?? Double(attempt) * 1.5
                try await Task.sleep(for: .seconds(min(retryAfter, 6)))
                continue
            }
            return try check(data, status)
        }
    }

    /// An address on ElevenLabs' API, with its query. A voice id that can't make a valid
    /// address is an error, never a crash.
    private static func address(_ path: String, queryItems: [URLQueryItem]) throws -> URL {
        guard var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false) else { throw Failure.badAddress }
        components.queryItems = queryItems
        guard let url = components.url else { throw Failure.badAddress }
        return url
    }

    private static func check(_ data: Data, _ status: Int) throws -> Data {
        guard status == 200, !data.isEmpty else {
            let json = (try? JSONValue.parse(data)) ?? .null
            throw Failure.http(status, json["detail"]?["message"]?.string ?? json["detail"]?.string ?? "")
        }
        return data
    }
}
