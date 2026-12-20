import Foundation
import UniformTypeIdentifiers
import WebKit

/// Serves smith://app: the Chronicles client from the app bundle, and `/api/…`
/// passed on to the Chronicles server through `APIProxy`.
final class SchemeHandler: NSObject, WKURLSchemeHandler {
    /// Requests still running, by task, so a stopped one is never answered.
    private var runningProxies: [ObjectIdentifier: URLSessionDataTask] = [:]
    private var liveTasks: [ObjectIdentifier: any WKURLSchemeTask] = [:]

    /// The bundled Chronicles client.
    static let appRoot: URL? = Bundle.main.resourceURL?.appendingPathComponent("ChroniclesApp", isDirectory: true)
    /// The self-test page (served only when launched with -selftest).
    static let selfTestRoot: URL? = Bundle.main.resourceURL?.appendingPathComponent("SelfTest", isDirectory: true)

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let request = urlSchemeTask.request
        guard let url = request.url, url.host?.lowercased() == ShellConfig.host else {
            fail(urlSchemeTask, status: 404, message: "Not found")
            return
        }
        let path = url.path(percentEncoded: false)
        if path == "/api" || path.hasPrefix("/api/") {
            startProxy(urlSchemeTask, request: request)
        } else if ShellConfig.isSelfTest, path == "/__selftest" || path.hasPrefix("/__selftest/") {
            let file = path == "/__selftest" ? "selftest.html" : String(path.dropFirst("/__selftest/".count))
            serveFile(urlSchemeTask, root: Self.selfTestRoot, relativePath: file, fallBackToIndex: false)
        } else {
            serveFile(urlSchemeTask, root: Self.appRoot, relativePath: String(path.drop(while: { $0 == "/" })),
                      fallBackToIndex: true)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let key = ObjectIdentifier(urlSchemeTask)
        liveTasks.removeValue(forKey: key)
        if let task = runningProxies.removeValue(forKey: key) {
            APIProxy.shared.cancel(task)
        }
    }

    // MARK: App files

    private func serveFile(_ schemeTask: any WKURLSchemeTask, root: URL?, relativePath: String, fallBackToIndex: Bool) {
        guard let root else {
            fail(schemeTask, status: 500, message: "The app's files are missing from the bundle")
            return
        }
        // Nothing outside the folder, however the path is written: no "." or ".." segment
        // (checked on the segments, not by standardizing the paths: standardizing drops a
        // leading /private only from paths that exist, and on a device the bundle is under
        // /private/var, so a client route that is no file would never match its root)
        let segments = relativePath.split(separator: "/", omittingEmptySubsequences: true)
        guard !segments.contains(where: { $0 == "." || $0 == ".." }) else {
            fail(schemeTask, status: 403, message: "Forbidden")
            return
        }
        var fileURL = root.appendingPathComponent(relativePath.isEmpty ? "index.html" : relativePath)
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory)
        if exists && isDirectory.boolValue {
            fileURL = fileURL.appendingPathComponent("index.html")
        } else if !exists {
            // A client route (no file extension) gets index.html; a missing file is a 404
            let lastSegment = relativePath.split(separator: "/").last.map(String.init) ?? ""
            guard fallBackToIndex, !lastSegment.contains(".") else {
                fail(schemeTask, status: 404, message: "Not found")
                return
            }
            fileURL = root.appendingPathComponent("index.html")
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            fail(schemeTask, status: 404, message: "Not found")
            return
        }
        var headers = AppContentPolicy.fileHeaders
        headers["Content-Type"] = Self.mimeType(for: fileURL)
        headers["Content-Length"] = String(data.count)
        respond(schemeTask, status: 200, headers: headers, body: data)
    }

    static func mimeType(for fileURL: URL) -> String {
        let fileExtension = fileURL.pathExtension.lowercased()
        switch fileExtension {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json", "map": return "application/json; charset=utf-8"
        case "webmanifest": return "application/manifest+json"
        case "svg": return "image/svg+xml"
        case "wasm": return "application/wasm"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "txt": return "text/plain; charset=utf-8"
        default:
            return UTType(filenameExtension: fileExtension)?.preferredMIMEType ?? "application/octet-stream"
        }
    }

    // MARK: The API proxy

    private func startProxy(_ schemeTask: any WKURLSchemeTask, request: URLRequest) {
        let serverRequest: URLRequest
        do {
            serverRequest = try APIProxy.shared.serverRequest(for: request)
        } catch {
            ShellLog.info("API proxy refused \(request.url?.path ?? ""): \(error.localizedDescription)")
            fail(schemeTask, status: 502, message: error.localizedDescription)
            return
        }
        let key = ObjectIdentifier(schemeTask)
        liveTasks[key] = schemeTask
        let clientURL = request.url!
        // Each callback hops to the main queue (in order: response, data, finish) and checks the task is still live
        let receiver = APIProxy.Receiver(
            response: { [weak self] response in
                DispatchQueue.main.async {
                    guard let schemeTask = self?.liveTasks[key] else { return }
                    let headers = APIProxy.clientHeaders(from: response, bodyLength: nil)
                    let clientResponse = HTTPURLResponse(url: clientURL, statusCode: response.statusCode,
                                                         httpVersion: "HTTP/1.1", headerFields: headers)!
                    schemeTask.didReceive(clientResponse)
                }
            },
            data: { [weak self] data in
                DispatchQueue.main.async {
                    guard let schemeTask = self?.liveTasks[key] else { return }
                    schemeTask.didReceive(data)
                }
            },
            finish: { [weak self] error in
                DispatchQueue.main.async {
                    guard let schemeTask = self?.liveTasks[key] else { return }
                    self?.liveTasks.removeValue(forKey: key)
                    self?.runningProxies.removeValue(forKey: key)
                    if let error {
                        ShellLog.info("API proxy: \(clientURL.path) failed: \(error.localizedDescription)")
                        schemeTask.didFailWithError(error)
                    } else {
                        schemeTask.didFinish()
                    }
                }
            })
        runningProxies[key] = APIProxy.shared.start(serverRequest, receiver: receiver)
    }

    // MARK: Answers

    private func respond(_ schemeTask: any WKURLSchemeTask, status: Int, headers: [String: String], body: Data) {
        guard let url = schemeTask.request.url,
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)
        else { return }
        schemeTask.didReceive(response)
        schemeTask.didReceive(body)
        schemeTask.didFinish()
    }

    private func fail(_ schemeTask: any WKURLSchemeTask, status: Int, message: String) {
        let body = (try? JSONSerialization.data(withJSONObject: ["error": message])) ?? Data()
        var headers = AppContentPolicy.fileHeaders
        headers["Content-Type"] = "application/json; charset=utf-8"
        headers["Content-Length"] = String(body.count)
        respond(schemeTask, status: status, headers: headers, body: body)
    }
}
