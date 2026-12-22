import Foundation
import CryptoKit

struct EtoEntry: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case note, pet, family, recipe, link, image, file, dream
    }
    var id = UUID()
    var kind: Kind
    var title: String
    var body: String
    let thread: String
    let source: String
    var revision = 1
    var locked = false
    var updated = Date()
    var due: Date?
    var imageExtension: String?
    var fileName: String? {
        if let imageExtension { return "Images/\(id).\(imageExtension)" }
        return kind == .file ? "Documents/\(id).md" : nil
    }
}

struct EtoLibraryIndex {
    enum Failure: Error { case invalid, protectedEntry, duplicate, unavailable }
    private struct Catalog: Codable {
        var entries = [EtoEntry]()
        var suppressed = Set<String>()
        var lastDream: Date?
    }

    let root: URL
    private var catalog = Catalog()
    private var postings = [String: Set<UUID>]()
    private var fingerprints = [UUID: Set<String>]()
    private var rows = [UUID: EtoEntry]()
    private var url: URL { root.appendingPathComponent("Library.json") }

    init(root: URL) throws {
        self.root = root
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        if fm.fileExists(atPath: url.path) {
            catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
        }
        for entry in catalog.entries { index(entry) }
        // A crash between an atomic catalog write and file cleanup is recoverable.
        let live = Set(catalog.entries.compactMap(\.fileName))
        for folder in ["Images", "Documents"] {
            let dir = root.appendingPathComponent(folder)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for file in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                where UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil &&
                    !live.contains(folder + "/" + file.lastPathComponent) {
                try fm.removeItem(at: file)
            }
        }
    }

    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func digest(_ text: String) -> String {
        Data(SHA256.hash(data: Data(words(text).joined(separator: " ").utf8))).base64EncodedString()
    }

    private mutating func index(_ entry: EtoEntry) {
        rows[entry.id] = entry
        fingerprints[entry.id] = keys(entry)
        for term in Set(Self.words(entry.kind.rawValue + " " + entry.title + " " + entry.body)) {
            postings[term, default: []].insert(entry.id)
        }
    }

    func search(_ query: String, excluding locked: Set<String>, kind: EtoEntry.Kind? = nil,
                thread: String? = nil) -> [EtoEntry] {
        let terms = Set(Self.words(String(query.prefix(240))).prefix(12))
        var scores = [UUID: Int]()
        for term in terms {
            var ids = postings[term] ?? []
            if term.count >= 2 {
                for (word, matches) in postings where word.hasPrefix(term) { ids.formUnion(matches) }
            }
            for id in ids {
                guard let entry = rows[id] else { continue }
                let title = Self.words(entry.title)
                scores[id, default: 0] += 10 + (title.contains(term) ? 4 : 0) + (postings[term]?.contains(id) == true ? 2 : 0)
            }
        }
        let candidates = terms.isEmpty ? catalog.entries : scores.keys.compactMap { rows[$0] }
        return candidates.filter {
            $0.kind != .dream && !locked.contains($0.thread) && (kind == nil || kind == $0.kind) &&
            (thread == nil || thread == $0.thread)
        }.sorted {
            let a = scores[$0.id, default: 0], b = scores[$1.id, default: 0]
            return a == b ? $0.updated > $1.updated : a > b
        }
    }

    func entry(_ id: UUID) -> EtoEntry? { rows[id] }

    private mutating func commit(_ next: Catalog) throws {
        try JSONEncoder().encode(next).write(to: url, options: [.atomic, .completeFileProtection])
        let live = Set(next.entries.map(\.id))
        for old in catalog.entries where !live.contains(old.id) { unindex(old) }
        for item in next.entries where rows[item.id] != item {
            if let old = rows[item.id] { unindex(old) }
            index(item)
        }
        catalog = next
    }

    private mutating func unindex(_ item: EtoEntry) {
        rows[item.id] = nil
        fingerprints[item.id] = nil
        for term in Set(Self.words(item.kind.rawValue + " " + item.title + " " + item.body)) {
            postings[term]?.remove(item.id)
            if postings[term]?.isEmpty == true { postings[term] = nil }
        }
    }

    private func keys(_ entry: EtoEntry) -> Set<String> {
        let scope = entry.kind == .dream ? "dream " : (entry.kind == .file ? "document " : "memory ")
        return [Self.digest(scope + "title " + entry.title), Self.digest(scope + "body " + entry.body)]
    }

    mutating func insert(_ entry: EtoEntry, user: Bool = false, image: Data? = nil) throws {
        guard !Self.words(entry.title).isEmpty, entry.title.count <= 120, !entry.body.isEmpty,
              entry.body.utf8.count <= 64000, rows[entry.id] == nil,
              (entry.kind == .image) == (image != nil), (entry.imageExtension != nil) == (image != nil),
              image == nil || (["jpg", "png", "webp", "gif"].contains(entry.imageExtension ?? "") &&
                              (image?.count ?? 0) <= 12_000_000) else { throw Failure.invalid }
        let fingerprints = keys(entry)
        guard user || (catalog.suppressed.isDisjoint(with: fingerprints) &&
            !self.fingerprints.values.contains { !$0.isDisjoint(with: fingerprints) }) else { throw Failure.duplicate }
        var next = catalog
        next.entries.append(entry)
        if let file = entry.fileName {
            let dest = root.appendingPathComponent(file)
            try (image ?? Data(entry.body.utf8)).write(to: dest, options: [.atomic, .completeFileProtection])
            do { try commit(next) } catch { try? FileManager.default.removeItem(at: dest); throw error }
        } else {
            try commit(next)
        }
    }

    mutating func edit(_ original: EtoEntry, title: String, body: String, locked: Bool, user: Bool) throws {
        guard let i = catalog.entries.firstIndex(of: original), original.kind != .file, original.kind != .dream,
              user || (!original.locked && !locked && original.title == title),
              !Self.words(title).isEmpty, title.count <= 120, !body.isEmpty, body.utf8.count <= 8000
        else { throw Failure.protectedEntry }
        var next = catalog
        if user && (title != original.title || body != original.body) {
            next.suppressed.formUnion(keys(original))
        }
        next.entries[i].title = title
        next.entries[i].body = body
        next.entries[i].locked = locked || (user && (original.title != title || original.body != body))
        next.entries[i].revision += 1
        next.entries[i].updated = Date()
        try commit(next)
    }

    mutating func remove(_ entries: [EtoEntry], now: Date = Date()) throws {
        var next = catalog
        for entry in entries {
            guard let i = next.entries.firstIndex(of: entry) else { throw Failure.invalid }
            next.entries.remove(at: i)
            next.suppressed.formUnion(keys(entry))
            if entry.kind == .dream { next.lastDream = now }
        }
        try commit(next)
        for entry in entries {
            if let file = entry.fileName { try FileManager.default.removeItem(at: root.appendingPathComponent(file)) }
        }
    }

    mutating func clear(thread: String? = nil, dreamsOnly: Bool = false) throws {
        let matches = catalog.entries.filter {
            (thread == nil || $0.thread == thread) && (!dreamsOnly || $0.kind == .dream)
        }
        if !matches.isEmpty { try remove(matches) }
    }

    static func artifact(_ text: String) -> String? {
        guard (300...64000).contains(text.utf8.count) else { return nil }
        let lines = text.split(separator: "\n")
        guard let heading = lines.first, heading.hasPrefix("# "), heading.count <= 112,
              lines.filter({ $0.hasPrefix("## ") }).count >= 2,
              !sensitive(text) else { return nil }
        return String(heading.dropFirst(2))
    }

    static func sensitive(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["password", "passcode", "secret", "api key", "api_key", "bearer ", "private key", "token=",
                "credit card", "diagnosis", "prescription", "social security"].contains { lower.contains($0) }
    }

    static func splitSummary(_ summary: String) -> (text: String, suggestion: String?) {
        let lines = summary.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        let metadata = lines.last?.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("ETO_DREAM|") }
        return (clean.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
                metadata.flatMap { $0.hasPrefix("ETO_DREAM|") && $0 != "ETO_DREAM|skip" ? $0 : nil })
    }

    // A model can propose a check-in even after an explicit refusal. Check real user text
    // independently, including combined requests such as "no tools or reminders".
    static func declinesFollowUp(_ text: String) -> Bool {
        let words = " " + Self.words(text).joined(separator: " ") + " "
        return ["no reminders", "no tools or reminders", "no follow up", "no follow ups", "no followup",
                "don t remind me", "do not remind me", "don t follow up", "do not follow up",
                "don t ask me again", "do not ask me again"].contains { words.contains(" " + $0 + " ") }
    }

    mutating func propose(_ line: String, thread: String, source: String, evidence: String, now: Date = Date()) throws {
        guard !Self.declinesFollowUp(evidence) else { return }
        // Expiration must free both the per-thread slot and the global queue.
        let expired = catalog.entries.filter { $0.kind == .dream && now.timeIntervalSince($0.updated) >= 14 * 86400 }
        if !expired.isEmpty { try remove(expired, now: now) }
        let fields = line.components(separatedBy: "|")
        guard fields.count == 4, fields[0] == "ETO_DREAM", let days = Int(fields[1]), (1...7).contains(days),
              (3...48).contains(fields[2].count), (8...130).contains(fields[3].count),
              fields[3].hasSuffix("?") || fields[3].hasSuffix("？"), !Self.sensitive(line),
              !line.contains("://"), !line.contains("@"), !line.contains("\n"),
              !fields[3].contains(where: \.isNumber),
              evidence.localizedCaseInsensitiveContains(fields[2]),
              !Set(Self.words(fields[2])).isDisjoint(with: Self.words(fields[3])),
              !catalog.entries.contains(where: { $0.kind == .dream && $0.thread == thread }),
              catalog.entries.filter({ $0.kind == .dream }).count < 4 else { return }
        var item = EtoEntry(kind: .dream, title: fields[2], body: fields[3], thread: thread, source: source)
        item.updated = now
        item.due = now.addingTimeInterval(Double(days) * 86400)
        try insert(item)
    }

    mutating func revisit(thread: String, text: String) throws {
        // If the user already returned to this topic, retire the check-in.
        let declined = Self.declinesFollowUp(text)
        let revisited = catalog.entries.filter {
            $0.kind == .dream && $0.thread == thread && (declined || text.localizedCaseInsensitiveContains($0.title))
        }
        if !revisited.isEmpty { try remove(revisited) }
    }

    func due(now: Date, excluding locked: Set<String>) -> EtoEntry? {
        if let last = catalog.lastDream, now.timeIntervalSince(last) < 86400 { return nil }
        return catalog.entries.first {
            $0.kind == .dream && !locked.contains($0.thread) && ($0.due ?? .distantFuture) <= now &&
            now.timeIntervalSince($0.updated) < 14 * 86400
        }
    }

    mutating func snooze(_ item: EtoEntry, now: Date) throws {
        guard item.kind == .dream, let i = catalog.entries.firstIndex(of: item) else { throw Failure.invalid }
        var next = catalog
        next.lastDream = now
        next.entries[i].due = now.addingTimeInterval(2 * 86400)
        try commit(next)
    }
}
