#if DEBUG && targetEnvironment(simulator)
import Foundation

extension ChatStore {
    /// Opt in with -eto.seedChats YES on a local simulator. Repeated launches
    /// keep edits and avoid adding the same examples to the store twice.
    func seedEtoSamples() {
        let source = "eto-search-qa"
        let titles = Set(listSessions().filter { $0.source == source }.compactMap(\.title))
        let examples = [
            ("Morning coffee", "What ratio should I use for a pour-over?", "Try 20 grams of coffee and 320 grams of water. Bloom for 40 seconds."),
            ("Bikes on Belle Isle", "Where should we meet?", "Start at the fountain, then ride clockwise past the conservatory."),
            ("Voice memo cleanup", "What should I trim?", "Leave a half second before the first word. Keep the room tone."),
            ("Winter garden", "Which bulbs go in the blue planter?", "Use three snowdrops and a handful of crocuses."),
            ("Gift ideas for Sam", "Something for an amateur astronomer?", "A red flashlight and a pocket star atlas would be useful."),
            ("Lake house checklist", "What did we forget last spring?", "Bring the spare kayak paddle and a battery for the water sensor."),
            ("Planning a long weekend in Montréal with two kids and a dog", "What works on a rainy day?", "Visit the Biodôme and stop for bagels afterward."),
            ("Studio lighting", "Where should I put the key light?", "Start at 45 degrees, just above eye level."),
            ("Pantry inventory", "Do we have ingredients for dinner?", "You have arborio rice, saffron, and vegetable stock."),
            ("Sunday dinner", "How do I finish the risotto?", "Fold in butter and grated parmesan off the heat. Add lemon zest."),
            ("Garden watering", "How often should I water the basil?", "Check the soil every morning. Water when the first inch feels dry."),
            ("Detroit river walk", "Can we get coffee near the trail?", "Pack a thermos and start at the carousel.")
        ]
        for (title, prompt, reply) in examples where !titles.contains(title) {
            let chat = createSession(modelId: "sample", title: title, source: source)
            let messages = [prompt, reply].enumerated().map { index, text in
                RawMessage(id: UUID().uuidString.lowercased(), sessionId: chat.id,
                           role: index == 0 ? .user : .assistant, parts: [.text(text)],
                           createdAt: Date().addingTimeInterval(Double(index - 1)),
                           tokenUsage: nil, reasoningContent: nil, streamInterruptCount: 0, sortOrder: 0)
            }
            appendMessages(messages)
        }
    }
}
#endif
