import Combine
import SwiftUI

/// Keep the clock and stream observations local. The navigation item's
/// equality key must never change just because another token arrived.
struct EtoConversationSprite: View {
    @ObservedObject var vm: AIChatViewModel
    @ObservedObject var voice: VoiceInputViewModel
    @State private var turn: EtoActivity = .thinking

    private var activity: EtoActivity {
        if voice.state == .recording { return .listening }
        if vm.isReadingAloud && !vm.speechPaused { return .replying }
        if vm.isProcessing { return vm.isCompacting ? .working : turn }
        if voice.state == .processing { return .thinking }
        return vm.inputText.isEmpty && vm.attachments.isEmpty ? .idle : .listening
    }

    // A message owns its blocks. A new tool round can start without a
    // change to the view model's messages array.
    private var response: AnyPublisher<EtoActivity, Never> {
        guard vm.isProcessing, let message = vm.messages.last(where: { !$0.isQueued }),
              message.role == .assistant else {
            return Just(.thinking).eraseToAnyPublisher()
        }
        return message.$blocks.combineLatest(message.$isAwaitingModelResponse)
            .map { blocks, waiting -> EtoActivity in
                guard !waiting, let block = blocks.last else { return .thinking }
                switch block.kind {
                case .text: return .replying
                case .thinking, .info: return .thinking
                default: return .working
                }
            }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    var body: some View {
        EtoBlobSprite(activity: activity)
            .onReceive(response) { if turn != $0 { turn = $0 } }
    }
}

/// Draw in a fixed envelope so the dots can move without resizing the chat row.
struct EtoTypingBubble: View {
    let activity: EtoActivity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @Environment(\.layoutDirection) private var direction
    @State private var clock = EtoBlobClock(.thinking, at: Date())

    private var label: String {
        switch activity {
        case .working: AppLocalized("Working…")
        case .replying: AppLocalized("Replying…")
        default: AppLocalized("Thinking")
        }
    }

    var body: some View {
        let still = reduceMotion || scene != .active
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { tick in
            let phase = still ? nil : clock.sample(at: tick.date).phase
            Canvas { context, size in
                let scale = min(size.width / 70, size.height / 44)
                context.translateBy(x: size.width / 2, y: size.height / 2)
                context.scaleBy(x: direction == .rightToLeft ? -scale : scale, y: scale)
                context.translateBy(x: -35, y: -22)

                // The tail sits on the leading side of an incoming message.
                let bubble = Path { path in
                    path.addRoundedRect(in: CGRect(x: 6, y: 0, width: 64, height: 36),
                                        cornerSize: CGSize(width: 18, height: 18))
                    path.addEllipse(in: CGRect(x: 6, y: 26, width: 12, height: 12))
                    path.addEllipse(in: CGRect(x: 0, y: 38, width: 6, height: 6))
                }
                context.fill(bubble, with: .color(Color(uiColor: .systemGray5)))

                // One soft wave, then a short rest. Keep the bubble itself still.
                for index in 0..<3 {
                    let wave = phase.map { max(0, cos(2.5 * $0 - Double(index) * 0.9)) } ?? 0
                    let pulse = wave * wave
                    let radius = 4.25 + 0.5 * pulse
                    let x = 38 + Double(index - 1) * 13
                    let dot = CGRect(x: x - radius, y: 18 - radius - 1.6 * pulse,
                                     width: 2 * radius, height: 2 * radius)
                    context.opacity = still ? 0.45 : 0.30 + 0.25 * pulse
                    context.fill(Path { $0.addEllipse(in: dot) }, with: .color(.primary))
                }
            }
        }
        .onChange(of: activity, initial: true) { _, new in clock.change(to: new, at: Date()) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label))
    }
}

struct EtoBlobSprite: View {
    let activity: EtoActivity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @State private var clock = EtoBlobClock(.idle, at: Date())

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || scene != .active)) { tick in
            if reduceMotion {
                EtoBlobMark()
            } else {
                let sample = clock.sample(at: tick.date)
                EtoBlobMark(phase: sample.phase, motion: sample.motion)
            }
        }
        .onChange(of: activity, initial: true) { _, new in clock.change(to: new, at: Date()) }
        .accessibilityHidden(true)
    }
}

/// Shares the app icon’s silhouettes and palette.
struct EtoBlobMark: View {
    var phase = 0.0
    var motion = EtoActivity.idle.motion
    var rotation = 0.0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            guard side > 0 else { return }
            context.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
            context.scaleBy(x: side / 100, y: side / 100)
            let compact = side < 42
            let orb = Path(ellipseIn: CGRect(x: 1, y: 1, width: 98, height: 98))
            let shade = scheme == .dark
                ? Color(red: 0.76, green: 0.85, blue: 0.98)
                : Color(red: 0.18, green: 0.30, blue: 0.48)
            if opaque {
                context.fill(orb, with: .color(scheme == .dark ? .init(white: 0.22) : .init(white: 0.92)))
            } else {
                context.fill(orb, with: .radialGradient(Gradient(colors: [
                    shade.opacity(0.02), shade.opacity(0.055), shade.opacity(0.09),
                    shade.opacity(0.20), shade.opacity(0.40)
                ]), center: CGPoint(x: 46, y: 43), startRadius: 8, endRadius: 58))
            }

            // Onboarding spins the colours inside a stationary glass sphere.
            var inside = context
            inside.clip(to: orb)
            inside.translateBy(x: 50, y: 50)
            inside.rotate(by: .radians(rotation))
            let scale = motion.orbScale
            inside.scaleBy(x: scale, y: scale)
            inside.translateBy(x: -50, y: -50)
            for blob in EtoBlob.all {
                let surface = blob.surface(phase: phase, motion: motion)
                draw(blob, surface: surface, compact: compact, in: inside)
            }
            if !opaque { reflect(orb, compact: compact, in: context) }
        }
        .accessibilityHidden(true)
    }

    private func reflect(_ orb: Path, compact: Bool, in context: GraphicsContext) {
        // The same window crosses all four colours. The light converges again
        // on the opposite side of the sphere.
        let window = CGPoint(x: 30, y: 17)
        let focus = CGPoint(x: 78, y: 81)
        context.fill(orb, with: .radialGradient(
            Gradient(colors: [.white.opacity(0.58), .white.opacity(0)]),
            center: window, startRadius: 1, endRadius: 36))
        context.fill(orb, with: .radialGradient(
            Gradient(colors: [.white.opacity(0.92), .white.opacity(0.28), .white.opacity(0)]),
            center: focus, startRadius: 0, endRadius: 22))
        context.fill(Self.windowReflection, with: .radialGradient(
            Gradient(colors: [.white, .white.opacity(0.76), .white.opacity(0.03)]),
            center: window, startRadius: 0, endRadius: 41))
        if compact { return }
        context.fill(Self.caustic, with: .radialGradient(
            Gradient(colors: [.white, .white.opacity(0)]),
            center: focus, startRadius: 2, endRadius: 33))
        context.fill(Self.glint, with: .linearGradient(
            Gradient(colors: [.white.opacity(0.32), .white, .white.opacity(0.12)]),
            startPoint: CGPoint(x: 81, y: 19), endPoint: CGPoint(x: 92, y: 37)))
    }

    private static let windowReflection = Path { p in
        p.move(to: CGPoint(x: 9, y: 36))
        p.addCurve(to: CGPoint(x: 69, y: 10), control1: CGPoint(x: 17, y: 10), control2: CGPoint(x: 48, y: 0))
        p.addQuadCurve(to: CGPoint(x: 62, y: 16), control: CGPoint(x: 66, y: 15))
        p.addCurve(to: CGPoint(x: 9, y: 36), control1: CGPoint(x: 43, y: 13), control2: CGPoint(x: 21, y: 20))
    }

    private static let caustic = Path { p in
        p.move(to: CGPoint(x: 45, y: 92))
        p.addCurve(to: CGPoint(x: 94, y: 54), control1: CGPoint(x: 69, y: 99), control2: CGPoint(x: 92, y: 81))
        p.addCurve(to: CGPoint(x: 45, y: 92), control1: CGPoint(x: 86, y: 72), control2: CGPoint(x: 74, y: 86))
    }

    private static let glint = Path { p in
        p.move(to: CGPoint(x: 80, y: 18))
        p.addQuadCurve(to: CGPoint(x: 92, y: 37), control: CGPoint(x: 90, y: 25))
        p.addQuadCurve(to: CGPoint(x: 80, y: 18), control: CGPoint(x: 83, y: 32))
    }

    private func draw(_ blob: EtoBlob, surface: EtoBlob.Surface, compact: Bool, in context: GraphicsContext) {
        let glass = Path(surface.path)
        let box = glass.boundingRect
        let span = min(box.width, box.height)
        let light = blob.light.color
        let deep = blob.deep.color
        var context = context
        if opaque || compact {
            // At toolbar sizes the whole drop carries the colour.
            let top = CGPoint(x: box.midX - box.width * 0.18, y: box.minY)
            let bottom = CGPoint(x: box.midX + box.width * 0.18, y: box.maxY)
            context.opacity = opaque ? 1 : 0.91
            context.fill(glass, with: .linearGradient(
                Gradient(colors: [light, deep, deep, light]), startPoint: top, endPoint: bottom))
        } else {
            // A little of each colour is refracted out into the clear glass.
            let spill = CGPoint(x: 50 + (box.midX - 50) * 1.45, y: 50 + (box.midY - 50) * 1.45)
            context.fill(Path(ellipseIn: CGRect(x: spill.x - span, y: spill.y - span,
                                                width: 2 * span, height: 2 * span)), with: .radialGradient(
                Gradient(colors: [light.opacity(0.42), light.opacity(0)]),
                center: spill, startRadius: 0, endRadius: span))
            let shadow = blob.deep.mixed(with: EtoPalette.ink, t: 0.32).color
            context.fill(glass, with: .radialGradient(Gradient(colors: [
                light.opacity(0.24), light.opacity(0.56), deep.opacity(0.81), light.opacity(0.52)
            ]), center: surface.point(-1.87 - surface.tilt, depth: 0.41),
                startRadius: 0, endRadius: span * 0.88))

            context.clip(to: glass)
            context.fill(surface.ribbon, with: .radialGradient(Gradient(colors: [
                shadow, deep, light, light.opacity(0.15)
            ]), center: surface.point(1.85 - surface.tilt, depth: 0.47),
                startRadius: 0, endRadius: span * 0.79))
        }
    }
}

private extension EtoBlob.Surface {
    /// A fold of pigment suspended inside the drop, turning with the glass.
    var ribbon: Path {
        let bend = 0.24 * sin(beat)
        func p(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: x, y: y).applying(transform)
        }
        return Path { path in
            path.move(to: p(-0.74, 0.12))
            path.addCurve(to: p(0.59, -0.40), control1: p(-0.66, -0.83), control2: p(0.16, bend - 0.23))
            path.addCurve(to: p(-0.18, 0.65), control1: p(0.93, -0.53), control2: p(0.73, 0.81))
            path.addCurve(to: p(-0.74, 0.12), control1: p(-0.54, 0.6), control2: p(-0.77, 0.46))
        }
    }
}
