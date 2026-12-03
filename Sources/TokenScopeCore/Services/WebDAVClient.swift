import Foundation

/// The remote folder `UsageSync` exchanges files through. A protocol so the sync logic can be tested
/// without a server.
public protocol SyncFolder: Sendable {
    /// Every file in the folder, creating the folder first if it doesn't exist yet. `size` is nil
    /// when the server doesn't report it.
    func list() async throws -> [(name: String, size: Int?)]
    /// Nil when the file doesn't exist (any more).
    func read(_ name: String) async throws -> Data?
    func write(_ name: String, _ data: Data) async throws
    func delete(_ name: String) async throws
}

public enum WebDAVError: Error, LocalizedError, Equatable {
    case invalidAddress
    case unauthorized
    case folderUnavailable
    case notWebDAV
    case insecureAddress
    case http(Int)

    public func message(_ language: AppLanguage) -> String {
        switch self {
        case .invalidAddress:
            return language.select("Enter the server address as https://… (the user name and password go in their own fields).", "服务器地址需以 https:// 开头（用户名和密码请填在对应的输入框里）。")
        case .unauthorized:
            return language.select("The server rejected the user name or password, or this account may not write here. Many services need an app password instead of the login password.", "服务器拒绝了用户名或密码，或该账号没有写入权限。很多网盘需要使用「应用密码」，而不是登录密码。")
        case .folderUnavailable:
            return language.select("The sync folder can't be created at this address. Check the server address.", "无法在该地址创建同步文件夹，请检查服务器地址。")
        case .notWebDAV:
            return language.select("This address doesn't answer as a WebDAV server. Check the server address.", "该地址不是 WebDAV 服务，请检查服务器地址。")
        case .insecureAddress:
            return language.select("Plain http:// only works for servers on your local network. Use https:// for this address.", "http:// 只能用于局域网内的服务器，这个地址请改用 https://。")
        case .http(let status):
            return language.select("The server answered with HTTP \(status). Try again later.", "服务器返回 HTTP \(status)，请稍后重试。")
        }
    }

    public var errorDescription: String? { message(.english) }
}

/// A minimal WebDAV client (Basic authentication) for one folder.
public struct WebDAVClient: SyncFolder {
    private let server: URL
    private let folder: [String]
    private let authorization: String
    private let session: URLSession

    /// `folder` is relative to `server` and may be nested ("Backups/TokenScope").
    public init(server: String, folder: String, username: String, password: String) throws {
        let address = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: address), let url = components.url,
              ["http", "https"].contains(components.scheme?.lowercased()), components.host?.isEmpty == false,
              components.user == nil, components.query == nil else { throw WebDAVError.invalidAddress }
        self.server = url
        self.folder = folder.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != "." && $0 != ".." }
        self.authorization = "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 600
        self.session = URLSession(configuration: configuration)
    }

    public func list() async throws -> [(name: String, size: Int?)] {
        if let items = try await propfind() { return items }
        // Create each level of the folder; a level that already exists answers 405 (some servers redirect).
        for depth in folder.indices {
            let (_, status) = try await send("MKCOL", folderURL(depth: depth + 1))
            guard (200..<300).contains(status) || status == 405 || status == 301 else {
                throw status == 404 || status == 409 ? WebDAVError.folderUnavailable : Self.error(status)
            }
        }
        guard let items = try await propfind() else { throw WebDAVError.folderUnavailable }
        return items
    }

    public func read(_ name: String) async throws -> Data? {
        let (data, status) = try await send("GET", fileURL(name))
        if status == 404 || status == 410 { return nil }
        guard status == 200 else { throw Self.error(status) }
        return data
    }

    public func write(_ name: String, _ data: Data) async throws {
        let (_, status) = try await send("PUT", fileURL(name), body: data, headers: ["Content-Type": "application/octet-stream"])
        guard (200..<300).contains(status) else { throw Self.error(status) }
    }

    public func delete(_ name: String) async throws {
        let (_, status) = try await send("DELETE", fileURL(name))
        guard (200..<300).contains(status) || status == 404 else { throw Self.error(status) }
    }

    private func propfind() async throws -> [(name: String, size: Int?)]? {
        let body = Data(#"<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:getcontentlength/></d:prop></d:propfind>"#.utf8)
        let (data, status) = try await send("PROPFIND", folderURL(depth: folder.count), body: body, headers: ["Depth": "1", "Content-Type": "application/xml; charset=utf-8"])
        if status == 404 || status == 409 { return nil }
        guard status == 207 else {
            throw (200..<400).contains(status) || status == 405 || status == 501 ? WebDAVError.notWebDAV : Self.error(status)
        }
        guard let items = Self.parseListing(data) else { throw WebDAVError.notWebDAV }
        return items
    }

    /// File names and sizes in a PROPFIND response; nil if it isn't well-formed XML. The folder's own
    /// entry is included (harmless: callers only use names they recognize).
    public static func parseListing(_ data: Data) -> [(name: String, size: Int?)]? {
        let delegate = ListingParser()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        return parser.parse() ? delegate.items : nil
    }

    private static func error(_ status: Int) -> WebDAVError {
        status == 401 || status == 403 ? .unauthorized : .http(status)
    }

    /// Collection URLs end with a slash: servers redirect PROPFIND / MKCOL without one.
    private func folderURL(depth: Int) -> URL {
        let base = server.absoluteString.hasSuffix("/") ? server : server.appendingPathComponent("", isDirectory: true)
        return folder.prefix(depth).reduce(base) { $0.appendingPathComponent($1, isDirectory: true) }
    }

    private func fileURL(_ name: String) -> URL {
        folderURL(depth: folder.count).appendingPathComponent(name, isDirectory: false)
    }

    private func send(_ method: String, _ url: URL, body: Data? = nil, headers: [String: String] = [:]) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await session.data(for: request, delegate: RedirectPolicy(original: request))
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as URLError where error.code == .appTransportSecurityRequiresSecureConnection {
            throw WebDAVError.insecureAddress
        }
    }
}

/// Keeps the credentials on the configured server: a redirect within it repeats the original request,
/// and one elsewhere (some servers hand downloads off to their storage) is only followed for GET and
/// without the Authorization header.
private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
    private let original: URLRequest

    init(original: URLRequest) { self.original = original }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let from = original.url, let to = request.url else { return completionHandler(nil) }
        let sameHost = from.host()?.lowercased() == to.host()?.lowercased()
        let upgraded = from.scheme?.lowercased() == "http" && to.scheme?.lowercased() == "https"
        if sameHost, upgraded || (from.scheme?.lowercased() == to.scheme?.lowercased() && from.port == to.port) {
            var repeated = original
            repeated.url = to
            return completionHandler(repeated)
        }
        guard original.httpMethod == "GET" else { return completionHandler(nil) }
        var download = URLRequest(url: to)
        download.httpMethod = "GET"
        completionHandler(download)
    }
}

private final class ListingParser: NSObject, XMLParserDelegate {
    var items: [(name: String, size: Int?)] = []
    private var href = ""
    private var size: Int?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        text = ""
        if elementName == "response" { (href, size) = ("", nil) }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        switch elementName {
        case "href": href = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case "getcontentlength": size = Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
        case "response":
            if let last = href.split(separator: "/").last { items.append((String(last).removingPercentEncoding ?? String(last), size)) }
        default: break
        }
    }
}
