import Foundation

/// A local heuristic for a short, direct request. Keep only a category and
/// the current consent. This must never select, retry or execute a tool.
struct EtoMissedTool {
    let tool: EtoToolFailure.Tool
    let grant: UUID

    init?(request: String, offered: [String], grant: UUID?) {
        guard let grant, request.utf8.count <= 200, !request.contains(where: \.isNewline) else { return nil }
        let text = request.lowercased().replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"^(?:hey eto,? |eto,? )?(?:(?:can|could|would|will) you )?(?:please )?"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?:,? please)?[.!?]*$"#, with: "", options: .regularExpression)
        func matches(_ pattern: String) -> Bool {
            text.range(of: pattern, options: .regularExpression) != nil
        }
        guard !matches(#"\b(?:not|never|if|when|after|before|unless|instead|then|and|or|except|without|pretend|example|explain|tomorrow at|later|in \d+|at \d+)\b"#) else { return nil }
        let target = #"(?:[a-z0-9'-]+ ){0,5}(?:lights?|lamps?)(?: in (?:[a-z0-9'-]+ ){0,3}[a-z0-9'-]+)?"#
        if offered.contains("homekit"), !matches(#"\b(?:traffic|check engine|indicator|warning|flash|car|keyboard|screen|video|photo|game|song|movie|simulation)\b"#),
           matches("^(?:(?:turn|switch) (?:on|off) \(target)|(?:turn|switch) \(target) (?:on|off)|(?:dim|brighten|set) \(target) to [0-9]{1,3}(?:%| percent)|(?:dim|brighten) \(target)|lights (?:on|off))$") {
            tool = .homekit_lights
        } else if offered.contains("homekit"), matches("^(?:is|are) \(target) (?:on|off)$") {
            tool = .homekit_get
        } else if offered.contains("calendar_events"),
                  matches(#"^(?:(?:what's|what is) on my (?:calendar|schedule)|(?:show|check|list)(?: me)? my (?:calendar|schedule|meetings|appointments))(?: (?:for )?(?:today|tomorrow|this week|next week))?$"#) {
            tool = .calendar_events
        } else if offered.contains("contacts_lookup"),
                  matches(#"^(?:(?:find|look up) (?:[a-z'-]+ ){1,4}in my contacts|search my contacts for (?:[a-z'-]+ ){0,3}[a-z'-]+)$"#) {
            tool = .contacts_lookup
        } else { return nil }
        self.grant = grant
    }

    func report(reply: String, seconds: TimeInterval) -> EtoToolFailure? {
        guard reply.utf8.count <= 2048, !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !reply.contains("?"), !reply.contains("？"),
              reply.range(of: #"\b(which|clarify|specify|confirm|tell me|let me know|need (?:a |the |your |more )?(?:room|name|permission|access|details|information)|grant access|enable access|allow access|permission denied|please choose|please select)\b"#,
                          options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        return .current(tool, .no_tool_call, duration: .init(seconds: seconds))
    }
}
