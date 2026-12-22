import SwiftUI

/// Ticks and swaps for recipes on screen. Transcript cells are recycled, so
/// `@State` in the card would forget them as soon as the card scrolls away.
@MainActor @Observable
final class EtoRecipeProgress {
    static let shared = EtoRecipeProgress()

    struct Marks {
        var gathered: Set<Int> = []
        var finished: Set<Int> = []
        var asked: Set<Int> = []
        var servings: Int?
    }

    struct Key: Hashable {
        let title: String
        let ingredients: [String]
        let steps: [String]
    }

    private var marks: [Key: Marks] = [:]
    @ObservationIgnored private var lastAsk = Date.distantPast

    subscript(key: Key) -> Marks {
        get { marks[key] ?? Marks() }
        set { marks[key] = newValue }
    }

    /// A double tap must not send the question twice.
    func ask(_ index: Int, in key: Key, send: () -> Bool) {
        guard Date.now.timeIntervalSince(lastAsk) > 1.5, send() else { return }
        lastAsk = .now
        self[key].asked.insert(index)
    }
}

/// A ruled index card. Nothing here changes the card's height: the transcript
/// caches cell heights, so marks only change ink, colour and shadow.
struct EtoRecipeCard: View {
    let title: String
    let summary: String?
    /// What the written amounts are for. Nil on older cards, which get no dial.
    let servings: Int?
    let ingredients: [String]
    let steps: [String]
    /// Sends a question as the user's next message and reports whether it went
    /// out. Nil in exports and read-only transcripts, which show no swap keys.
    var onAsk: ((String) -> Bool)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chatSnapshotRendering) private var snapshotRendering
    private var progress: EtoRecipeProgress { .shared }
    private var key: EtoRecipeProgress.Key { .init(title: title, ingredients: ingredients, steps: steps) }
    private var stock: EtoCardStock { .init(dark: colorScheme == .dark) }

    var body: some View {
        let marks = progress[key]
        VStack(alignment: .leading, spacing: 0) {
            header
            if let servings { servingsRow(servings, chosen: marks.servings ?? servings) }
            columnHeading(AppLocalized("Ingredients"), trailing: onAsk == nil ? nil : AppLocalized("Swap"))
            ForEach(ingredients.indices, id: \.self) { index in
                rule
                ingredientRow(index, marks: marks)
            }
            rule
            columnHeading(AppLocalized("Directions"), trailing: nil).padding(.top, 12)
            ForEach(steps.indices, id: \.self) { index in
                rule
                stepRow(index, done: marks.finished.contains(index))
            }
        }
        .fontDesign(.serif)
        .foregroundStyle(stock.ink)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { paper }
        // Room for the second card and the shadow inside the cell.
        .padding(.top, 4)
        .padding(.bottom, 14)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title)
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if let summary {
                    Text(verbatim: summary).font(.subheadline).foregroundStyle(stock.faded)
                }
            }
            .textSelection(.enabled)
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 12)
            stock.margin.frame(height: 1.5)
        }
    }

    private func servingsRow(_ written: Int, chosen: Int) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(AppLocalized("Servings"))
                    .font(.subheadline.italic())
                    .foregroundStyle(stock.faded)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                if snapshotRendering {
                    Text(verbatim: "\(chosen)").font(.headline).frame(minHeight: 44)
                } else {
                    EtoServingsDial(range: EtoRecipeScale.range(for: written), start: chosen, stock: stock) {
                        progress[key].servings = $0
                    }
                }
            }
            .padding(.leading, 18)
            .padding(.trailing, 12)
            .padding(.vertical, 8)
            rule
        }
    }

    private func scaled(_ ingredient: String, marks: EtoRecipeProgress.Marks) -> String {
        guard let servings, let chosen = marks.servings else { return ingredient }
        return EtoRecipeScale.scale(ingredient, by: Double(chosen) / Double(servings))
    }

    private func question(_ ingredient: String, marks: EtoRecipeProgress.Marks) -> String {
        if let chosen = marks.servings, chosen != servings {
            return AppLocalized("What can I use instead of \(ingredient) in \(title) for \(chosen) servings?")
        }
        return AppLocalized("What can I use instead of \(ingredient) in \(title)?")
    }

    private func columnHeading(_ name: String, trailing: String?) -> some View {
        HStack {
            Text(name).accessibilityAddTraits(.isHeader)
            Spacer()
            if let trailing { Text(trailing).frame(minWidth: 44).accessibilityHidden(true) }
        }
        .font(.subheadline.italic())
        .foregroundStyle(stock.faded)
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    private var rule: some View {
        stock.rule.frame(height: 1).accessibilityHidden(true)
    }

    private func ingredientRow(_ index: Int, marks: EtoRecipeProgress.Marks) -> some View {
        let written = ingredients[index]
        let ingredient = scaled(written, marks: marks)
        let done = marks.gathered.contains(index)
        return HStack(spacing: 4) {
            markButton(done: done) { progress[key].gathered.formSymmetricDifference([index]) } label: {
                Circle()
                    .strokeBorder(stock.faded, lineWidth: 1.25)
                    .frame(width: 20, height: 20)
                    .overlay {
                        Image(systemName: "checkmark")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(stock.pen)
                            .offset(x: 2, y: -3)
                            .opacity(done ? 1 : 0)
                            .scaleEffect(done || reduceMotion ? 1 : 0.4)
                    }
                // The hidden copy holds the row's tallest height across the dial.
                ZStack(alignment: .leading) {
                    if let servings {
                        Text(verbatim: EtoRecipeScale.widest(written, servings: servings)).hidden()
                    }
                    Text(verbatim: ingredient).strikethrough(done, color: stock.pen)
                }
                .monospacedDigit()
            }
            if let onAsk {
                let asked = marks.asked.contains(index)
                Button {
                    progress.ask(index, in: key) {
                        onAsk(question(ingredient, marks: marks))
                    }
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                }
                .modifier(EtoSwapButton(stock: stock, asked: asked))
                .accessibilityLabel(AppLocalized("Swap \(ingredient)"))
                .accessibilityHint(AppLocalized("Asks for a substitute"))
                .accessibilityValue(asked ? AppLocalized("Asked") : "")
            }
        }
        .padding(.trailing, 12)
    }

    private func stepRow(_ index: Int, done: Bool) -> some View {
        markButton(done: done, alignment: .firstTextBaseline) {
            progress[key].finished.formSymmetricDifference([index])
        } label: {
            Text(verbatim: "\(index + 1)")
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(done ? stock.faded : stock.pen)
                .frame(minWidth: 20)
            Text(verbatim: steps[index]).strikethrough(done, color: stock.pen)
        }
        .padding(.trailing, 18)
    }

    private func markButton<Label: View>(done: Bool, alignment: VerticalAlignment = .center,
                                         action: @escaping () -> Void,
                                         @ViewBuilder label: () -> Label) -> some View {
        Button {
            Haptics.selection()
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { action() }
        } label: {
            HStack(alignment: alignment, spacing: 12) { label() }
                .font(.body)
                .multilineTextAlignment(.leading)
                .foregroundStyle(done ? stock.faded : stock.ink)
                .padding(.leading, 18)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(done ? [.isButton, .isSelected] : .isButton)
    }

    private var paper: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return ZStack {
            // The next card in the box.
            shape.fill(stock.under)
                .overlay { shape.strokeBorder(stock.edge, lineWidth: 0.5) }
                .padding(.horizontal, 7)
                .offset(y: 5)
                .shadow(color: .black.opacity(0.10), radius: 3, y: 2)
            shape.fill(LinearGradient(colors: [stock.top, stock.bottom], startPoint: .top, endPoint: .bottom))
                // Light catches the top edge of the card.
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [stock.glint, stock.edge],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.14), radius: 5, y: 3)
        }
        .accessibilityHidden(true)
    }
}

struct EtoCardStock {
    let top, bottom, under, edge, glint, ink, faded, pen, penFill, rule, margin: Color

    /// Dark stock is true black for OLED. Shadows vanish on it, so the lit
    /// edges (`glint` and `edge`) carry the card's depth instead.
    init(dark: Bool) {
        func pick(_ light: UInt32, _ night: UInt32) -> Color { EtoRGB(hex: dark ? night : light).color }
        top = pick(0xFFFDF6, 0x0B0B0A)
        bottom = pick(0xFAF3E3, 0x000000)
        under = pick(0xEFE6D2, 0x000000)
        edge = pick(0xDDD1B8, 0x2E2C28)
        glint = pick(0xFFFFFF, 0x57534A)
        ink = pick(0x2B2A33, 0xF3EBDB)
        faded = pick(0x6B6457, 0xBDB2A0)
        // Browser link blue. Pure blue is too dim for thin marks on black, so
        // those use the web-safe #3366FF and only fills go to #0000FF.
        pen = (dark ? EtoPalette.accentDark : EtoPalette.accent).color
        penFill = pick(0x0000EE, 0x0000FF)
        rule = pick(0xC9DAE6, 0x222B32)
        margin = pick(0xDD7A6B, 0xC46A5D)
    }
}

/// The system's round bordered button, filled once the question has been asked.
private struct EtoSwapButton: ViewModifier {
    let stock: EtoCardStock
    let asked: Bool

    func body(content: Content) -> some View {
        Group {
            if asked {
                content.buttonStyle(.borderedProminent).foregroundStyle(.white)
            } else {
                content.buttonStyle(.bordered).foregroundStyle(stock.pen)
            }
        }
        .buttonBorderShape(.circle)
        .controlSize(.small)
        .fontWeight(.semibold)
        // A pale wash of this blue turns lavender, so an unused key stays grey.
        .tint(asked ? stock.penFill : stock.ink)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
}

/// A numbered wheel set into the card. Drag it, or tap a number to turn to it.
private struct EtoServingsDial: View {
    let range: ClosedRange<Int>
    let stock: EtoCardStock
    let onChange: (Int) -> Void
    @State private var position: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let width: CGFloat = 200
    private let notch: CGFloat = 40

    init(range: ClosedRange<Int>, start: Int, stock: EtoCardStock, onChange: @escaping (Int) -> Void) {
        self.range = range
        self.stock = stock
        self.onChange = onChange
        _position = State(initialValue: start)
    }

    var body: some View {
        ScrollViewReader { proxy in
            wheel
                // The bound position doesn't move a wheel that is just being laid out.
                .onAppear { if let position { proxy.scrollTo(position, anchor: .center) } }
        }
        .frame(width: width, height: 44)
        .background { well }
        .overlay(alignment: .top) { pointer }
        .clipShape(Capsule())
        .onChange(of: position) { _, count in
            guard let count else { return }
            Haptics.selection()
            onChange(count)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppLocalized("Servings"))
        .accessibilityValue(Text(verbatim: "\(position ?? range.lowerBound)"))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 1 : -1
            turn(to: (position ?? range.lowerBound) + step)
        }
    }

    private var wheel: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(range, id: \.self) { count in
                    Text(verbatim: "\(count)")
                        .font(.system(size: 17, weight: count == position ? .bold : .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(count == position ? stock.ink : stock.faded)
                        .frame(width: notch, height: 44)
                        .contentShape(Rectangle())
                        .onTapGesture { turn(to: count) }
                        // Numbers narrow towards the ends, as on a wheel.
                        .scrollTransition(.interactive, axis: .horizontal) { view, phase in
                            view.scaleEffect(x: 1 - abs(phase.value) * 0.4, y: 1 - abs(phase.value) * 0.15)
                                .opacity(1 - abs(phase.value) * 0.6)
                        }
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, (width - notch) / 2, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $position, anchor: .center)
    }

    private func turn(to count: Int) {
        guard range.contains(count) else { return }
        withAnimation(reduceMotion ? nil : .snappy) { position = count }
    }

    /// Shade at both ends and the top makes the wheel sit below the paper.
    private var well: some View {
        Capsule()
            .fill(LinearGradient(colors: [stock.under, stock.top, stock.under], startPoint: .leading, endPoint: .trailing)
                .shadow(.inner(color: .black.opacity(0.28), radius: 2.5, y: 1.5)))
            .overlay { Capsule().strokeBorder(stock.edge, lineWidth: 1) }
    }

    private var pointer: some View {
        Capsule().fill(stock.margin).frame(width: 3, height: 8)
            .allowsHitTesting(false)
    }
}

extension AIChatViewModel {
    /// A swap key is the user's own message: it starts a turn, or queues behind
    /// the running one, and leaves the composer's draft alone.
    var canAskFromCard: Bool { !isHelper && remoteDeviceId == nil }

    func askFromCard(_ question: String) -> Bool {
        guard canAskFromCard, isReady, !isCompacting else { return false }
        if isProcessing {
            enqueuePrompt(overrideText: question)
        } else {
            Haptics.impact(.light)
            send(overrideText: question)
        }
        guard isProcessing else { return false }
        forceScrollToBottom.send()
        return true
    }
}
