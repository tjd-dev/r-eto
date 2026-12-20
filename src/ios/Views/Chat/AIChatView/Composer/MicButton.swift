//
//  MicButton.swift
//  Minis - chat page (AIChatView)
//
//  Tap for editable dictation. Hold for a standalone walkie-talkie turn.
//
//  Map of the AIChatView files: AIChatView/AIChatView.swift.
//

import SwiftUI

struct MicButton: View {
    @ObservedObject var speechManager: SpeechRecognitionManager
    @Binding var inputFocused: Bool
    var onTap: () -> Void
    var isVoiceActive: Bool
    var plain: Bool
    @ObservedObject var walkie: EtoWalkie
    let actions: ComposerActionChannel
    let canTalk: Bool

    private enum Press { case tap, walkie, cancelled }
    @State private var press: Press?
    @GestureState private var touching = false

    var body: some View {
        let active = walkie.listening
        Image(systemName: isVoiceActive ? "keyboard" : (active ? "mic.fill" : "mic"))
            .font(.system(size: isVoiceActive ? 15 : 18, weight: .medium))
            .foregroundStyle(active ? Color.white : ChatColors.secondaryText)
            .frame(width: 34, height: 34)
            .background(active ? EtoPalette.accentColor : (plain ? Color.clear : ChatColors.inputIconBg), in: Circle())
            .overlay(Circle().stroke(plain || active ? Color.clear : ChatColors.inputIconBorder, lineWidth: 0.5))
            .shadow(color: active ? EtoPalette.accentColor.opacity(0.52) : .clear, radius: 9)
            .scaleEffect(active ? 1.06 : (touching && press != .cancelled ? 0.9 : 1))
            .frame(maxWidth: plain ? 44 : 34, minHeight: 44)
            .contentShape(Rectangle())
            .gesture(pressGesture)
            .onChange(of: touching) { _, down in
                // GestureState also resets on system cancellation, where
                // DragGesture never delivers an onEnded callback.
                if !down { abandonTouch() }
            }
            .onDisappear { abandonTouch() }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(isVoiceActive ? Text("Switch to text input") : Text("Voice input"))
            .accessibilityHint(!isVoiceActive && canTalk ? Text("Tap to dictate or hold to talk. Release to send.") : Text(""))
            .accessibilityAction { tap() }
    }

    // Global travel stays stable when the keyboard goes away under a hold.
    private var pressGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                if press == nil {
                    if !isVoiceActive && canTalk && walkie.beginPress(actions) {
                        press = .walkie
                        walkie.micTouchActive = true
                    } else {
                        press = walkie.phase == .idle ? .tap : .cancelled
                    }
                }
                checkTravel(value.translation)
            }
            .onEnded { value in
                checkTravel(value.translation)
                let finished = press
                press = nil
                if finished == .tap || (finished == .walkie && walkie.endPress(actions)) {
                    tap()
                }
            }
    }

    private func checkTravel(_ delta: CGSize) {
        guard let press, press != .cancelled else { return }
        let distance = hypot(delta.width, delta.height)
        let limit: CGFloat = press == .walkie && walkie.listening ? 56 : 10
        if distance >= limit {
            if press == .walkie { walkie.cancel() }
            self.press = .cancelled
        }
    }

    private func abandonTouch() {
        if press == .walkie { walkie.cancel() }
        press = nil
        walkie.micTouchActive = false
    }

    private func tap() {
        inputFocused = false
        onTap()
    }
}
