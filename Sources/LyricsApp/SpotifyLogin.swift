import AuthenticationServices
import CryptoKit
import LyricsCore
import Security
import UIKit

@MainActor protocol LoginBrowser { func open(_ url: URL) async throws -> URL }

/// Authorization Code with PKCE. There is no client secret anywhere in this app.
@MainActor struct SpotifyLogin {
    let browser: any LoginBrowser
    func connect(using tokens: TokenManager, clientID: String) async throws {
        let verifier = try Self.randomString(), state = try Self.randomString()
        let challenge = Self.urlSafe(Data(SHA256.hash(data: Data(verifier.utf8))))
        let callback = try await browser.open(OAuth.authorizationURL(clientID: clientID, challenge: challenge, state: state))
        try await tokens.authorize(code: OAuth.callbackCode(callback, expectedState: state), verifier: verifier)
    }
    private static func urlSafe(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    private static func randomString() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw APIError.invalidCallback }
        return urlSafe(Data(bytes))
    }
}

@MainActor final class SystemLoginBrowser: NSObject, LoginBrowser, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var anchor: ASPresentationAnchor?
    func open(_ url: URL) async throws -> URL {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first else { throw APIError.invalidCallback }
        anchor = window
        defer { session = nil; anchor = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let answer = SingleAnswer(continuation)
            // iOS may call this on any queue, and also after `start` has failed.
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "carplay-lyrics-auth") { @Sendable url, error in
                answer.finish(url.map { .success($0) } ?? .failure(error ?? APIError.invalidCallback))
            }
            session.presentationContextProvider = self
            self.session = session
            if !session.start() { answer.finish(.failure(APIError.invalidCallback)) }
        }
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { anchor! }
}
/// Resuming a continuation twice would crash the app.
private final class SingleAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, any Error>?
    init(_ continuation: CheckedContinuation<URL, any Error>) { self.continuation = continuation }
    func finish(_ result: Result<URL, any Error>) {
        lock.lock(); let waiting = continuation; continuation = nil; lock.unlock()
        waiting?.resume(with: result)
    }
}
