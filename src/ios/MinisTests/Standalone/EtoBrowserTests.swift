#!/usr/bin/env swift
// Exercise window ownership, canvas layout and the pull tab without creating web views.
import Foundation
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let source = try String(contentsOf: root.appendingPathComponent("Fork/Duo/EtoBrowser.swift"), encoding: .utf8)
let ownership = source[source.range(of: "@MainActor\nfinal class EtoBrowser")!.lowerBound..<source.range(of: "private struct EtoBrowserKey")!.lowerBound]
let selection = source[source.range(of: "extension ContentView {")!.lowerBound..<source.range(of: "extension AIChatView {")!.lowerBound]
let canvas = try String(contentsOf: root.appendingPathComponent("Fork/Duo/EtoBrowserCanvas.swift"), encoding: .utf8)
let layout = try String(contentsOf: root.appendingPathComponent("Views/ContentView/ContentView+Layout.swift"), encoding: .utf8)
let columns = layout[layout.range(of: "static func columnVisibilityBinding")!.lowerBound..<layout.range(of: "// MARK: - Stack Layout")!.lowerBound]
let sidebar = try String(contentsOf: root.appendingPathComponent("Views/ContentView/Sidebar/SidebarResizeHandle.swift"), encoding: .utf8)
let grip = sidebar[sidebar.range(of: "struct EtoPullGrip")!.lowerBound..<sidebar.range(of: "struct SidebarResizeHandle")!.lowerBound]
let surface = try String(contentsOf: root.appendingPathComponent("Agent/BrowserUse/BrowserSheetView.swift"), encoding: .utf8)
let scrolling = surface[surface.range(of: "final class BrowserBarScroll")!.lowerBound..<surface.range(of: "private struct BrowserNavigation")!.lowerBound]
let list = try String(contentsOf: root.appendingPathComponent("Agent/MessageList/MessageListLayout.swift"), encoding: .utf8)
let adjustment = list[list.range(of: "static func bottomAdjustment")!.lowerBound..<list.range(of: "override func invalidationContext(forBoundsChange")!.lowerBound]
let chatFiles = root.appendingPathComponent("Views/Chat/AIChatView")
let composer = try String(contentsOf: chatFiles.appendingPathComponent("AIChatView+VerticalBarComposer.swift"), encoding: .utf8)
let chat = try String(contentsOf: chatFiles.appendingPathComponent("AIChatView.swift"), encoding: .utf8)
let fab = try String(contentsOf: root.appendingPathComponent("Views/ContentView/ContentView+FAB.swift"), encoding: .utf8)
let drop = chat.split(separator: "\n").first { $0.contains("static let verticalBarComposerDrop:") }!
let sidebarOffset = fab.split(separator: "\n").first { $0.contains("let offset = usesSplitRail") }!
precondition(chat.contains(".preference(key: EtoComposerOffsetKey.self, value: verticalBarComposerOffset)"))
precondition(layout.contains(".onPreferenceChange(EtoComposerOffsetKey.self)"))
precondition(layout.contains(#".environment(\.etoSidebarSearchFocused, searchFocused)"#))
precondition(fab.contains(".offset(y: offset)") && fab.contains(".padding(.bottom, EtoBottomBar.verticalInset)"))
let test = """
import SwiftUI
// Supply just the iOS semantic colors to type-check the canvas on macOS.
enum CanvasColor { case systemBackground, secondarySystemBackground, secondaryLabel }
extension Color {
    init(uiColor: CanvasColor) { self = .secondary }
}
func AppLocalized(_ key: String) -> String { key }
@MainActor final class UIApplication {
    enum State { case active, background }
    static let shared = UIApplication()
    var applicationState = State.active
}
\(grip)
\(canvas)
struct AIChatView {
    \(drop)
    var inputFocused = false
    var voiceInputActive = false
    var etoSidebarSearchFocused = false
    var chatUsesVerticalBar = true
    struct Voice { var isEditingTranscript = false }
    var voiceVM = Voice()
}
\(composer)
func sidebarDrop(usesSplitRail: Bool, searchFocused: Bool, splitComposerOffset: CGFloat) -> CGFloat {
    \(sidebarOffset)
    return offset
}
final class EtoRailState {}
final class ComposerActionChannel {}
final class BrowserTabPool {
    var sessionId: String?
    struct Tab { let id: Int }
    var tabs = [Tab(id: 1), Tab(id: 2)]
    var selectedTabId = 1
    var isAgentBrowsing = false
    var agentActivities = [String]()
    var touches = 0
    func touchActivity() { touches += 1 }
}
final class AIChatViewModel: ObservableObject {
    var sessionId: String?
    var draftId: String?
    var browserTabPool = BrowserTabPool()
    var hasUnsentDraft = false
    var browserTakeoverActive = false
    func resumeFromBrowserTakeover() { browserTakeoverActive = false }
}
struct ChatSession { var id: String; var isRemote = false; var isChild = false }
@MainActor final class SessionLockStore {
    static let shared = SessionLockStore()
    var locked = false
    func isLocked(_ id: String) -> Bool { locked }
}
@MainActor final class ViewModelCache {
    static let shared = ViewModelCache()
    var vm: AIChatViewModel?
    func peek(_ id: String) -> AIChatViewModel? { vm }
}
@MainActor final class EtoMainChat {
    static let shared = EtoMainChat()
    var draftId = "draft"
    var session: ChatSession?
    var threads = [ChatSession]()
}
@MainActor struct ContentView {
    final class Selection {
        var current: String?
        var path = NavigationPath(["main", "thread"])
    }
    let selection = Selection()
    let etoBrowser = EtoBrowser()
    var isWideLayout = false
    @Binding var storedColumnVisibility: String
    @Binding var pendingBackgroundNavigation: String?
    \(columns)
    func commitNavigationPath(_ path: NavigationPath, animated: Bool) {
        pendingBackgroundNavigation = nil
        selection.path = path
    }
    var current: String? { selection.current }
    func switchToSession(_ id: String) { selection.current = id }
}
struct EtoBrowserPane: View {
    let chat: AIChatViewModel
    let close: () -> Void
    let switchThread: (String, Int) -> Void
    var body: some View { EmptyView() }
}
\(scrolling)
enum KeyboardLayout {
    \(adjustment)
}
\(ownership)
\(selection)
""" + #"""

@MainActor func run() async {
    var chat = AIChatView()
    func checkBars(_ expected: CGFloat) {
        let actual = chat.verticalBarComposerOffset
        precondition(actual == expected)
        precondition(sidebarDrop(usesSplitRail: true, searchFocused: chat.etoSidebarSearchFocused,
                                 splitComposerOffset: actual) == expected)
    }
    checkBars(22)
    chat.inputFocused = true
    checkBars(0)
    chat.voiceInputActive = true
    checkBars(22)
    chat.voiceVM.isEditingTranscript = true
    checkBars(0)
    chat = AIChatView(etoSidebarSearchFocused: true)
    checkBars(0)
    chat = AIChatView(chatUsesVerticalBar: false)
    checkBars(0)
    precondition(sidebarDrop(usesSplitRail: false, searchFocused: false, splitComposerOffset: 22) == 0)
    precondition(sidebarDrop(usesSplitRail: true, searchFocused: true, splitComposerOffset: 22) == 0)
    print("PASS Duo sidebar and composer track text, search, voice and transcript focus")
    let bar = BrowserBarScroll()
    precondition(!bar.minimized(at: 100, current: false, interacting: false))
    precondition(!bar.minimized(at: 124, current: false, interacting: true))
    precondition(bar.minimized(at: 135, current: false, interacting: true))
    precondition(bar.minimized(at: 130, current: true, interacting: true))
    precondition(!bar.minimized(at: 120, current: true, interacting: true))
    precondition(!bar.minimized(at: 0, current: true, interacting: false))
    print("PASS browser bar ignores programmatic scrolling and small reversals")
    let old = CGRect(x: 0, y: 580, width: 360, height: 600)
    let raised = CGRect(x: 0, y: 580, width: 360, height: 300)
    func adjustment(_ a: CGRect, _ b: CGRect, height: CGFloat = 1100) -> CGFloat? {
        KeyboardLayout.bottomAdjustment(from: a, to: b, height: height, top: 60, bottom: 80)
    }
    precondition(adjustment(old, raised) == 300)
    precondition(adjustment(raised.offsetBy(dx: 0, dy: 300), old.offsetBy(dx: 0, dy: 300)) == -300)
    precondition(adjustment(old, raised.offsetBy(dx: 0, dy: 300)) == nil)
    precondition(adjustment(old.offsetBy(dx: 0, dy: -120), raised) == nil)
    precondition(adjustment(old, raised.insetBy(dx: 10, dy: 0)) == nil)
    precondition(adjustment(old.offsetBy(dx: 0, dy: -640), raised.offsetBy(dx: 0, dy: -640), height: 100) == nil)
    print("PASS keyboard follows the end once and leaves readers and short chats alone")

    // The trailing system bar makes the usable width asymmetric. Leave
    // the hinge clear in both directions, including when the Duo is flat.
    for seam in [CGFloat(384), 476] {
        let fold = CGRect(x: seam, y: 0, width: 8, height: 640)
        let duo = EtoBrowserLayout(width: 868, wide: true, hasChat: true, collapsed: false, division: fold)
        precondition(duo.chatWidth == fold.minX && 868 - duo.canvasWidth == fold.maxX)
        precondition(duo.canvasWidth >= 384)
        var resized = duo
        resized.preferredChatWidth = seam - 50
        precondition(resized.chatWidth == seam - 50 && resized.canvasWidth == 868 - seam + 50)
        precondition(duo.resize(by: 32) == .resize(seam + 32))
        precondition(duo.resize(by: 320 - seam - 10) == .resize(320))
        precondition(duo.resize(by: 868 - seam - 300) == .resize(548))
        precondition(duo.resize(by: -300) == .hideChat)
        precondition(duo.resize(by: 300) == .closeBrowser)
        let full = EtoBrowserLayout(width: 868, wide: true, hasChat: true, collapsed: true, division: fold)
        precondition(full.canvasWidth == 868 && full.chatWidth == duo.chatWidth)
    }
    let narrow = EtoBrowserLayout(width: 700, wide: true, hasChat: true, collapsed: false,
                                  division: CGRect(x: 428, y: 0, width: 8, height: 640))
    precondition(narrow.coversChat && narrow.canvasWidth == 700)
    print("PASS fold placement, asymmetric margins, collapse and narrow pane fallback")
    for w in [CGFloat(680), 710, 744, 800, 860, 1024, 1366] {
        let split = EtoBrowserLayout(width: w, wide: true, hasChat: true, collapsed: false)
        let covered = EtoBrowserLayout(width: w, wide: true, hasChat: true, collapsed: true)
        precondition(!split.coversChat && split.canvasWidth + split.chatWidth == w)
        precondition(split.canvasWidth >= min(390, w - 320))
        precondition(split.canvasWidth >= 360 && (320...440).contains(split.chatWidth))
        precondition(covered.coversChat && covered.canvasWidth == w && covered.chatWidth == split.chatWidth)
        precondition(split.pageRadius > 0 && covered.pageRadius == 0)
        for rtl in [false, true] {
            let hide = CGSize(width: rtl ? 32 : -32, height: 0)
            let reveal = CGSize(width: -hide.width, height: 0)
            precondition(EtoPullTab.activates(hide, towardTrailing: split.pullTowardTrailing, rightToLeft: rtl))
            precondition(EtoPullTab.activates(reveal, towardTrailing: covered.pullTowardTrailing, rightToLeft: rtl))
        }
    }
    for (w, wide, chat) in [(CGFloat(390), false, true), (679, true, true), (900, true, false)] {
        let layout = EtoBrowserLayout(width: w, wide: wide, hasChat: chat, collapsed: false)
        precondition(layout.canvasWidth == w && layout.coversChat && layout.chatWidth == 0)
        precondition(layout.pageRadius == 0)
    }
    print("PASS split, collapsed, narrow and standalone canvas layouts")
    for rtl in [false, true] {
        for trailing in [false, true] {
            let dx: CGFloat = trailing != rtl ? 30 : -30
            func accepts(_ x: CGFloat, _ y: CGFloat) -> Bool {
                EtoPullTab.activates(CGSize(width: x, height: y), towardTrailing: trailing, rightToLeft: rtl)
            }
            precondition(accepts(1, 2) && accepts(dx, 3))
            precondition(!accepts(-dx, 2) && !accepts(dx, 50) && !accepts(dx / 2, 0))
        }
    }
    print("PASS pull tab accepts taps and directional pulls, ignores vertical and reversed drags")
    var visibility = "detailOnly"
    var pending: String? = "other"
    var content = ContentView(storedColumnVisibility: Binding(get: { visibility }, set: { visibility = $0 }),
                              pendingBackgroundNavigation: Binding(get: { pending }, set: { pending = $0 }))
    let browser = content.etoBrowser
    _ = EmptyView().modifier(EtoBrowserCanvas(browser: browser, width: 800, wide: true,
                                             showChatList: content.showChatListFromBrowser) {
        if let chat = browser.owner { content.browserPane(chat) } else { EmptyView() }
    })
    for initial in [NavigationSplitViewVisibility.all, .doubleColumn, .detailOnly] {
        var stored = initial
        let saved = Binding(get: { stored }, set: { stored = $0 })
        browser.openStandalone()
        let temporary = browser.columns(saved)
        precondition(temporary.wrappedValue == .detailOnly)
        temporary.wrappedValue = .detailOnly
        UIApplication.shared.applicationState = .background
        temporary.wrappedValue = .all
        UIApplication.shared.applicationState = .active
        precondition(browser.isPresented && stored == initial)
        browser.close()
        temporary.wrappedValue = .all
        precondition(browser.columns(saved).wrappedValue == initial)
        browser.openStandalone()
        browser.columns(saved).wrappedValue = .all
        precondition(!browser.isPresented && stored == .all)
    }
    print("PASS canvas restores prior sidebar visibility and honors explicit reveal")
    let main = AIChatViewModel()
    main.draftId = "draft"
    main.sessionId = "first"
    main.browserTakeoverActive = true
    let second = AIChatViewModel()
    second.sessionId = "second"
    ViewModelCache.shared.vm = second
    browser.open(main)
    browser.select("draft")
    browser.select("first")
    let pane = content.browserPane(main) as! EtoBrowserPane
    for thread in [ChatSession(id: "second", isRemote: true), ChatSession(id: "second", isChild: true), ChatSession(id: "deleted")] {
        EtoMainChat.shared.threads = [thread]
        pane.switchThread("second", 2)
        precondition(browser.owner === main)
    }
    EtoMainChat.shared.threads = [ChatSession(id: "second")]
    SessionLockStore.shared.locked = true
    pane.switchThread("second", 2)
    SessionLockStore.shared.locked = false
    pane.switchThread("second", 99)
    second.browserTabPool.isAgentBrowsing = true
    pane.switchThread("second", 2)
    precondition(browser.owner === main && main.browserTakeoverActive && content.current == nil)
    print("PASS locked, deleted, remote, child, stale tab and busy thread guards")
    second.browserTabPool.isAgentBrowsing = false
    pane.switchThread("second", 2)
    precondition(content.current == "second" && browser.owner === second)
    precondition(!main.browserTakeoverActive && main.browserTabPool.selectedTabId == 1)
    precondition(second.browserTabPool.selectedTabId == 2 && second.browserTabPool.touches == 1)
    browser.select(nil)
    precondition(browser.owner == nil)
    print("PASS thread switch, independent tabs and takeover handback")
    browser.openStandalone()
    precondition(browser.isPresented && browser.owner == nil)
    browser.open(main)
    precondition(browser.isPresented && browser.owner === main)
    main.browserTakeoverActive = true
    browser.openStandalone()
    precondition(browser.isPresented && browser.owner == nil && !main.browserTakeoverActive)
    browser.select("second")
    precondition(!browser.isPresented)
    print("PASS standalone browser remains independent and leaves on session navigation")
    browser.open(second)
    second.browserTakeoverActive = true
    content.showChatListFromBrowser()
    precondition(!browser.isPresented && !second.browserTakeoverActive && pending == nil)
    precondition(content.selection.path.isEmpty && visibility == "detailOnly")
    precondition(second.browserTabPool.selectedTabId == 2 && second.browserTabPool.tabs.count == 2)
    content.isWideLayout = true
    pending = "other"
    browser.open(second)
    content.showChatListFromBrowser()
    precondition(!browser.isPresented && visibility == "all" && content.current == "second" && pending == nil)
    precondition(second.browserTabPool.selectedTabId == 2)
    browser.openStandalone()
    content.showChatListFromBrowser()
    precondition(!browser.isPresented && visibility == "all")
    print("PASS Chat List pops nested chats or reveals the sidebar and preserves tabs")
    content.isWideLayout = false
    let draft = AIChatViewModel()
    draft.draftId = "draft"
    browser.open(draft)
    content.showChatListFromBrowser()
    let other = AIChatViewModel()
    other.browserTabPool.tabs = []
    other.draftId = "new-thread"
    browser.restoreDraftTabs(to: other)
    precondition(other.browserTabPool.tabs.isEmpty)
    let reopened = AIChatViewModel()
    reopened.browserTabPool.tabs = []
    reopened.draftId = draft.draftId
    browser.restoreDraftTabs(to: reopened)
    precondition(reopened.browserTabPool === draft.browserTabPool)
    print("PASS an empty main draft recovers its own tabs without sharing them with new threads")
}
await run()
"""#
let temp = FileManager.default.temporaryDirectory.appendingPathComponent("eto-browser-\(UUID().uuidString).swift")
try test.write(to: temp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: temp) }
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
task.arguments = [temp.path]
try task.run()
task.waitUntilExit()
exit(task.terminationStatus)
