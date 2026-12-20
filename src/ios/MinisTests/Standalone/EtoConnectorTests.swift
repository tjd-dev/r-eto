#!/usr/bin/env swift
// Run the shipping connector and configuration types without a browser,
// accounts, network access, or a live Keychain.
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
func source(_ path: String) throws -> String {
    try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
}
let store = try source("Agent/Session/MCPStore.swift")
let manifest = try source("../../docs/slack-app-manifest.json")
let model = store[store.range(of: "struct MCPServerConfig:")!.lowerBound..<store.range(of: "// MARK: - MCPStore")!.lowerBound]
let script = """
import Foundation
\(try source("Agent/Session/MCPOAuthConfig.swift"))
\(model)
let slackManifest = \(String(reflecting: manifest))
\(try source("Fork/Connections/EtoConnector.swift"))
""" + #"""

func AppLocalized(_ value: String) -> String { value }

@MainActor final class MCPStore {
    static let shared = MCPStore()
    var servers = [MCPServerConfig]()
    var waitingForProtectedData = false
    var canSave = true
    func load() {}
    func add(_ server: MCPServerConfig) -> Bool {
        if !canSave { return false }
        servers.removeAll { $0.id == server.id }
        servers.append(server)
        return true
    }
}

@MainActor enum MCPOAuthDiscovery {
    struct Outcome {
        let config: MCPOAuthConfig
        let clientSecret: String? = nil
        let issuer = "https://mcp.zapier.com"
    }
    static var attempts = [Bool]()
    static func discover(serverURL: String, redirectURI: String, forceRegister: Bool) async throws -> Outcome {
        precondition(serverURL == "https://mcp.zapier.com/api/v1/connect")
        attempts.append(forceRegister)
        return Outcome(config: MCPOAuthConfig(mode: "dynamic", clientId: "fixture",
            authorizationEndpoint: "https://mcp.zapier.com/oauth/authorize",
            tokenEndpoint: "https://mcp.zapier.com/api/v1/oauth/token", redirectURI: redirectURI))
    }
}

@MainActor final class MCPOAuthController {
    static let shared = MCPOAuthController()
    static let defaultRedirectURI = "http://localhost:54546/callback"
    enum SignInPhase { case discovering, registeringAgain, waitingForBrowser, finishing }
    enum OAuthError: Error { case badConfig(String), exchangeFailed(String), clientRejected, cancelled }
    struct StoredTokens {}
    static var signedIn = Set<String>()
    static func isAuthorized(server: String) -> Bool { signedIn.contains(server) }
    static func setClientSecret(_ secret: String, server: String) { precondition(secret.isEmpty) }
    static func clientSecret(server: String) -> String? { nil }
    static func signOut(server: String) { signedIn.remove(server) }
    static func saveAuthorization(_ tokens: StoredTokens, server: String, oauth: MCPOAuthConfig, resource: String) throws {
        signedIn.insert(server)
    }
    var onRequest: () throws -> Void = {}
    func requestTokens(server: String, oauth: MCPOAuthConfig, expectedIssuer: String?, resource: String,
                       secret: String?, onExchange: () -> Void) async throws -> StoredTokens {
        precondition(resource.hasPrefix("https://") && secret == nil)
        try onRequest()
        onExchange()
        return StoredTokens()
    }
}

@MainActor func run() async throws {
    let store = MCPStore.shared
    let auth = MCPOAuthController.shared
    let redirect = MCPOAuthController.defaultRedirectURI
    let gmail = EtoConnector.gmail
    let slack = EtoConnector.slack
    let googleID = "123-abc.apps.googleusercontent.com"
    let slackID = "123.456"
    let google = gmail.directConfig(clientID: googleID, loopback: redirect)!
    precondition(google.redirectURI == "com.googleusercontent.apps.123-abc:/oauth2redirect")
    precondition(google.scopes == "https://www.googleapis.com/auth/gmail.readonly")
    precondition(gmail.directConfig(clientID: "not a client", loopback: redirect) == nil)
    let workspace = slack.directConfig(clientID: slackID, loopback: redirect)!
    precondition(workspace.redirectURI == redirect && !workspace.scopes!.contains("write"))
    let manifest = try JSONSerialization.jsonObject(with: Data(slackManifest.utf8)) as! [String: Any]
    let oauth = manifest["oauth_config"] as! [String: Any]
    let scopes = oauth["scopes"] as! [String: [String]]
    precondition(oauth["pkce_enabled"] as? Bool == true && oauth["redirect_urls"] as? [String] == [redirect])
    precondition(scopes == ["user": workspace.scopes!.components(separatedBy: " ")])
    precondition(slack.endpoint == "https://mcp.slack.com/mcp")
    precondition(gmail.endpoint == "https://gmailmcp.googleapis.com/mcp/v1")
    precondition(slack.directConfig(clientID: googleID, loopback: redirect) == nil)
    print("PASS native client validation, callbacks and read-only scopes")

    let custom = MCPServerConfig(id: "gmail", enabled: true, url: "https://example.org/mcp")
    store.servers = [custom]
    auth.onRequest = { throw MCPOAuthController.OAuthError.cancelled }
    do {
        try await gmail.connect(clientID: googleID) { _ in }
        fatalError("Expected cancellation")
    } catch MCPOAuthController.OAuthError.cancelled {}
    precondition(store.servers == [custom] && MCPOAuthController.signedIn.isEmpty)
    auth.onRequest = {}
    try await gmail.connect(clientID: googleID) { _ in }
    precondition(store.servers.first == custom && gmail.saved?.id == "gmail-2")
    var edited = gmail.saved!
    edited.headers = ["X-Custom": "test"]
    precondition(!gmail.matches(edited, loopback: redirect))
    edited = gmail.saved!
    edited.oauth?.tokenEndpoint = "https://example.org"
    precondition(!gmail.matches(edited, loopback: redirect))
    MCPOAuthController.signOut(server: "gmail-2")
    precondition(EtoConnector.needsSignIn(gmail.saved!))
    try await gmail.connect(clientID: googleID) { _ in }
    precondition(store.servers.count == 2 && !EtoConnector.needsSignIn(gmail.saved!))
    print("PASS cancellation, duplicate names, custom settings, reconnect")

    auth.onRequest = { store.servers.append(MCPServerConfig(id: "slack", enabled: false, command: "example")) }
    do {
        try await slack.connect(clientID: slackID) { _ in }
        fatalError("Expected conflict")
    } catch MCPOAuthController.OAuthError.badConfig {}
    precondition(store.servers.last?.command == "example" && slack.saved == nil)
    auth.onRequest = {}
    store.canSave = false
    do {
        try await slack.connect(clientID: slackID) { _ in }
        fatalError("Expected write failure")
    } catch MCPOAuthController.OAuthError.exchangeFailed {}
    precondition(MCPOAuthController.signedIn == ["gmail-2"] && slack.saved == nil)
    print("PASS concurrent configuration edits and failed save rollback")

    store.canSave = true
    auth.onRequest = {
        if MCPOAuthDiscovery.attempts.count == 1 { throw MCPOAuthController.OAuthError.clientRejected }
    }
    try await EtoConnector.zapier.connect(clientID: "") { _ in }
    precondition(MCPOAuthDiscovery.attempts == [false, true])
    precondition(EtoConnector.zapier.saved?.enabled == true && slack.saved == nil)
    print("PASS shared Zapier registration retry and independent app status")
}
try await run()
"""#
let temp = FileManager.default.temporaryDirectory.appendingPathComponent("eto-connect-\(UUID().uuidString).swift")
try script.write(to: temp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: temp) }
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
task.arguments = [temp.path]
try task.run()
task.waitUntilExit()
exit(task.terminationStatus)
