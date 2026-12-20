#!/usr/bin/env swift
// Exercise the production stores, scope checks and list projection without
// an account, network calls or any access to the app's real conversation data.
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
func read(_ path: String) throws -> String {
    try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
}
let source = try read("Agent/Jobs/SubAgentTermination.swift")
let core = source[source.range(of: "// BEGIN SubAgentTerminationCore")!.upperBound..<source.range(of: "// END SubAgentTerminationCore")!.lowerBound]
let todos = try read("Fork/Threads/EtoTodos.swift")
let tasks = try read("Fork/Threads/EtoTask.swift")
let questions = try read("Fork/Threads/EtoQuestions.swift")
let askSource = try read("Agent/Chat/UserAskCore.swift")
let askCore = askSource[askSource.range(of: "// BEGIN UserAskCore")!.upperBound..<askSource.range(of: "// END UserAskCore")!.lowerBound]
let model = todos[..<todos.range(of: "    static let tool")!.lowerBound] + "}\n" + todos[todos.range(of: "extension AIChatViewModel")!.lowerBound...]
let test = #"""
import Foundation
import Combine
enum AppDirectories {
    static let library = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
}
func AppLocalized(_ value: String) -> String { value }
enum HelperBlockInfo {
    static func etoStatus(for run: SubAgentTermination) -> String { run.reason.rawValue }
}
@MainActor final class AgentJobRegistry {
    static let shared = AgentJobRegistry()
    struct Queued { let parentSessionId: String, toolUseId: String, args: [String:Any]; let queuedAt = Date() }
    struct Job { let title: String }
    var queuedDelegations = [Queued]()
    var jobs = [String:Job]()
}
@MainActor final class SessionLockStore {
    static let shared = SessionLockStore()
    var locked: String?
    func isVisuallyLocked(_ id: String) -> Bool { id == locked }
}
@MainActor final class EtoMainChat {
    static let shared = EtoMainChat()
    func isMain(_ id: String?) -> Bool { id == "main" }
}
@MainActor final class AIChatViewModel {
    struct Config { var parentSessionId: String, jobId: String }
    var helperConfig: Config?
    var sessionId: String? = "main"
    var remoteDeviceId: String?
    var isHelper: Bool { helperConfig != nil }
}
\#(core)
\#(model)
\#(tasks)
\#(askCore)
\#(questions)
@MainActor func check() throws {
    let folder = AppDirectories.library
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    var list = EtoChecklist()
    precondition(list.update("add", lines:"Pack notebook\n- [ ] Pack  notebook.\n• PACK NOTEBOOK\n* Pack notebook"))
    precondition(list.open.count == 1)
    let id = list.open[0].id
    precondition(list.update("complete", lines: "pack notebook"))
    precondition(!list.update("add", lines: "Pack notebook") && list.open.isEmpty)
    precondition(list.update("reopen", lines: "Pack notebook") && list.open.first?.id == id)
    precondition(!list.update("add", lines: "   \n  ") && !list.update("add", lines: "- [ ] "))
    precondition(!list.update("add", lines: Array(repeating: "step", count: 25).joined(separator: "\n")))
    precondition(!list.update("delete", lines: "Pack notebook"))
    for i in 1...49 { precondition(list.update("add", lines: "Verify step " + String(i))) }
    precondition(!list.update("add", lines: "One too many") && list.open.count == 50)
    precondition(list.update("complete", lines: "Verify step 1\nVerify step 2"))
    precondition(list.open.count == 48 && list.update("add", lines: "Another task"))
    print("PASS normalization, explicit reopening, stable IDs, invalid batches and list limits")
    precondition(EtoChecklist.milestones("Just one") == nil)
    precondition(EtoChecklist.milestones("Which size?\nChoose size") == nil)
    precondition(EtoChecklist.milestones("Do A\nDo A.") == nil)
    precondition(EtoChecklist.milestones("A\nB\nC\nD\nE\nF\nG") == nil)
    let main = AIChatViewModel()
    let store = SubAgentTerminationStore.shared
    let registry = AgentJobRegistry.shared
    let worker = AIChatViewModel()
    worker.sessionId = "child"
    worker.helperConfig = .init(parentSessionId: "main", jobId: "job")
    let add: [String: Any] = ["action":"add", "items":"Keep receipt\nBook tickets"]
    precondition(main.updateEtoChecklist(add).1 && main.updateEtoChecklist(add).1)
    precondition(!main.updateEtoChecklist(["action":"complete","items":"Keep receipt\nUnknown"]).1)
    precondition(!main.updateEtoChecklist(["action":"add","items":String(repeating:"x",count:201)]).1)
    let restored = EtoTodos(url: folder.appendingPathComponent("eto-todos.json"))
    precondition(restored.list.open.count == 2)
    precondition(!worker.updateEtoChecklist(add).1 && !worker.etoChecklistContext.contains("receipt"))
    print("PASS durable, deduplicated main checklist and atomic validation")
    registry.jobs["job"] = .init(title: "Research fares")
    store.begin(sessionId: "child", jobId: "job", parentSessionId: "main",
                milestones: EtoChecklist.milestones("Compare fares\nConfirm dates"))
    precondition(store.record(for: "child")?.checklist?.open.count == 2)
    store.begin(sessionId: "other", jobId: "job2", parentSessionId: "elsewhere")
    store.restoreTaskTitles(["child":"Research fares", "other":"Wrong parent"], parent: "main")
    precondition(store.record(for: "child")?.taskTitle == "Research fares" && store.record(for: "other")?.taskTitle == nil)
    precondition(worker.updateEtoChecklist(["action":"add","items":"Compare fares\nConfirm dates"]).1)
    precondition(worker.updateEtoChecklist(["action":"complete","items":"Compare fares"]).1)
    func rows() -> [EtoTask] { EtoTask.rows(parent: "main") }
    let now = Date()
    func inbox(_ asks: [PendingAsk] = []) -> [EtoQuestion] {
        EtoQuestion.pending(work: rows(), asks: asks, now: now) { id in
            guard !SessionLockStore.shared.isVisuallyLocked(id) else { return nil }
            return ["trip":"Trip", "menu":"Dinner"][id]
        }
    }
    precondition(rows().count == 1 && rows()[0].working && rows()[0].detail == "Confirm dates")
    precondition(!main.etoChecklistContext.contains("Confirm dates"))
    var run = SubAgentTermination(sessionId:"child", jobId:"job", parentSessionId:"main", reason:.completed, startedAt:Date())
    run.questionState = .reviewing
    run.userQuestion = "Which day?"
    run.taskTitle = "Research fares"
    store.end(run)
    precondition(rows()[0].working && !rows()[0].needsReply && rows()[0].detail != run.userQuestion)
    precondition(inbox().isEmpty)
    run.questionState = .waiting
    store.end(run)
    precondition(rows()[0].needsReply && rows()[0].detail == "Which day?")
    let finish = ["action":"complete","items":"Keep receipt\nBook tickets"]
    let (ack, saved) = main.updateEtoChecklist(finish)
    precondition(saved && EtoTodos.shared.list.open.isEmpty && rows()[0].needsReply)
    precondition(!ack.contains("Which day?") && !ack.contains("No open") && !ack.contains("Research fares"))
    let (replay, ok) = main.updateEtoChecklist(finish)
    precondition(ok && replay != ack)
    let query = ["action":"list"]
    precondition(main.updateEtoChecklist(query).0.contains("Research fares"))
    precondition(!worker.updateEtoChecklist(query).1)
    print("PASS checking off the last personal item preserves pending work without repeating the question")
    var second = SubAgentTermination(sessionId:"another",jobId:"job3",parentSessionId:"main",reason:.completed,startedAt:Date())
    second.questionState = .waiting
    second.taskTitle = "Choose a badge"
    second.userQuestion = "Which \"color\"?"
    store.end(second)
    func pending() throws -> [String: String] {
        guard let json = EtoTask.pendingQuestions(parent: "main") else { return [:] }
        let data = try JSONDecoder().decode([[String:String]].self, from: Data(json.utf8))
        return Dictionary(uniqueKeysWithValues: data.map { ($0["child_session_id"]!, $0["question"]!) })
    }
    let both = try pending()
    precondition(both == ["child":"Which day?", "another":"Which \"color\"?"])
    let choice = UserAskQuestion(type: .options, question: "Which day?", header: nil, options: nil,
                                 multiSelect: false, impact: nil, risk: .medium, defaultValue: nil)
    let confirm = UserAskQuestion(type: .confirm, question: "Reserve a seat?", header: nil, options: nil,
                                  multiSelect: false, impact: "Test only", risk: .medium, defaultValue: nil)
    var trip = PendingAsk(requestId:"trip-card", sessionId:"trip", toolCallId:"t", questions:[choice,confirm],
                          createdAt:now.addingTimeInterval(-5), timeoutMinutes:1)
    var menu = PendingAsk(requestId:"menu-card", sessionId:"menu", toolCallId:"m", questions:[choice],
                          createdAt:trip.createdAt, timeoutMinutes:0)
    let all = inbox([trip,menu])
    precondition(all.count == 4 && all.reduce(0) { $0 + $1.count } == 5)
    precondition(all.prefix(2).map(\.title) == ["Dinner","Trip"] && all.filter { $0.text == "Which day?" }.count == 3)
    precondition(inbox([menu,trip]).map(\.id) == all.map(\.id))
    precondition(Set(all.map(\.id)).count == 4)
    trip.answers[0].otherText = "Friday"
    _ = trip.submit(0, now: now)
    let advanced = inbox([trip,menu])
    precondition(advanced[1].text == "Reserve a seat?" && advanced[1].count == 1 && advanced[1].id == all[1].id)
    guard case .card(let original) = advanced[1].source else { preconditionFailure() }
    precondition(original.questions[1].type == .confirm && original.answers[1].confirmChoice == nil)
    SessionLockStore.shared.locked = "trip"
    precondition(inbox([trip,menu]).count == 3)
    SessionLockStore.shared.locked = nil
    menu.state = .answered
    trip.expiresAt = now
    precondition(inbox([trip,menu]).count == 2)
    trip.expiresAt = nil
    trip.sessionId = "deleted"
    precondition(inbox([trip]).count == 2)
    print("PASS worker and chat questions share an ordered inbox, preserve confirmations and drop locked, expired, answered or deleted cards")
    store.begin(sessionId:"another",jobId:"resumed",parentSessionId:"main")
    precondition(inbox().map(\.id) == ["worker-job"])
    let remaining = try pending()
    precondition(remaining == ["child":"Which day?"])
    store.forgetTask("another")
    print("PASS two pending questions stay bound to their own threads and resolve independently")
    registry.queuedDelegations = [.init(parentSessionId: "main", toolUseId:"queued", args:["tool_title":"Schedule"]),
                                  .init(parentSessionId:"elsewhere",toolUseId:"foreign",args:[:])]
    registry.jobs["live-job"] = .init(title:"Research")
    store.begin(sessionId:"live", jobId:"live-job", parentSessionId:"main")
    for reason in [SubAgentTermination.Reason.cancelled, .timeout, .toolError, .modelError, .interrupted, .stalled] {
        store.end(.init(sessionId: "stopped", jobId:"last", parentSessionId:"main", reason:reason, startedAt:Date()))
        precondition(rows().map(\.id) == ["child","live","queued","stopped"])
        precondition(!rows().last!.needsReply && !rows().last!.finished)
    }
    registry.queuedDelegations = []
    store.forgetTask("live")
    store.forgetTask("stopped")
    print("PASS questions first, then running and queued tasks, without false finishes or cross-parent rows")
    let reloaded = SubAgentTerminationStore(fileURL: SubAgentTerminationStore.defaultURL)
    precondition(reloaded.awaitingAnswers(parent:"main") == ["child"])
    precondition(reloaded.record(for:"child")?.checklist?.open.first?.text == "Confirm dates")
    SessionLockStore.shared.locked = "child"
    precondition(rows().isEmpty && EtoTask.pendingQuestions(parent: "main") == nil)
    precondition(!main.updateEtoChecklist(query).0.contains("Research fares"))
    SessionLockStore.shared.locked = nil
    print("PASS child isolation, persisted steps, private review, waiting and lock")
    registry.queuedDelegations = [.init(parentSessionId:"main",toolUseId:"t",args:["__resume_child":"child"])]
    precondition(rows().count == 1 && rows()[0].queued && !rows()[0].needsReply)
    precondition(inbox().isEmpty)
    precondition(EtoTask.pendingQuestions(parent: "main") == nil)
    registry.queuedDelegations = []
    store.begin(sessionId:"child",jobId:"new",parentSessionId:"main")
    precondition(rows()[0].run?.reason == .interrupted)
    registry.jobs["new"] = .init(title: "Continue")
    precondition(rows()[0].working && rows()[0].title == "Research fares" && rows()[0].run?.userQuestion == nil)
    precondition(!worker.updateEtoChecklist(add).1)
    store.end(run)
    precondition(rows()[0].working && !rows()[0].needsReply)
    store.end(.init(sessionId:"child",jobId:"new",parentSessionId:"main",reason:.completed,startedAt:Date()))
    precondition(rows()[0].finished && rows()[0].run?.checklist?.open.count == 1)
    store.forgetTask("child")
    precondition(rows().isEmpty)
    main.remoteDeviceId = "remote"
    precondition(!main.updateEtoChecklist(add).1)
    print("PASS queued reply, restart, stale writer, completion and deletion")
}
try await check()
"""#
let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".swift")
defer { try? FileManager.default.removeItem(at: file) }
try test.write(to: file, atomically: true, encoding: .utf8)
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
process.arguments = [file.path]
try process.run()
process.waitUntilExit()
exit(process.terminationStatus)
