import Foundation

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Who is signed in.
public struct Account: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var email: String
    public var image: String?
    public var role: String?

    public init(id: String, name: String, email: String, image: String? = nil, role: String? = nil) {
        self.id = id
        self.name = name
        self.email = email
        self.image = image
        self.role = role
    }

    /// Only an administrator has what needs a location.
    public var isAdmin: Bool { role?.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces) == "admin" } ?? false }
}

public enum LoginProvider: String, CaseIterable, Sendable {
    case github, google
}

/// One attempt to sign in. The browser of the system shows the page of the web app, which gives a code to the app. Only whoever has made the
/// `verifier` can turn it into a session.
public struct SignIn: Sendable {
    public static let path = "/login/app"
    public static let callbackHost = "login"

    private let verifier: String

    public init() {
        var random = SystemRandomNumberGenerator()
        verifier = Data((0..<48).map { _ in UInt8.random(in: .min ... .max, using: &random) }).base64URL
    }

    public var challenge: String { Data(SHA256.hash(data: Data(verifier.utf8))).base64URL }

    public func address(_ provider: LoginProvider) -> URL {
        var parts = URLComponents(url: MemoRoute.site, resolvingAgainstBaseURL: false)!
        parts.path = Self.path
        parts.queryItems = [URLQueryItem(name: "challenge", value: challenge), URLQueryItem(name: "provider", value: provider.rawValue)]
        return parts.url!
    }

    /// Reads the code from the address that the page has opened.
    public static func code(in address: URL) -> String? {
        guard address.scheme == MemoRoute.scheme, address.host == callbackHost else { return nil }
        return URLComponents(url: address, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code" }?.value
    }

    /// Turns the code into a session, whose cookie the client keeps.
    public func finish(code: String, at hub: HubClient) async throws {
        try await hub.perform(.post, "/api/auth/app/exchange", body: ["code": .string(code), "verifier": .string(verifier)])
    }
}

extension HubClient {
    /// Who is signed in, or `nil` when nobody is.
    public func readAccount() async throws -> Account? {
        let data = try await load(request(.get, "/api/auth/get-session")).data
        guard let session = try? JSONDecoder().decode(JSON.self, from: data) else { throw HubError.invalidResponse }
        return session["user"].read()
    }

    public func signOut() async throws {
        try await perform(.post, "/api/auth/sign-out", body: [:])
    }

    /// Takes the session away from this device, also when the hub could not be told.
    public func forgetSession() {
        guard let storage = session.configuration.httpCookieStorage else { return }
        for cookie in storage.cookies(for: base) ?? [] { storage.deleteCookie(cookie) }
    }
}
