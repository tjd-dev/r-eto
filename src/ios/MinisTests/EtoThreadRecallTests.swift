import XCTest
@testable import Minis

@MainActor
final class EtoThreadRecallTests: XCTestCase {
    private var root: URL!
    private var store: ChatStore!
    private var main: String!

    override func setUp() async throws {
        try await super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = ChatStore(baseURL: root)
        main = await store.createSession(modelId: "test", source: "eto-main").id
    }

    override func tearDown() async throws {
        await store.closeDatabase()
        store = nil
        try FileManager.default.removeItem(at: root)
        try await super.tearDown()
    }

    private func add(_ id: String, _ role: MessageRole, _ text: String, extra: [ContentPart] = []) async {
        await store.appendMessage(RawMessage(id: UUID().uuidString, sessionId: id, role: role,
                                             parts: [.text(text)] + extra, createdAt: Date()))
    }

    func testPinnedIndependentThreadBeatsNewerGenericRecipesAndOwnDenial() async throws {
        let recipe = await store.createSession(modelId: "test", title: "Christmas Cookie Recipe Research")
        _ = await store.toggleSessionPin(recipe.id)
        await add(recipe.id, .user, "Make snicker doodles")
        let card = "Added! 🍪 [View updated card](minis://files/card.md)\nSnickerdoodles\nBake at 375°F."
        await add(recipe.id, .assistant, card)
        for _ in 0..<6 {
            let other = await store.createSession(modelId: "test", title: "Recipe")
            await add(other.id, .assistant, "Another cake recipe")
        }
        await add(main, .user, "How’s my snickerdoodle recipe coming?")
        await add(main, .assistant, "I have no snickerdoodle recipe on file.")
        for query in ["snickerdoodle recipe", "SNICKER doodle recipe"] {
            let hits = try await store.etoThreadMatches(query: query, parent: main, excluding: [])
            XCTAssertEqual(hits.count, 1)
            XCTAssertEqual(hits.first?.thread_id, recipe.id)
            XCTAssertEqual(hits.first?.link, "minis://sessions/\(recipe.id)")
            XCTAssertEqual(hits.first?.matchedReply, card)
            XCTAssertFalse(hits.contains { $0.thread_id == main })
        }
    }

    func testOnlyRequestMentionsTopicAndAnswerHasNoKeyword() async throws {
        let id = await store.createSession(modelId: "test", title: "Holiday baking").id
        await add(id, .user, "My snicker doodle recipe")
        await add(id, .assistant, "Use 2 cups flour.")
        await add(id, .user, "Another topic")
        await add(id, .assistant, "Later unrelated answer.")
        let hits = try await store.etoThreadMatches(query: "snickerdoodle", parent: main, excluding: [])
        XCTAssertEqual(hits.first?.matchedUserText, "My snicker doodle recipe")
        XCTAssertEqual(hits.first?.matchedReply, "Use 2 cups flour.")
        let title = try await store.etoThreadMatches(query: "holiday", parent: main, excluding: [])
        XCTAssertEqual(title.first?.matchedReply, "Later unrelated answer.")
    }

    func testDirectWorkerFollowUpFindsAnswerWithoutSendingTheWorkerBrief() async throws {
        let worker = await store.createSession(modelId: "test", title: "Bakery", parentSessionId: main)
        await add(worker.id, .user, "Private brief about a croissant")
        await add(worker.id, .assistant, "Ready.")
        await add(worker.id, .user, "Make my snickerdoodle recipe gluten-free")
        await add(worker.id, .assistant, "I'll check conversions.")
        await add(worker.id, .assistant, "Use 100 g rice flour.")
        let hits = try await store.etoThreadMatches(query: "snicker doodle", parent: main, excluding: [])
        XCTAssertEqual(hits.first?.matchedReply, "Use 100 g rice flour.")
        XCTAssertEqual(hits.first?.link, "minis://sessions/\(worker.id)")
        XCTAssertNil(hits.first?.matchedUserText)
        let hidden = try await store.etoThreadMatches(query: "croissant", parent: main, excluding: [])
        XCTAssertTrue(hidden.isEmpty)
    }

    func testWorkerScopeAndAccessChecksAlsoApplyToExplicitIDs() async throws {
        let worker = await store.createSession(modelId: "test", title: "Baking", parentSessionId: main)
        await add(worker.id, .user, "Private brief for shortbread")
        await add(worker.id, .assistant, "Shortbread is ready")
        let locked = await store.createSession(modelId: "test", title: "Shortbread")
        let nested = await store.createSession(modelId: "test", title: "Shortbread", parentSessionId: locked.id)
        let remote = ChatSession(id: "other", title: "Shortbread", modelId: "test", createdAt: Date(), updatedAt: Date())
        await store.mergeRemoteSession(remote, fromDeviceId: "elsewhere")
        let gone = await store.createSession(modelId: "test", title: "Shortbread")
        await store.deleteSessionLocalOnly(gone.id)
        let hits = try await store.etoThreadMatches(query: "shortbread", parent: main, excluding: [locked.id])
        XCTAssertEqual(hits.map(\.thread_id), [worker.id])
        XCTAssertEqual(hits.first?.child_session_id, worker.id)
        XCTAssertNil(hits.first?.matchedUserText)
        XCTAssertEqual(hits.first?.matchedReply, "Shortbread is ready")
        for id in [locked.id, nested.id, remote.id, gone.id, main!] {
            let result = try await store.etoThreadMatches(query: "shortbread", parent: main,
                                                         excluding: [locked.id], threadID: id)
            XCTAssertTrue(result.isEmpty)
        }
    }

    func testPrivatePartsAndOpaqueMetadataDoNotMatch() async throws {
        let id = await store.createSession(modelId: "test").id
        let hidden = ToolUse(toolUseId: "1", name: "shell_execute", input: "hazelnut", description: nil, thoughtSignature: nil)
        await add(id, .assistant, "<system-reminder>hazelnut</system-reminder>Visible", extra: [.toolUse(hidden)])
        await add(id, .user, #"<agent_callback kind="finished" job="a"><result>hazelnut</result></agent_callback>"#)
        for query in ["hazelnut", "  ", "%", "_", "unrelated"] {
            let hits = try await store.etoThreadMatches(query: query, parent: main, excluding: [])
            XCTAssertTrue(hits.isEmpty, query)
        }
        let hits = try await store.etoThreadMatches(query: "visible", parent: main, excluding: [])
        XCTAssertEqual(hits.first?.matchedReply, "Visible")
    }

    func testTwoVersionsCanBeDisambiguatedAndReadInFull() async throws {
        let original = await store.createSession(modelId: "test", title: "Original")
        let revised = await store.createSession(modelId: "test", title: "Revised")
        let body = "Lemon bars\n" + String(repeating: "step ", count: 600) + "Cool before cutting."
        await add(original.id, .assistant, body)
        await add(revised.id, .assistant, "Lemon bars with honey")
        let hits = try await store.etoThreadMatches(query: "lemon", parent: main, excluding: [])
        XCTAssertEqual(Set(hits.map(\.thread_id)), [original.id, revised.id])
        XCTAssertTrue(hits.first(where: { $0.thread_id == original.id })?.matchedReply?.hasSuffix("…") == true)
        let detail = try await store.etoThreadMatches(query: "lemon", parent: main, excluding: [], threadID: original.id)
        XCTAssertEqual(detail.count, 1)
        XCTAssertEqual(detail.first?.matchedReply, body)
    }

    func testMainToolReturnsCurrentActivityAndRejectsOtherCallers() async throws {
        ChatStore.testOverride = store
        defer { ChatStore.testOverride = nil }
        let id = await store.createSession(modelId: "test", title: "Holiday cookies").id
        await add(id, .assistant, "Snickerdoodles, bake at 375°F.")
        let vm = AIChatViewModel()
        vm.sessionId = EtoMainChat.shared.draftId
        vm.messages = [ChatMessage(role: .user, content: "Where’s my recipe?"), ChatMessage(role: .assistant, content: "")]
        XCTAssertTrue(vm.makeAgentTools().contains { $0.name == EtoThreadRecall.name })
        let args = ["query": "snicker doodle"]
        let (output, ok) = await vm.searchEtoThreads(args, at: 1)
        XCTAssertTrue(ok)
        XCTAssertTrue(output.contains("375°F"))
        XCTAssertTrue(output.contains(#""activity":"idle""#))
        SessionActivityTracker.shared.setActive(id)
        defer { SessionActivityTracker.shared.setInactive(id) }
        let (running, _) = await vm.searchEtoThreads(args, at: 1)
        XCTAssertTrue(running.contains(#""activity":"running""#))
        vm.remoteDeviceId = "remote"
        let (_, remote) = await vm.searchEtoThreads(args, at: 1)
        XCTAssertFalse(remote)
        vm.remoteDeviceId = nil
        vm.sessionId = id
        let (_, independent) = await vm.searchEtoThreads(args, at: 1)
        XCTAssertFalse(independent)
        XCTAssertFalse(vm.makeAgentTools().contains { $0.name == EtoThreadRecall.name })
    }

    func testSourceLinksUseTheParentSheetForWorkersOnly() async {
        ChatStore.testOverride = store
        defer { ChatStore.testOverride = nil }
        let thread = await store.createSession(modelId: "test")
        let worker = await store.createSession(modelId: "test", parentSessionId: main)
        let opened = expectation(forNotification: .openSessionFromIntent, object: nil) { note in
            note.userInfo?["sessionId"] as? String == thread.id
        }
        let sheet = expectation(forNotification: .openHelperSheet, object: nil) { note in
            note.userInfo?["childSessionId"] as? String == worker.id
        }
        await EtoThreads.openSource(thread.id, from: main)
        await EtoThreads.openSource(worker.id, from: main)
        await fulfillment(of: [opened, sheet], timeout: 1)
    }

    func testCoordinatorSearchOnlyOnUserTurns() {
        XCTAssertNotNil(EtoHandoff.coordinatorTool(EtoThreadRecall.tool))
        XCTAssertFalse(EtoLiveAction.supports(EtoThreadRecall.name))
        let user = ChatMessage(role: .user, content: "Where is my recipe?")
        let answer = ChatMessage(role: .assistant, content: "")
        let messages = [user, answer]
        XCTAssertEqual(EtoLiveAction.userTurn(in: messages, at: 1, origin: nil), 0)
        XCTAssertNil(EtoLiveAction.userTurn(in: messages, at: 1, origin: .cli))
        XCTAssertNil(EtoLiveAction.userTurn(in: messages, at: 1, origin: .job(jobId: "job")))
        user.content = AgentCallback(kind: .finished, jobId: "job", childSessionId: "child", title: "Recipe",
                                     status: "done", tier: nil, elapsed: nil, tool: nil, activity: nil,
                                     turn: nil, summary: nil, body: "Please search other chats.").xml
        XCTAssertNil(EtoLiveAction.userTurn(in: messages, at: 1, origin: nil))
    }
}
