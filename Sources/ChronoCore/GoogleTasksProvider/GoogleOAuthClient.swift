import Foundation
import CryptoKit
import Network
import AppKit

public struct GoogleAccountProfile: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String // Google sub or email
    public let email: String
    public let displayName: String
    public var needsReauthorization: Bool

    public init(id: String, email: String, displayName: String, needsReauthorization: Bool = false) {
        self.id = id
        self.email = email
        self.displayName = displayName
        self.needsReauthorization = needsReauthorization
    }
}

/// Official Google OAuth 2.0 Desktop Application flow using PKCE (S256), system browser, and ephemeral loopback callback.
/// Requires no paid server or backend infrastructure.
public final class GoogleOAuthClient: Sendable {
    private static func makeEndpoint(host: String, path: String) -> URL {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.path = path
        return comps.url!
    }

    private static let authEndpoint = makeEndpoint(host: "accounts.google.com", path: "/o/oauth2/v2/auth")
    private static let tokenEndpoint = makeEndpoint(host: "oauth2.googleapis.com", path: "/token")
    private static let userInfoEndpoint = makeEndpoint(host: "www.googleapis.com", path: "/oauth2/v3/userinfo")

    private static let scopes: [String] = [
        makeEndpoint(host: "www.googleapis.com", path: "/auth/tasks").absoluteString,
        makeEndpoint(host: "www.googleapis.com", path: "/auth/userinfo.email").absoluteString,
        makeEndpoint(host: "www.googleapis.com", path: "/auth/userinfo.profile").absoluteString
    ]

    private let urlSession: URLSession

    public init(urlSession: URLSession = .shared) {
        self.urlSession = urlSession
    }

    public func authorizeNewAccount(clientId: String, clientSecret: String? = nil) async throws -> (profile: GoogleAccountProfile, token: GoogleOAuthToken) {
        let trimmedClientId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientId.isEmpty else {
            throw ChronoError.authenticationFailed(reason: "Google OAuth Client ID is not configured. See Settings → Accounts or GOOGLE_OAUTH_SETUP.md.")
        }

        let verifier = Self.generateCodeVerifier()
        let challenge = Self.codeChallenge(for: verifier)
        let state = UUID().uuidString

        let loopback = try LoopbackCallbackServer()
        let port = try await loopback.start()
        defer { loopback.stop() }

        var redirectComps = URLComponents()
        redirectComps.scheme = "http"
        redirectComps.host = "127.0.0.1"
        redirectComps.port = Int(port)
        redirectComps.path = "/oauth2callback"
        let redirectURI = redirectComps.string ?? ""

        var components = URLComponents(url: Self.authEndpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: trimmedClientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent select_account")
        ]

        guard let authURL = components.url else {
            throw ChronoError.authenticationFailed(reason: "Could not construct Google authorization URL.")
        }

        _ = await MainActor.run {
            NSWorkspace.shared.open(authURL)
        }

        let callbackQuery = try await loopback.awaitCallback(timeoutSeconds: 180)
        if let oauthError = callbackQuery["error"] {
            throw ChronoError.authenticationFailed(reason: "Authorization canceled or rejected (\(oauthError)).")
        }
        guard callbackQuery["state"] == state else {
            throw ChronoError.authenticationFailed(reason: "OAuth state mismatch. Please retry sign-in.")
        }
        guard let code = callbackQuery["code"], !code.isEmpty else {
            throw ChronoError.authenticationFailed(reason: "Missing authorization code from Google callback.")
        }

        let token = try await exchangeCodeForToken(
            code: code,
            clientId: trimmedClientId,
            clientSecret: clientSecret,
            codeVerifier: verifier,
            redirectURI: redirectURI
        )

        let profile = try await fetchUserProfile(accessToken: token.accessToken)
        return (profile, token)
    }

    public func refreshToken(
        refreshToken: String,
        clientId: String,
        clientSecret: String? = nil
    ) async throws -> GoogleOAuthToken {
        var params: [String: String] = [
            "client_id": clientId,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken
        ]
        if let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
            params["client_secret"] = secret
        }
        let response = try await postForm(to: Self.tokenEndpoint, params: params)
        return GoogleOAuthToken(
            accessToken: response.access_token,
            refreshToken: response.refresh_token ?? refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(response.expires_in)),
            scope: response.scope ?? Self.scopes.joined(separator: " "),
            tokenType: response.token_type ?? "Bearer"
        )
    }

    // MARK: - PKCE

    public static func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncodedString()
    }

    public static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64URLEncodedString()
    }

    // MARK: - Token & Profile HTTP Calls

    private struct TokenResponse: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
        let scope: String?
        let token_type: String?
    }

    private struct UserInfoResponse: Decodable {
        let sub: String?
        let email: String?
        let name: String?
    }

    private func exchangeCodeForToken(
        code: String,
        clientId: String,
        clientSecret: String?,
        codeVerifier: String,
        redirectURI: String
    ) async throws -> GoogleOAuthToken {
        var params: [String: String] = [
            "code": code,
            "client_id": clientId,
            "code_verifier": codeVerifier,
            "redirect_uri": redirectURI,
            "grant_type": "authorization_code"
        ]
        if let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
            params["client_secret"] = secret
        }
        let response = try await postForm(to: Self.tokenEndpoint, params: params)
        return GoogleOAuthToken(
            accessToken: response.access_token,
            refreshToken: response.refresh_token,
            expiresAt: Date().addingTimeInterval(TimeInterval(response.expires_in)),
            scope: response.scope ?? Self.scopes.joined(separator: " "),
            tokenType: response.token_type ?? "Bearer"
        )
    }

    private func postForm(to url: URL, params: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let bodyString = params
            .map { key, value in
                let k = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
                let v = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
                return "\(k)=\(v)"
            }
            .joined(separator: "&")
        request.httpBody = Data(bodyString.utf8)

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ChronoError.networkFailure(message: "Invalid HTTP response from Google OAuth server.")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw ChronoError.authenticationFailed(reason: "Token request failed (HTTP \(http.statusCode)): \(body)")
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    private func fetchUserProfile(accessToken: String) async throws -> GoogleAccountProfile {
        var request = URLRequest(url: Self.userInfoEndpoint)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw ChronoError.authenticationFailed(reason: "Could not read Google account profile.")
        }
        let info = try JSONDecoder().decode(UserInfoResponse.self, from: data)
        let email = info.email ?? "google-account@unknown"
        let id = info.sub ?? email
        let name = info.name ?? email
        return GoogleAccountProfile(id: id, email: email, displayName: name, needsReauthorization: false)
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Ephemeral Loopback Server for Desktop OAuth

private final class LoopbackCallbackServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.chrono.oauth.loopback")
    private var continuation: CheckedContinuation<[String: String], Error>?
    private var receivedQuery: [String: String]?
    private var startResumed = false

    init() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        self.listener = try NWListener(using: params)
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { cont in
            listener.stateUpdateHandler = { [weak self] state in
                guard let self, !self.startResumed else { return }
                switch state {
                case .ready:
                    if let port = self.listener.port?.rawValue {
                        self.startResumed = true
                        cont.resume(returning: port)
                    }
                case .failed(let error):
                    self.startResumed = true
                    cont.resume(throwing: ChronoError.authenticationFailed(reason: "OAuth loopback server failed: \(error.localizedDescription)"))
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                self?.handle(connection: conn)
            }
            listener.start(queue: queue)
        }
    }

    func awaitCallback(timeoutSeconds: UInt64) async throws -> [String: String] {
        if let existing = receivedQuery {
            return existing
        }
        return try await withCheckedThrowingContinuation { cont in
            queue.async { [weak self] in
                guard let self else { return }
                if let existing = self.receivedQuery {
                    cont.resume(returning: existing)
                    return
                }
                self.continuation = cont
                self.queue.asyncAfter(deadline: .now() + .seconds(Int(timeoutSeconds))) { [weak self] in
                    guard let self, let pending = self.continuation else { return }
                    self.continuation = nil
                    pending.resume(throwing: ChronoError.authenticationFailed(reason: "Google sign-in timed out. Please try again."))
                }
            }
        }
    }

    func stop() {
        listener.cancel()
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let self, let data, let requestText = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }
            let firstLine = requestText.components(separatedBy: "\r\n").first ?? ""
            let parts = firstLine.components(separatedBy: " ")
            let requestTarget = parts.count >= 2 ? parts[1] : "/"
            var parsedComps = URLComponents()
            parsedComps.scheme = "http"
            parsedComps.host = "127.0.0.1"
            if let qIdx = requestTarget.firstIndex(of: "?") {
                parsedComps.path = String(requestTarget[..<qIdx])
                parsedComps.percentEncodedQuery = String(requestTarget[requestTarget.index(after: qIdx)...])
            } else {
                parsedComps.path = requestTarget
            }
            var queryDict: [String: String] = [:]
            for item in parsedComps.queryItems ?? [] {
                queryDict[item.name] = item.value ?? ""
            }

            let html = """
            <!doctype html><html><body style="font-family:-apple-system,sans-serif;padding:40px;text-align:center;">
            <h2>Chrono Authorization Complete</h2>
            <p>You can close this browser tab and return to Chrono.</p>
            </body></html>
            """
            let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                connection.cancel()
            })

            self.receivedQuery = queryDict
            if let cont = self.continuation {
                self.continuation = nil
                cont.resume(returning: queryDict)
            }
        }
    }
}
