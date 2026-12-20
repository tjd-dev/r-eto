import Foundation

/// A worker pauses for one reply. A chat can have multiple independent
/// requests, each with its own answer controls and deadline.
struct EtoQuestion: Identifiable {
    enum Source {
        case worker(EtoTask)
        case card(PendingAsk)
    }

    let id: String
    let title: String
    let text: String
    let date: Date
    let source: Source
    let count: Int

    /// Only include questions explicitly addressed to the user. Don't infer
    /// requests by scanning chat text or copy a card into another chat's prompt.
    static func pending(work: [EtoTask], asks: [PendingAsk], now: Date = Date(),
                        titleForSession: (String) -> String?) -> [Self] {
        var questions = work.compactMap { task -> Self? in
            guard task.needsReply, let run = task.run, run.reason == .completed,
                  let text = run.userQuestion?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return nil }
            return Self(id: "worker-" + run.jobId, title: task.title, text: text,
                        date: task.date, source: .worker(task), count: 1)
        }
        for ask in asks where ask.state == .pending && !ask.consumed && !ask.isExpired(at: now) {
            guard let title = titleForSession(ask.sessionId),
                  ask.questions.indices.contains(ask.currentIndex),
                  ask.answers.count == ask.questions.count else { continue }
            let open = ask.questions.indices.filter { !ask.submitted.contains($0) }
            guard let first = open.first else { continue }
            let index = open.contains(ask.currentIndex) ? ask.currentIndex : first
            questions.append(Self(id: "card-" + ask.requestId, title: title,
                                  text: ask.questions[index].question, date: ask.createdAt,
                                  source: .card(ask), count: open.count))
        }
        return questions.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
    }
}
