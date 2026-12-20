import ClaudeAPI
import Foundation
import Testing
@testable import ClaudeAppAttest

@Suite struct DirectClaudeTests {
    @Test(arguments: [false, true])
    func messagesAndCounts(counting: Bool) async throws {
        let body = Data(#"{"model":"claude-sonnet-5","tools":[{"name":"calendar"}],"stream":true}"#.utf8)
        let reply = Data((counting ? #"{"input_tokens":20}"# : "event: message_stop\ndata: {}\n\n").utf8)
        let http = MockTransport(body: reply)
        let store = InMemoryAppAttestStore()
        try store.setToken(.init(value: "fixture", expiresAt: .distantFuture), for: "test")
        let session = AppAttestSession(clientID: "test", baseURL: URL(string: "https://stub.invalid")!,
                                       attestation: FakeAttestation(), store: store, transport: http)
        let (bytes, _) = try await DirectClaude.send(body: body, counting: counting, beta: "test-feature",
                                                     auth: session, http: http)
        var received = Data()
        for try await byte in bytes { received.append(byte) }
        #expect(received == reply)
        #expect(http.requests.count == 1)
        let request = try #require(http.lastRequest)
        let path = counting ? "/v1/messages/count_tokens" : "/v1/messages"
        #expect(request.url?.absoluteString == "https://api.anthropic.com" + path)
        #expect(request.httpMethod == "POST")
        #expect(request.httpBody == body)
        #expect(request.value(forHTTPHeaderField: "authorization") == "Bearer fixture")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "test-feature")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
    }

    @Test(arguments: [200, 401])
    func refreshesOnlyOnce(secondStatus: Int) async throws {
        let store = InMemoryAppAttestStore()
        try store.setToken(.init(value: "old", expiresAt: .distantFuture), for: "test")
        try store.setKeyID(FakeAttestation.keyID, for: "test")
        let auth = MockTransport(responses: [(200, WireFixtures.challengeBody),
                                              (200, WireFixtures.oauthBody(token: "new"))])
        let session = AppAttestSession(clientID: "test", baseURL: URL(string: "https://stub.invalid")!,
                                       attestation: FakeAttestation(), store: store, transport: auth)
        let http = MockTransport(responses: [(401, Data()), (secondStatus, Data())])
        let (_, response) = try await DirectClaude.send(body: Data("{}".utf8), counting: false,
                                                        beta: nil, auth: session, http: http)
        #expect((response as? HTTPURLResponse)?.statusCode == secondStatus)
        #expect(auth.requests.count == 2)
        #expect(http.requests.compactMap { $0.value(forHTTPHeaderField: "authorization") }
                == ["Bearer old", "Bearer new"])
        #expect(try store.token(for: "test")?.value == (secondStatus == 200 ? "new" : nil))
    }
}
