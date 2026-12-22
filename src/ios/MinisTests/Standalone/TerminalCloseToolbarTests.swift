#!/usr/bin/env swift
// [FIX-261107-16] TestFlight 1.16(22) report: in a chat, open the terminal from
// the "..." menu, tap anything inside it, close it - the chat's title and its
// top buttons are gone until the chat is reopened.
//
// The chat's whole toolbar is registered from ChatToolbarHost, an
// `.equatable()`-gated `.background` child whose body runs only when
// ChatToolbarKey changes. If SwiftUI drops that registration while a
// full-screen cover is up, nothing in the key changes afterwards, so the
// builder never runs again and the bar stays empty (the same trap HelperSheet's
// transcript page documents, T-agent-transcript-navbar-lost).
//
// Two parts are pinned here:
//   1. the terminal cover's onDismiss bumps an epoch that is part of
//      ChatToolbarKey, so the toolbar is registered once more after it closes;
//   2. regular chats keep Back in the header and More in the composer. Vertical bars
//      and chats without an available composer still have system navigation.
// Part [2] compiles a copy of the key's equality to show the bump really
// breaks the equatable gate exactly once per close.
//
// Run: swift TerminalCloseToolbarTests.swift
import Foundation

var failures = 0
func check(_ label: String, _ cond: Bool) {
    print(cond ? "  ✅ \(label)" : "  ❌ \(label)")
    if !cond { failures += 1 }
}
let iosRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func source(_ rel: String) -> String {
    (try? String(contentsOf: iosRoot.appendingPathComponent(rel), encoding: .utf8)) ?? ""
}
func between(_ s: String, _ a: String, _ b: String) -> String {
    guard let r0 = s.range(of: a), let r1 = s.range(of: b, range: r0.upperBound..<s.endIndex) else { return "" }
    return String(s[r0.upperBound..<r1.lowerBound])
}

let host = source("Views/Chat/AIChatView/Toolbar/ChatToolbarHost.swift")
let chat = source("Views/Chat/AIChatView/AIChatView.swift")
let navTitle = source("Views/Chat/AIChatView/AIChatView+NavigationTitle.swift")

print("[1] wiring")
check("chat opening defers navigation, presentations, surface and both composer configurations",
      chat.contains("ChatRenderLayer { AnyView(chatWithPresentations) }")
        && chat.contains("ChatRenderLayer { AnyView(chatWithNavigation) }")
        && chat.contains("ChatRenderLayer { chatSurface }")
        && chat.components(separatedBy: "ChatRenderLayer { AnyView(inputBar) }").count == 3)
let inputBar = source("Views/Chat/AIChatView/AIChatView+InputBar.swift")
let panel = source("Fork/Voice/EtoWalkieGesture.swift")
check("floating walkie leaves the transcript and draft interactive",
      chat.contains("EtoFloatingWalkie(walkie: walkie")
        && panel.contains("EtoWalkiePanel(walkie: walkie")
        && !inputBar.contains("EtoWalkiePanel(")
        && !chat.contains(".opacity(showWalkie ? 0 : 1)")
        && !chat.contains(".accessibilityHidden(showWalkie)")
        && !chat.contains(".allowsHitTesting(!showWalkie)")
        && !between(chat, "var hasWalkieDraft: Bool", "\n    }").contains("vm.inputText"))
check("walkie owns the speaker only while its panel is present",
      panel.contains("setBarOwnsControls(true, owner: owner)")
        && panel.contains("setBarOwnsControls(false, owner: owner)"))
let keyStruct = between(host, "struct ChatToolbarKey: Equatable {", "\n}\n")
check("ChatToolbarKey carries overlayCloseEpoch", keyStruct.contains("let overlayCloseEpoch: Int"))
check("the key is built with the chat's epoch",
      between(navTitle, "var chatToolbarKey: ChatToolbarKey {", "\n    }\n")
        .contains("overlayCloseEpoch: toolbarOverlayCloseEpoch,"))
check("the epoch is chat @State", chat.contains("@State var toolbarOverlayCloseEpoch = 0"))
let terminalDismiss = between(chat, ".fullScreenCover(isPresented: $showTerminal) {", "} content: {")
check("the terminal cover's onDismiss bumps the epoch",
      terminalDismiss.contains("toolbarOverlayCloseEpoch &+= 1"))
check("the toolbar host is still gated by its key",
      chat.contains("ChatToolbarHost(key: chatToolbarKey,") && chat.contains(".equatable()"))
check("DEBUG diff names the field", host.contains("diffs.append(\"overlayCloseEpoch\")"))
let controls = source("Views/Chat/AIChatView/AIChatView+ComposerControls.swift")
check("ordinary chats show Back and Walkie-Talkie above the conversation and More in the composer",
      chat.contains(".toolbar(etoComposerNavigation ? .hidden : .visible, for: .navigationBar)")
        && chat.contains(".overlay(alignment: .top) { chatHeaderActions }")
        && chat.contains("!chatUsesVerticalBar && !keyboardInRail && (etoComposerNavigation || etoBrowserBesideChat || composerKeyboardCanShow")
        && chat.contains("                    threadBackButton")
        && chat.contains("Close Walkie-Talkie")
        && !controls.contains("etoBackButton")
        && !controls.contains("EtoBlobMark")
        && !controls.contains("modelOptions")
        && host.contains("modelActions.append(reasoning)")
        && host.contains("coordinator.parent.onMode(.thinkingLevel)")
        && controls.contains("trailingMenuButton"))
check("vertical, locked and read-only chats retain system navigation",
      chat.contains("!chatUsesVerticalBar && !isReadOnly && !titleIsVisuallyLocked")
        && chat.contains("if !etoComposerNavigation {")
        && chat.contains("navBarMenuInstaller"))
let messages = source("Views/Chat/AIChatView/AIChatView+MessagesArea.swift")
let floating = between(chat, "var showsFloatingEto: Bool {", "\n    }")
let orb = between(chat, "@ViewBuilder private var chatSprite: some View {", "\n    }")
check("chat scrolls behind the floating orb with no full-width plate or gradient",
      orb.contains("compactChatHeader") && !orb.contains(".background")
        && chat.contains("floatingChatTitle.frame(height: 60)")
        && !orb.contains("ChatColors.background") && !orb.contains("LinearGradient"))
check("Duo and regular chat start the first row below the orb",
      floating.trimmingCharacters(in: .whitespacesAndNewlines) == "!titleIsVisuallyLocked && !isChatSearchActive && !isReadOnly"
        && messages.contains("showsFloatingEto ? 68 : 0")
        && chat.contains("else if showsFloatingEto {\n            compactChatHeader"))
check("the vertical rail does not duplicate the floating title when the phone folds",
      chat.contains("showsPrincipal: !chatUsesVerticalBar || isReadOnly || titleIsVisuallyLocked")
        && host.contains("lhs.showsPrincipal == rhs.showsPrincipal")
        && host.contains("if showsPrincipal && !besideBrowser { title() }"))

print("[2] the epoch breaks the equatable gate")
// Copy of how ChatToolbarHost decides to re-run: synthesized Equatable on the
// key. Only the fields that matter here; the real struct is synthesized too.
struct Key: Equatable {
    let title: String
    let overlayCloseEpoch: Int
}
var epoch = 0
var lastKey = Key(title: "Chat", overlayCloseEpoch: epoch)
var builderRuns = 0
func pass() {
    let k = Key(title: "Chat", overlayCloseEpoch: epoch)
    if k != lastKey { builderRuns += 1; lastKey = k }
}
for _ in 0..<5 { pass() }
check("no rebuild while nothing changes", builderRuns == 0)
epoch &+= 1  // terminal closed
pass(); pass(); pass()
check("one rebuild after the terminal closes", builderRuns == 1)
epoch &+= 1
pass()
check("one more on the next close", builderRuns == 2)
epoch = Int.max
pass()
epoch &+= 1  // wraps instead of trapping
pass()
check("the counter wraps without trapping", epoch == Int.min && builderRuns == 4)

print(failures == 0 ? "\n✅ ALL PASSED" : "\n❌ \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
