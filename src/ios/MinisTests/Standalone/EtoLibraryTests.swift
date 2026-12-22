// swift MinisTests/Standalone/EtoLibraryTests.swift
// Execute the production store in a temporary directory, without app or provider access.
import Foundation
let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let source = try String(contentsOf: ios.appendingPathComponent("Fork/Library/EtoLibraryIndex.swift"), encoding: .utf8)
let code = source + #"""

let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: root) }
var store = try EtoLibraryIndex(root: root)
let pet = EtoEntry(kind: .pet, title: "Café’s collar", body: "blue", thread: "a", source: "turn1")
let link = EtoEntry(kind: .link, title: "Bakery", body: "https://example.org/cafe", thread: "b", source: "turn2")
try store.insert(pet)
try store.insert(link)
precondition(store.search("cafe", excluding: []).first == pet)
precondition(store.search("caf", excluding: ["a"]) == [link])
precondition(store.search("cafe", excluding: [], thread: "b") == [link])
try store.edit(pet, title: pet.title, body: "green", locked: false, user: false)
do {
    try store.edit(pet, title: pet.title, body: "stale", locked: false, user: false)
    fatalError("Stale edit")
} catch EtoLibraryIndex.Failure.protectedEntry {}
let green = store.entry(pet.id)!
try store.edit(green, title: green.title, body: "red", locked: false, user: true)
store = try EtoLibraryIndex(root: root)
let red = store.entry(pet.id)!
precondition(red.locked && red.body == "red" && store.search("green", excluding: []).isEmpty)
do {
    try store.edit(red, title: red.title, body: "wrong", locked: false, user: false)
    fatalError("Lock bypass")
} catch EtoLibraryIndex.Failure.protectedEntry {}
try store.remove([red])
store = try EtoLibraryIndex(root: root)
do { try store.insert(pet); fatalError("Deleted memory returned") }
catch EtoLibraryIndex.Failure.duplicate {}
print("PASS ranked search, scope, lock, stale edits, correction and deletion across reload")

let doc = "# Weekend walk\n## Trail\n" + String(repeating: "Follow the path. ", count: 20) + "\n## Gear\nRaincoat"
precondition(EtoLibraryIndex.artifact(doc) == "Weekend walk")
precondition(EtoLibraryIndex.artifact(doc + " password") == nil)
precondition(EtoLibraryIndex.artifact("OK") == nil)
let file = EtoEntry(kind: .file, title: "Weekend walk", body: doc, thread: "b", source: "turn3")
try store.insert(file)
let bytes = Data([1,2,3])
let photo = EtoEntry(kind: .image, title: "Amber", body: "a kitten", thread: "b", source: "turn4", imageExtension: "jpg")
try store.insert(photo, image: bytes)
store = try EtoLibraryIndex(root: root)
let data = try Data(contentsOf: root.appendingPathComponent(photo.fileName!))
let markdown = try String(contentsOf: root.appendingPathComponent(file.fileName!), encoding: .utf8)
precondition(data == bytes && markdown == doc)
precondition(store.search("raincoat", excluding: []) == [file])
try store.clear(thread: "b")
for item in [file, photo] {
    precondition(!FileManager.default.fileExists(atPath: root.appendingPathComponent(item.fileName!).path))
}
print("PASS document selection, image and Markdown persistence, source cleanup")

let now = Date(timeIntervalSince1970: 10)
let day = 86400.0
let line = "ETO_DREAM|2|cookies|How did the cookies turn out?"
let summary = EtoLibraryIndex.splitSummary("Earlier work\nETO_DREAM|bad\nPending decision\n" + line)
precondition(summary.text == "Earlier work\nPending decision" && summary.suggestion == line)
let skip = EtoLibraryIndex.splitSummary("Baking plans\n  ETO_DREAM|skip  \n")
precondition(skip.text == "Baking plans" && skip.suggestion == nil)
let ginger = "ETO_DREAM|2|ginger cookies|How did your ginger cookies turn out?"
let optOutRoot = root.appendingPathComponent("opt-out")
var optOut = try EtoLibraryIndex(root: optOutRoot)
for refusal in ["No tools or reminders.", "No reminders!", "Don’t remind me.", "Do not follow up."] {
    try optOut.propose(ginger, thread: "ginger", source: "test", evidence: "Baking ginger cookies. " + refusal, now: now)
    precondition(optOut.due(now: now + 3*day, excluding: []) == nil)
}
try optOut.propose("ETO_DREAM|3|ginger cookies|How did the baking go?", thread: "ginger", source: "test",
                  evidence: "Baking ginger cookies", now: now)
precondition(optOut.due(now: now + 3*day, excluding: []) == nil)
try optOut.propose(ginger, thread: "ginger", source: "test", evidence: "Baking ginger cookies", now: now)
precondition(optOut.due(now: now + 3*day, excluding: [])?.body == "How did your ginger cookies turn out?")
try optOut.revisit(thread: "ginger", text: "No follow-ups please.")
precondition(optOut.search("", excluding: []).isEmpty)
try optOut.propose("ETO_DREAM|1|baking|How is baking going?", thread: "ginger", source: "again", evidence: "baking", now: Date())
precondition(optOut.due(now: Date() + 3*day, excluding: [])?.source == "again")
print("PASS explicit skips, opt-outs, grounded model response and later withdrawal")
for bad in ["ETO_DREAM|1|cookies|What is the password?", "ETO_DREAM|1|cookies|Open https://example.org?",
            "ETO_DREAM|0|cookies|How did it go?", "ETO_DREAM|1|cats|How are the cats?"] {
    try store.propose(bad, thread: "a", source: "old", evidence: "cookies", now: now)
}
try store.propose(line, thread: "a", source: "anchor", evidence: "I might bake cookies", now: now)
try store.propose(line, thread: "a", source: "anchor", evidence: "cookies", now: now)
precondition(store.due(now: now + day, excluding: []) == nil)
precondition(store.due(now: now + 2*day, excluding: ["a"]) == nil)
let due = store.due(now: now + 2*day, excluding: [])!
precondition(due.source == "anchor" && store.search("cookies", excluding: []).isEmpty)
try store.snooze(due, now: now + 2*day)
store = try EtoLibraryIndex(root: root)
precondition(store.due(now: now + 3*day, excluding: []) == nil)
let later = store.due(now: now + 4*day, excluding: [])!
try store.remove([later], now: now + 4*day)
try? store.propose(line, thread: "a", source: "new", evidence: "cookies", now: now + 5*day)
precondition(store.due(now: now + 9*day, excluding: []) == nil)
print("PASS summary separation, grounding, sensitive content, delay, snooze, dismissal and deduplication")
let fresh = "ETO_DREAM|1|painting|How did the painting go?"
try store.propose(fresh, thread: "b", source: "expired", evidence: "painting", now: now)
precondition(store.due(now: now + 15*day, excluding: []) == nil)
let next = "ETO_DREAM|2|garden|How is the garden?"
try store.propose(next, thread: "b", source: "next", evidence: "garden", now: now + 16*day)
precondition(store.due(now: now + 19*day, excluding: [])?.source == "next")
try store.revisit(thread: "b", text: "I'm done with the garden.")
precondition(store.due(now: now + 20*day, excluding: []) == nil)
print("PASS expiry frees queue slots and revisiting a topic retires its question")
"""#
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID()).swift")
try code.write(to: tmp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: tmp) }
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
process.arguments = ["-swift-version", "6", tmp.path]
try process.run()
process.waitUntilExit()
exit(process.terminationStatus)
