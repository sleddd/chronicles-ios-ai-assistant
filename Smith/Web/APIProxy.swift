import CryptoKit
import Foundation
import Security

/// Sends the client's `/api` requests to the Chronicles server and streams the
/// answers back. Cookies stay in the app's own cookie store (never JavaScript);
/// an https server's public key is pinned. Runs on URLSession's delegate queue.
nonisolated final class APIProxy: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// Where one request's answer goes. Called on URLSession's delegate queue.
    struct Receiver: Sendable {
        let response: @Sendable (HTTPURLResponse) -> Void
        let data: @Sendable (Data) -> Void
        let finish: @Sendable (Error?) -> Void
    }

    enum ProxyError: LocalizedError {
        case refused(String)
        var errorDescription: String? {
            switch self {
            case .refused(let reason): return reason
            }
        }
    }

    static let shared = APIProxy()

    private let lock = NSLock()
    private var receivers: [Int: Receiver] = [:]
    private var session: URLSession!

    /// Request headers never passed on: the server's cookies come from the
    /// native jar, and the rest belong to the connection, not the client.
    private static let droppedRequestHeaders: Set<String> = [
        "cookie", "origin", "referer", "host", "content-length", "connection",
        "accept-encoding", "keep-alive", "transfer-encoding", "upgrade", "proxy-authorization",
    ]

    /// Response headers never handed to the web view: cookies stay native, and
    /// the body arrives already decoded, so its length and encoding are recomputed.
    private static let droppedResponseHeaders: Set<String> = [
        "set-cookie", "set-cookie2", "content-encoding", "content-length", "transfer-encoding",
        "connection", "keep-alive", "strict-transport-security", "access-control-allow-origin",
        "access-control-allow-credentials", "vary",
    ]

    override init() {
        super.init()
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieStorage = HTTPCookieStorage.shared
        configuration.httpCookieAcceptPolicy = .always
        configuration.httpShouldSetCookies = true
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 120
        let queue = OperationQueue()
        queue.name = "smith.api-proxy"
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }

    // MARK: Starting and stopping

    /// Builds the server request for a smith://app/api/… request, or says why it's refused.
    func serverRequest(for clientRequest: URLRequest) throws -> URLRequest {
        guard let clientURL = clientRequest.url else { throw ProxyError.refused("No address") }
        let server = ShellConfig.serverURL
        if let reason = Self.refusalReason(for: server) { throw ProxyError.refused(reason) }

        guard var components = URLComponents(url: server, resolvingAgainstBaseURL: false) else {
            throw ProxyError.refused("The Chronicles server address is not valid")
        }
        let basePath = components.percentEncodedPath.hasSuffix("/")
            ? String(components.percentEncodedPath.dropLast()) : components.percentEncodedPath
        components.percentEncodedPath = basePath + clientURL.path(percentEncoded: true)
        components.percentEncodedQuery = clientURL.query(percentEncoded: true)
        guard let url = components.url else { throw ProxyError.refused("The request address is not valid") }

        var request = URLRequest(url: url)
        request.httpMethod = clientRequest.httpMethod ?? "GET"
        request.mainDocumentURL = server
        request.httpShouldHandleCookies = true
        for (name, value) in clientRequest.allHTTPHeaderFields ?? [:] {
            let lower = name.lowercased()
            if Self.droppedRequestHeaders.contains(lower) || lower.hasPrefix("sec-") { continue }
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let body = clientRequest.httpBody {
            request.httpBody = body
        } else if let stream = clientRequest.httpBodyStream {
            request.httpBody = Self.readAll(stream)
        }
        return request
    }

    /// Starts a request; returns its task so it can be cancelled.
    func start(_ request: URLRequest, receiver: Receiver) -> URLSessionDataTask {
        let task = session.dataTask(with: request)
        lock.withLock { receivers[task.taskIdentifier] = receiver }
        task.resume()
        return task
    }

    func cancel(_ task: URLSessionDataTask) {
        lock.withLock { _ = receivers.removeValue(forKey: task.taskIdentifier) }
        task.cancel()
    }

    private func receiver(for task: URLSessionTask) -> Receiver? {
        lock.withLock { receivers[task.taskIdentifier] }
    }

    /// Why a server address can't be used, or nil when it can.
    static func refusalReason(for server: URL) -> String? {
        let scheme = server.scheme?.lowercased()
        if ShellConfig.serverIsLocalhost { return nil }
        if scheme != "https" { return "The Chronicles server must use https" }
        if ShellConfig.serverPins.isEmpty && !ShellConfig.isDebugBuild {
            return "No pinned key is set for the Chronicles server (ChroniclesServerPins), so the app won't connect to it"
        }
        return nil
    }

    /// Headers for the web view: the server's own, less cookies and connection details.
    static func clientHeaders(from response: HTTPURLResponse, bodyLength: Int?) -> [String: String] {
        var headers: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            guard let name = key as? String, let text = value as? String else { continue }
            if droppedResponseHeaders.contains(name.lowercased()) { continue }
            headers[name] = text
        }
        if let bodyLength { headers["Content-Length"] = String(bodyLength) }
        return headers
    }

    private static func readAll(_ stream: InputStream) -> Data {
        var data = Data()
        stream.open()
        defer { stream.close() }
        let bufferSize = 64 * 1024
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: bufferSize)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    // MARK: URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse { receiver(for: dataTask)?.response(http) }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        receiver(for: dataTask)?.data(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let receiver = lock.withLock { receivers.removeValue(forKey: task.taskIdentifier) }
        receiver?.finish(error)
    }

    /// Redirects on the server itself are followed; one to anywhere else is
    /// handed back as it is (the client never leaves for another host).
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let server = ShellConfig.serverURL
        let target = request.url
        let sameServer = target?.scheme?.lowercased() == server.scheme?.lowercased()
            && target?.host?.lowercased() == server.host?.lowercased()
            && (target?.port ?? Self.defaultPort(target?.scheme)) == (server.port ?? Self.defaultPort(server.scheme))
        completionHandler(sameServer ? request : nil)
    }

    private static func defaultPort(_ scheme: String?) -> Int {
        scheme?.lowercased() == "https" ? 443 : 80
    }

    // MARK: Public-key pinning

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let host = challenge.protectionSpace.host.lowercased()
        guard host == ShellConfig.serverURL.host?.lowercased() else {
            ShellLog.info("TLS: refused \(host), which is not the Chronicles server")
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        var trustError: CFError?
        guard SecTrustEvaluateWithError(trust, &trustError) else {
            ShellLog.info("TLS: \(host)'s certificate is not trusted (\(trustError.map { String(describing: $0) } ?? "unknown"))")
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let presented = Self.publicKeyPins(of: trust)
        let pins = ShellConfig.serverPins
        if pins.isEmpty {
            if ShellConfig.isDebugBuild {
                ShellLog.info("TLS: no ChroniclesServerPins set; allowed in this debug build only. \(host) presents: \(presented.joined(separator: ", "))")
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
            return
        }
        if presented.contains(where: pins.contains) {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            ShellLog.info("TLS: \(host)'s public key matches no pin; refused. It presents: \(presented.joined(separator: ", "))")
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    /// SHA-256 (base64) of each certificate's SubjectPublicKeyInfo in the chain.
    static func publicKeyPins(of trust: SecTrust) -> [String] {
        let chain = (SecTrustCopyCertificateChain(trust) as? [SecCertificate]) ?? []
        return chain.compactMap { certificate in
            guard let key = SecCertificateCopyKey(certificate),
                  let raw = SecKeyCopyExternalRepresentation(key, nil) as Data?,
                  let attributes = SecKeyCopyAttributes(key) as? [CFString: Any],
                  let header = spkiHeader(type: attributes[kSecAttrKeyType] as? String,
                                          bits: attributes[kSecAttrKeySizeInBits] as? Int)
            else { return nil }
            let digest = SHA256.hash(data: Data(header) + raw)
            return Data(digest).base64EncodedString()
        }
    }

    /// The ASN.1 SubjectPublicKeyInfo prefix for the key types servers use.
    private static func spkiHeader(type: String?, bits: Int?) -> [UInt8]? {
        switch (type, bits) {
        case (String(kSecAttrKeyTypeRSA), 2048):
            return [0x30, 0x82, 0x01, 0x22, 0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d,
                    0x01, 0x01, 0x01, 0x05, 0x00, 0x03, 0x82, 0x01, 0x0f, 0x00]
        case (String(kSecAttrKeyTypeRSA), 4096):
            return [0x30, 0x82, 0x02, 0x22, 0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d,
                    0x01, 0x01, 0x01, 0x05, 0x00, 0x03, 0x82, 0x02, 0x0f, 0x00]
        case (String(kSecAttrKeyTypeECSECPrimeRandom), 256):
            return [0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01, 0x06,
                    0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00]
        case (String(kSecAttrKeyTypeECSECPrimeRandom), 384):
            return [0x30, 0x76, 0x30, 0x10, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01, 0x06,
                    0x05, 0x2b, 0x81, 0x04, 0x00, 0x22, 0x03, 0x62, 0x00]
        default:
            return nil
        }
    }
}
