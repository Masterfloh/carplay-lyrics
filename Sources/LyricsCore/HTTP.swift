import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct HTTPResponse: Sendable {
    public var status: Int
    public var headers: [String: String]
    public var data: Data
    public init(status: Int, headers: [String: String] = [:], data: Data = Data()) {
        self.status = status; self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { _, last in last }); self.data = data
    }
}
public protocol HTTPTransport: Sendable { func send(_ request: URLRequest) async throws -> HTTPResponse }
public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession
    public init(timeout: Double = 12) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout; config.timeoutIntervalForResource = timeout * 1.5
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData; config.urlCache = nil
        session = URLSession(configuration: config)
    }
    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, data.count <= 2_000_000 else { throw APIError.malformed }
            let headers = Dictionary(http.allHeaderFields.compactMap { key, value -> (String, String)? in
                guard let name = key as? String else { return nil }; return (name, String(describing: value))
            }, uniquingKeysWith: { _, last in last })
            return HTTPResponse(status: http.statusCode, headers: headers, data: data)
        } catch is CancellationError { throw CancellationError() }
        catch let error as APIError { throw error }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw APIError.offline }
    }
}
public enum APIError: Error, Equatable, Sendable, LocalizedError {
    case unauthorized, forbidden, notFound, throttled(until: Date), server(Int), malformed, offline, invalidCallback
    public var errorDescription: String? {
        switch self {
        case .unauthorized: "Login needed"
        case .forbidden: "Spotify account access denied"
        case .notFound: "Not found"
        case .throttled(let until): "Rate or quota limited until \(until.ISO8601Format())"
        case .server(let code): "Service returned HTTP \(code)"
        case .malformed: "Service returned invalid data"
        case .offline: "Network unavailable"
        case .invalidCallback: "Authorization callback did not match this login"
        }
    }
}
public enum HTTPValidation {
    public static func validate(_ response: HTTPResponse, now: Date) throws {
        switch response.status {
        case 200...299: return
        case 401: throw APIError.unauthorized
        case 403: throw APIError.forbidden
        case 404: throw APIError.notFound
        case 429:
            throw APIError.throttled(until: retryDate(response.headers["retry-after"], now: now))
        case 503 where response.headers["retry-after"] != nil:
            throw APIError.throttled(until: retryDate(response.headers["retry-after"], now: now))
        default: throw APIError.server(response.status)
        }
    }
    public static func retryDate(_ value: String?, now: Date) -> Date {
        if let value, let seconds = Double(value), seconds.isFinite, seconds >= 0 {
            return now.addingTimeInterval(min(seconds, 31_536_000))
        }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0); formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let value, let date = formatter.date(from: value), date > now { return date }
        return now.addingTimeInterval(60)
    }
    public static func decode<T: Decodable>(_ type: T.Type, response: HTTPResponse) throws -> T {
        guard response.data.count <= 2_000_000 else { throw APIError.malformed }
        do { return try JSONDecoder().decode(type, from: response.data) } catch { throw APIError.malformed }
    }
}
public enum OAuth {
    public static let redirectURI = "carplay-lyrics-auth://callback"
    public static let scopes = "user-read-currently-playing user-read-playback-state"
    public static func authorizationURL(clientID: String, challenge: String, state: String) -> URL {
        var url = URLComponents(string: "https://accounts.spotify.com/authorize")!
        url.queryItems = ["client_id": clientID, "response_type": "code", "redirect_uri": redirectURI,
                          "code_challenge_method": "S256", "code_challenge": challenge, "state": state,
                          "scope": scopes].sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return url.url!
    }
    public static func callbackCode(_ url: URL, expectedState: String) throws -> String {
        guard url.scheme == "carplay-lyrics-auth", url.host == "callback", ["", "/"].contains(url.path),
              url.user == nil, url.password == nil, url.port == nil,
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              query.filter({ $0.name == "state" }).count == 1,
              query.first(where: { $0.name == "state" })?.value == expectedState,
              query.filter({ $0.name == "code" }).count == 1,
              let code = query.first(where: { $0.name == "code" })?.value, !code.isEmpty,
              !query.contains(where: { $0.name == "error" }) else { throw APIError.invalidCallback }
        return code
    }
    public static func form(_ fields: [String: String]) -> Data {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let value = fields.sorted { $0.key < $1.key }.map {
            ($0.key.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") + "=" + ($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
        return Data(value.utf8)
    }
}
