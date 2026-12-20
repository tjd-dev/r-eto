import Foundation

/// A projection of actual jobs. No second, independently mutable copy of
/// "done" or "waiting" that could disagree with a resumed thread.
struct EtoTask: Identifiable {
    let id: String
    let title: String
    let run: SubAgentTermination?
    let queued: Bool
    let date: Date

    var needsReply: Bool { !queued && run?.questionState == .waiting }
    var working: Bool { !queued && (run?.reason == .running || run?.questionState == .reviewing) }
    var finished: Bool { !queued && run?.reason == .completed && run?.questionState == nil }
    var priority: Int { needsReply ? 0 : working ? 1 : queued ? 2 : 3 }
    var status: String {
        if queued { return AppLocalized("Queued") }
        guard let run else { return "" }
        return HelperBlockInfo.etoStatus(for: run)
    }
    var detail: String {
        if needsReply, let question = run?.userQuestion, !question.isEmpty { return question }
        if working, let step = run?.checklist?.open.first { return step.text }
        return status
    }

    /// Retain the association even when earlier chat messages have been
    /// summarized. Use the same visibility and resume rules as the task list.
    @MainActor static func pendingQuestions(parent: String) -> String? {
        let questions = rows(parent: parent).filter(\.needsReply).map {
            ["child_session_id": $0.id, "title": $0.title, "question": $0.detail]
        }
        guard !questions.isEmpty, let data = try? JSONEncoder().encode(questions) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    @MainActor static func rows(parent: String) -> [Self] {
        let registry = AgentJobRegistry.shared
        let queue = registry.queuedDelegations.filter { $0.parentSessionId == parent }
        let resumed = Set(queue.compactMap { $0.args["__resume_child"] as? String })
        var tasks = queue.compactMap { item -> Self? in
            guard item.args["__resume_child"] == nil else { return nil }
            return Self(id: item.toolUseId, title: item.args["tool_title"] as? String ?? AppLocalized("Task"),
                        run: nil, queued: true, date: item.queuedAt)
        }
        for var run in SubAgentTerminationStore.shared.tasks(parent: parent) {
            guard !SessionLockStore.shared.isVisuallyLocked(run.sessionId) else { continue }
            let job = registry.jobs[run.jobId]
            if run.reason == .running && job == nil { run.reason = .interrupted }
            let title = run.taskTitle ?? job?.title ?? AppLocalized("Task")
            tasks.append(Self(id: run.sessionId, title: title, run: run, queued: resumed.contains(run.sessionId),
                              date: run.endedAt ?? run.startedAt))
        }
        return tasks.sorted { $0.priority == $1.priority ? $0.date > $1.date : $0.priority < $1.priority }
    }
}
