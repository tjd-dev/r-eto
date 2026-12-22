import SwiftUI
import UIKit

/// Observe a one-finger pull alongside the transcript's own pan. Sampling the
/// scroll position at touch-down excludes a drag that scrolls up to the top.
struct EtoWalkieGesture: UIViewControllerRepresentable {
    let walkie: EtoWalkie
    let actions: ComposerActionChannel
    let enabled: Bool

    func makeUIViewController(context: Context) -> Observer {
        let observer = Observer()
        observer.walkie = walkie
        observer.actions = actions
        return observer
    }

    func updateUIViewController(_ observer: Observer, context: Context) {
        observer.enabled = enabled
    }

    final class Observer: UIViewController, UIGestureRecognizerDelegate {
        weak var walkie: EtoWalkie?
        weak var actions: ComposerActionChannel?
        var enabled = false
        private var pull: EtoWalkiePull?
        private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(handle))

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            pan.maximumNumberOfTouches = 1
            pan.cancelsTouchesInView = false
            pan.delegate = self
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            parent?.view.addGestureRecognizer(pan)
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            pan.view?.removeGestureRecognizer(pan)
            walkie?.cancel()
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard enabled, touch.type == .direct, walkie?.phase == .idle,
                  view.bounds.contains(touch.location(in: view)), let hit = touch.view else { return false }
            var current: UIView? = hit
            while let child = current {
                if let list = child as? NoAnimationCollectionView {
                    return EtoWalkiePull.canBegin(offset: list.contentOffset.y, inset: list.adjustedContentInset.top,
                                                   decelerating: list.isDecelerating)
                        && SidebarEdgeSwipe.Coordinator.bodyCanStart(at: touch.location(in: nil), on: hit)
                }
                if child is UIControl { return false }
                if let scroll = child as? UIScrollView, scroll.isScrollEnabled,
                   scroll.contentSize.height > scroll.bounds.height + 1 { return false }
                current = child.superview
            }
            return false
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            let v = pan.velocity(in: view)
            return enabled && v.y > abs(v.x) * 1.7
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other === (other.view as? NoAnimationCollectionView)?.panGestureRecognizer
        }

        @objc private func handle(_ pan: UIPanGestureRecognizer) {
            guard let walkie, let actions else { return }
            if pan.state == .began { pull = EtoWalkiePull() }
            guard let step = pull?.move(pan.translation(in: nil)) else { return }
            guard enabled, step != .cancel else {
                pull = nil
                walkie.cancel()
                return
            }
            switch pan.state {
            case .began, .changed:
                walkie.pull(step, actions: actions)
            case .ended:
                pull = nil
                walkie.release(actions)
            default:
                pull = nil
                walkie.cancel()
            }
        }
    }
}

struct EtoWalkieFeedback: View {
    @ObservedObject var walkie: EtoWalkie
    let bottomInset: CGFloat

    var body: some View {
        switch walkie.phase {
        case .idle, .pressing:
            EmptyView()
        case .pulling:
            prompt("Pull down to talk", symbol: "arrow.down")
        case .holding:
            prompt("Hold to talk", symbol: "mic")
        case .recording(let started):
            VStack(spacing: 0) {
                VStack(spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: "mic.fill").foregroundStyle(EtoPalette.accentColor)
                        Text("Listening")
                        Text(started, style: .timer).monospacedDigit().fixedSize().foregroundStyle(.secondary)
                    }
                    .font(.subheadline.weight(.semibold))
                    Text("Release to send · Slide up to cancel")
                        .font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
                .accessibilityElement(children: .combine)
                EtoWalkieGlow(meter: walkie.meter)
                    .frame(height: 76)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: 540, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, max(0, bottomInset - 14))
            .allowsHitTesting(false)
        case .transcribing:
            HStack(spacing: 10) {
                ProgressView()
                Text("Transcribing…")
                Button("Cancel") { walkie.cancel() }
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, 12)
        }
    }

    private func prompt(_ title: LocalizedStringKey, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, 12)
            .allowsHitTesting(false)
    }
}

/// A rolling half-second of microphone peaks. The upper and lower contours
/// have independent shapes. The baseline is all that remains in silence.
private struct EtoWalkieGlow: View {
    @ObservedObject var meter: EtoWalkieMeter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let samples = meter.levels
        let strength = samples.suffix(6).map(\.magnitude).max() ?? 0
        let still = reduceMotion
        let solid = reduceTransparency
        let blue = EtoPalette.accentColor
        let teal = EtoPalette.color(.lagoon, scheme)
        let gold = EtoPalette.color(.butter, scheme)
        Canvas { context, size in
            let mid = size.height / 2
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [.clear, teal, blue, gold, teal, blue, .clear]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: mid))
            baseline.addLine(to: CGPoint(x: size.width, y: mid))
            context.stroke(baseline, with: shading, lineWidth: still ? 2 + 5 * strength : 1.5)
            guard !still else { return }

            var wave = Path()
            for upper in [true, false] {
                var previous = CGPoint(x: 0, y: mid)
                wave.move(to: previous)
                for (i, sample) in samples.enumerated() {
                    let t = CGFloat(i) / CGFloat(samples.count - 1)
                    let taper = min(1, min(t * 6, (1 - t) * 10))
                    let amplitude = upper ? sample.high : sample.low
                    let point = CGPoint(x: t * size.width, y: mid - mid * 0.92 * taper * amplitude)
                    let midpoint = CGPoint(x: (point.x + previous.x) / 2, y: (point.y + previous.y) / 2)
                    wave.addQuadCurve(to: midpoint, control: previous)
                    previous = point
                }
                wave.addLine(to: previous)
            }
            if !solid {
                var bloom = context
                bloom.addFilter(.blur(radius: 4))
                bloom.opacity = 0.48 + strength * 0.32
                bloom.stroke(wave, with: shading, lineWidth: 4 + strength * 4)
                var body = context
                body.opacity = 0.24
                body.fill(wave, with: shading)
            }
            context.stroke(wave, with: shading, lineWidth: solid ? 2.5 : 1.6)
        }
        .accessibilityHidden(true)
    }
}

/// A floating control lets the transcript and keyboard keep their positions.
struct EtoFloatingWalkie: View {
    let walkie: EtoWalkie
    let actions: ComposerActionChannel
    let available: Bool
    let hasDraft: Bool
    let close: () -> Void
    @State private var position: CGFloat = 0
    @GestureState private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        GeometryReader { bounds in
            let top = min(92, max(12, bounds.size.height - 174))
            let range = max(0, bounds.size.height - top - 158)
            let shift = min(range, max(0, position * range + drag))
            EtoWalkiePanel(walkie: walkie, actions: actions, available: available,
                           hasDraft: hasDraft, talkSize: 46, close: close)
                .frame(maxWidth: 410)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity)
                .offset(y: top + shift)
                .simultaneousGesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                    .updating($drag) { value, delta, _ in
                        if !walkie.micTouchActive && !walkie.listening { delta = value.translation.height }
                    }
                    .onEnded { value in
                        guard !walkie.micTouchActive, !walkie.listening, range > 0 else { return }
                        position = min(1, max(0, position + value.translation.height / range))
                    })
                .accessibilityAction(.escape, close)
        }
        .transition(reduced ? .opacity : .scale(scale: 0.94, anchor: .topTrailing).combined(with: .opacity))
    }
}

private struct EtoRadioMark: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 40, y: size.height / 40)
            var mark = Path()
            mark.move(to: CGPoint(x: 2, y: 29))
            mark.addCurve(to: CGPoint(x: 13, y: 2), control1: CGPoint(x: 4, y: 9), control2: CGPoint(x: 4, y: -2))
            mark.addCurve(to: CGPoint(x: 38, y: 20), control1: CGPoint(x: 26, y: 7), control2: CGPoint(x: 37, y: 14))
            mark.addCurve(to: CGPoint(x: 10, y: 39), control1: CGPoint(x: 40, y: 27), control2: CGPoint(x: 21, y: 37))
            mark.addCurve(to: CGPoint(x: 2, y: 29), control1: CGPoint(x: 3, y: 40), control2: CGPoint(x: 1, y: 37))
            context.fill(mark, with: .color(.init(red: 1, green: 0.41, blue: 0)))
            context.fill(Path(ellipseIn: CGRect(x: 14, y: 12, width: 10, height: 6)), with: .color(.white))
            context.translateBy(x: 28, y: 12)
            context.rotate(by: .degrees(28))
            context.fill(Path(ellipseIn: CGRect(x: -4, y: -2, width: 8, height: 4)), with: .color(.white))
        }
        .rotationEffect(.degrees(active && !reduced ? 12 : 0))
        .animation(reduced ? nil : .snappy(duration: 0.22), value: active)
        .accessibilityHidden(true)
    }
}

private struct EtoVoiceBars: View {
    @ObservedObject var meter: EtoWalkieMeter
    let recording: Bool
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !playing || recording || reduced)) { tick in
            Canvas { context, size in
                let width = size.width / 18
                let phase = playing && !reduced ? tick.date.timeIntervalSinceReferenceDate * 8 : 0
                for i in 0..<18 {
                    let start = EtoWalkieMeter.count - 54 + i * 3
                    let peak = meter.levels[start..<(start + 3)].map(\.magnitude).max() ?? 0
                    let pulse = 0.26 + abs(sin(Double(i) * 0.48 + phase)) * 0.45
                    let level = recording ? min(1, peak) : pulse * (playing ? 1.3 : 0.85)
                    let height = max(4, size.height * level)
                    let rect = CGRect(x: (CGFloat(i) + 0.24) * width, y: (size.height - height) / 2,
                                      width: width * 0.52, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: width / 2), with: .color(.init(red: 1, green: 0.41, blue: 0)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct EtoWalkiePanel: View {
    @ObservedObject var walkie: EtoWalkie
    let actions: ComposerActionChannel
    let available: Bool
    let hasDraft: Bool
    var talkSize: CGFloat = 52
    var close: (() -> Void)?
    @ObservedObject private var output = VoiceOutputState.shared
    @AppStorage(EtoWalkie.replySpeechKey) private var speak = EtoWalkie.defaultSpeakReplies
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var touching = false
    @State private var holding = false
    @State private var cancelled = false
    @State private var owner = UUID().uuidString

    private var controls: some View {
        let speaking = output.isReadingAloud && !output.speechPaused
        let enabled = speak && !output.isMuted
        return HStack(spacing: 8) {
            EtoRadioMark(active: walkie.listening || speaking)
                .frame(width: 39, height: 39)
                .accessibilityHidden(true)
            if walkie.phase == .transcribing {
                ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Transcribing")
            } else {
                EtoVoiceBars(meter: walkie.meter, recording: walkie.listening, playing: speaking)
                    .frame(minWidth: 42).frame(height: 38)
                    .padding(.trailing, 4)
            }
            Menu {
                Toggle("Speak Replies", isOn: Binding(get: { enabled }, set: { on in
                    speak = on
                    if on { output.isMuted = false } else { output.stop() }
                }))
                if output.isReadingAloud || output.speechPaused {
                    Button(output.speechPaused ? "Resume" : "Pause") { output.togglePause() }
                    Button("Stop Speaking") { output.stop() }
                }
                Picker("Playback Speed", selection: Binding(get: { output.speechSpeed }, set: { speed in
                    for _ in VoiceOutputPreferences.speedSteps where output.speechSpeed != speed {
                        output.nextSpeed()
                    }
                })) {
                    ForEach(VoiceOutputPreferences.speedSteps, id: \.self) { speed in
                        Text("\(speed.formatted())×").tag(speed)
                    }
                }
            } label: {
                Image(systemName: "gearshape").font(.system(size: 20, weight: .medium))
                    .frame(width: 46, height: 46).floatingGlass(Circle(), interactive: true)
            }
            .accessibilityLabel("Voice settings")
            if walkie.phase == .transcribing {
                Button { walkie.cancel() } label: {
                    Image(systemName: "stop.fill").frame(width: 46, height: 46)
                        .floatingGlass(Circle(), interactive: true)
                }.accessibilityLabel("Cancel Transcription")
            } else {
                talkButton(side: talkSize)
            }
            Button {
                walkie.cancel()
                output.stop()
                close?()
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Color.red.gradient, in: Circle())
            }
            .accessibilityLabel("End Walkie-Talkie")
        }
        .padding(.horizontal, 14).padding(.vertical, 14)
        .overlay(alignment: .bottom) {
            Capsule().fill(.secondary.opacity(0.4)).frame(width: 46, height: 3).padding(.bottom, 5)
        }
        .floatingGlass(Capsule(), interactive: false)
        .buttonStyle(.plain)
    }

    var body: some View {
        Group {
            if close != nil { controls }
            else { boardControls }
        }
        .onAppear { SpeechCapsulePlacement.shared.setBarOwnsControls(true, owner: owner) }
        .onDisappear {
            SpeechCapsulePlacement.shared.setBarOwnsControls(false, owner: owner)
            walkie.micTouchActive = false
            walkie.cancel()
        }
    }

    private var boardControls: some View {
        let audible = speak && !output.isMuted
        return HStack(spacing: 8) {
            Button {
                speak = !audible
                if audible { output.stop() }
                else { output.isMuted = false }
            } label: {
                Image(systemName: audible ? "speaker.wave.2.fill" : "speaker.slash")
                    .foregroundStyle(audible ? EtoPalette.accentColor : .secondary)
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .accessibilityLabel("Speak Replies")
            .accessibilityValue(audible ? Text("On") : Text("Off"))
            .contextMenu {
                if output.isReadingAloud || output.speechPaused {
                    Button(output.speechPaused ? "Resume" : "Pause") { output.togglePause() }
                    Button("Stop Speaking") { output.stop() }
                }
                Button("Change Playback Speed") { output.nextSpeed() }
            }
            VStack(spacing: 0) {
                EtoWalkieGlow(meter: walkie.meter)
                    .frame(height: 36)
                status
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 18)
            }
            .frame(maxWidth: .infinity)
            if walkie.phase == .transcribing {
                Button { walkie.cancel() } label: {
                    Image(systemName: "stop.fill").frame(width: 52, height: 52)
                }
                .accessibilityLabel("Cancel Transcription")
            } else {
                talkButton(side: talkSize)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.top, 8)
    }

    @ViewBuilder private var status: some View {
        if case .recording(let started) = walkie.phase {
            HStack(spacing: 5) {
                Text("Release to send · ↑ Cancel")
                Text(started, style: .timer).monospacedDigit().fixedSize()
            }
        } else if walkie.phase == .transcribing {
            Text("Transcribing…")
        } else if !available {
            Text(hasDraft ? "Finish editing to talk" : "Waiting for chat…")
        } else if cancelled {
            Text("Cancelled")
        } else {
            Text("Hold to talk")
        }
    }

    private func talkButton(side: CGFloat) -> some View {
        Image(systemName: walkie.listening ? "waveform" : close == nil ? "mic.fill" : "mic")
            .font(.system(size: side * 0.4, weight: .medium))
            .foregroundStyle(close == nil || walkie.listening ? Color.white : .primary)
            .frame(width: side, height: side)
            .background {
                if close == nil { Circle().fill(EtoPalette.accentColor.gradient) }
                else if walkie.listening { Circle().fill(.orange.gradient) }
                else { Color.clear.floatingGlass(Circle(), interactive: true) }
            }
            .opacity(available ? 1 : 0.55)
            .scaleEffect(!reduced && holding && !cancelled ? 0.96 : 1)
            .animation(reduced ? nil : .easeOut(duration: 0.15), value: holding)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .updating($touching) { _, down, _ in down = true }
                .onChanged { drag in
                    guard !cancelled else { return }
                    if !holding {
                        guard available, walkie.beginPress(actions) else { cancelled = true; return }
                        walkie.micTouchActive = true
                        holding = true
                    }
                    if drag.translation.height <= -56 {
                        cancelled = true
                        walkie.cancel()
                    }
                }
                .onEnded { drag in
                    if holding && !cancelled {
                        if drag.translation.height <= -56 { walkie.cancel() }
                        else { _ = walkie.endPress(actions) }
                    }
                    walkie.micTouchActive = false
                    holding = false
                    cancelled = false
                })
            .onChange(of: touching) { _, down in
                if !down {
                    if holding { walkie.cancel() }
                    walkie.micTouchActive = false
                    holding = false
                    cancelled = false
                }
            }
            .disabled(!available)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(walkie.listening ? Text("Send Voice Message") : Text("Start Recording"))
            .accessibilityHint("Hold to record, release to send, slide up to cancel.")
            .accessibilityAction {
                if walkie.listening { walkie.release(actions) }
                else { _ = walkie.beginPress(actions) }
            }
            .accessibilityAction(named: Text("Cancel Recording")) { walkie.cancel() }
    }
}
