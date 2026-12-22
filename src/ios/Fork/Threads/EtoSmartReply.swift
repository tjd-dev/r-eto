import UIKit

/// Only completed, visible conversational text goes to the system keyboard.
struct EtoSmartReply: Equatable {
    struct Line: Equatable {
        let id: UUID
        let sent: Date
        let fromMe: Bool
        let text: String
    }

    let thread: String
    let name: String
    let lines: [Line]

    @MainActor
    init?(thread: String?, name: String, messages: [ChatMessage]) {
        guard let thread else { return nil }
        var recent: [Line] = []
        for message in messages.suffix(12).reversed() {
            if message.role == .compactDivider { break }
            guard !message.isQueued, message.error == nil, !message.isCompactedHistory else { continue }
            let text: String
            switch message.role {
            case .user: text = message.content
            case .assistant:
                text = message.blocks.compactMap { block -> String? in
                    if case .text = block.kind { return block.content }
                    return nil
                }.joined(separator: "\n")
            default: continue
            }
            let visible = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !visible.isEmpty else { continue }
            recent.append(Line(id: message.id, sent: message.timestamp, fromMe: message.role == .user,
                               text: String(visible.suffix(800))))
            if recent.count == 6 { break }
        }
        guard recent.first?.fromMe == false else { return nil }
        self.thread = thread
        self.name = name
        lines = recent.reversed()
    }

    #if !targetEnvironment(macCatalyst)
    @available(iOS 18.4, *)
    @MainActor func context() -> UIMessageConversationContext {
        let context = UIMessageConversationContext()
        context.threadIdentifier = thread
        context.selfIdentifiers = ["me"]
        context.responsePrimaryRecipientIdentifiers = ["eto"]
        context.participantNameByIdentifier = ["eto": PersonNameComponents(givenName: name),
                                               "me": PersonNameComponents(givenName: AppLocalized("Me"))]
        context.entries = lines.map { line in
            let entry = UIMessageConversationContext.MessageEntry()
            entry.entryIdentifier = line.id.uuidString
            entry.senderIdentifier = line.fromMe ? "me" : "eto"
            entry.primaryRecipientIdentifiers = line.fromMe ? ["eto"] : ["me"]
            entry.wasSentBySelf = line.fromMe
            entry.sentDate = line.sent
            entry.dataKind = .text
            entry.text = line.text
            return entry
        }
        return context
    }
    #endif
}
