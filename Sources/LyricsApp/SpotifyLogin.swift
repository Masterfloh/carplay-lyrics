import AuthenticationServices
import CryptoKit
import Security
import UIKit
import LyricsCore

@MainActor final class SpotifyLogin: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    func connect(using tokens: TokenManager, clientID: String) async throws {
        guard !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw APIError.unauthorized }
        let verifier = try randomString()
        let state = try randomString()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let url = OAuth.authorizationURL(clientID: clientID, challenge: challenge, state: state)
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            session = ASWebAuthenticationSession(url: url, callbackURLScheme: "carplay-lyrics-auth") { url, error in
                if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: error ?? APIError.invalidCallback) }
            }
            session?.presentationContextProvider = self
            session?.prefersEphemeralWebBrowserSession = false
            if session?.start() != true { continuation.resume(throwing: APIError.invalidCallback) }
        }
        defer { session = nil }
        let code = try OAuth.callbackCode(callback, expectedState: state)
        try await tokens.authorize(code: code, verifier: verifier)
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
    private func randomString() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw APIError.invalidCallback }
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
