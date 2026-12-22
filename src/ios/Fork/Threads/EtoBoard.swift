import SwiftUI
import UserNotifications

struct EtoBoardPost: Equatable {
    let message: String
    private(set) var next: String
    private(set) var deadline: Date?

    init?(message: String, next: String = "", seconds: Int? = nil, now: Date = Date()) {
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, message.count <= 96, next.count <= 96 else { return nil }
        if let seconds, !(1...86400).contains(seconds) { return nil }
        self.message = message
        self.next = next.trimmingCharacters(in: .whitespacesAndNewlines)
        self.deadline = seconds.map { now.addingTimeInterval(Double($0)) }
    }

    func preservingTimer(from previous: Self?, at now: Date) -> Self {
        guard deadline == nil, let previous, let left = previous.remaining(at: now), left > 0 else { return self }
        var result = self
        result.deadline = previous.deadline
        if next.isEmpty { result.next = previous.next }
        return result
    }

    func remaining(at now: Date) -> Int? {
        deadline.map { max(0, Int(ceil($0.timeIntervalSince(now)))) }
    }

    func headline(at now: Date) -> String {
        remaining(at: now) == 0 ? (next.isEmpty ? AppLocalized("Time’s up") : next) : message
    }
}

/// A board belongs to one chat VM. No global subscription to unrelated chats.
@MainActor
final class EtoBoard: ObservableObject {
    @Published private(set) var post: EtoBoardPost?
    @Published private(set) var notifications = false
    @Published private(set) var notice: String?
    var active = false
    var sessionID: String?
    private var notificationID: String?

    static let tool = AgentToolDefinition(
        name: "eto_board",
        description: "Test Mode is open. Post a short, glanceable update for the user here. For guided tasks show the current step and next step. Only set a countdown when requested. A new timed post replaces the board timer. Do not include secrets. This does not schedule agent work.",
        parameters: [
            "tool_title": AgentToolParam(type: .string, description: "Short description"),
            "message": AgentToolParam(type: .string, description: "Current instruction or update, 1–96 characters."),
            "next": AgentToolParam(type: .string, description: "Next step, up to 96 characters. Shown when time runs out."),
            "seconds": AgentToolParam(type: .integer, description: "Optional requested countdown, 1–86400 seconds.")
        ], required: ["tool_title", "message"], propertyOrdering: ["tool_title", "message", "next", "seconds"])

    func publish(_ args: [String: Any]) async -> (String, Bool) {
        guard active, let text = args["message"] as? String,
              args["seconds"] == nil || args["seconds"] is Int,
              let update = EtoBoardPost(message: text, next: args["next"] as? String ?? "", seconds: args["seconds"] as? Int)
        else { return ("Board unavailable or invalid post.", false) }
        let value = update.preservingTimer(from: post, at: Date())
        if let deadline = value.deadline, deadline == post?.deadline {
            post = value
        } else {
            await replace(value)
        }
        return ("Posted to Test Mode. " + (notice ?? ""), true)
    }

    func replace(_ value: EtoBoardPost?) async {
        post = value
        await reschedule()
    }

    func toggleNotifications() async {
        if notifications { notifications = false }
        else {
            notifications = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
            if !notifications { notice = AppLocalized("Allow notifications in Settings for timer alerts."); return }
        }
        await reschedule()
    }

    private func reschedule() async {
        let center = UNUserNotificationCenter.current()
        if let notificationID { center.removePendingNotificationRequests(withIdentifiers: [notificationID]) }
        notificationID = nil
        notice = nil
        guard notifications, let left = post?.remaining(at: Date()), left > 0 else { return }
        let id = "eto.board." + UUID().uuidString
        notificationID = id
        let content = UNMutableNotificationContent()
        content.title = AppLocalized("Eto timer")
        content.body = AppLocalized("Time’s up. Check the board for your next step.")
        content.sound = .default
        if let sessionID { content.userInfo = ["sessionId": sessionID] }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: Double(left), repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            if notificationID != id { center.removePendingNotificationRequests(withIdentifiers: [id]) }
        } catch {
            if notificationID == id { notice = AppLocalized("Timer running without an alert.") }
        }
    }
}

struct EtoBoardView: View {
    @ObservedObject var vm: AIChatViewModel
    @ObservedObject var board: EtoBoard
    let actions: ComposerActionChannel
    @StateObject private var walkie = EtoWalkie()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var locks = SessionLockStore.shared

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("Test Mode", systemImage: "rectangle.split.3x3").font(.headline)
                Spacer()
                Button { Task { await board.toggleNotifications() } } label: {
                    Image(systemName: board.notifications ? "bell.fill" : "bell.slash")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Timer notifications")
                .accessibilityValue(board.notifications ? Text("On") : Text("Off"))
                Button("Done") { dismiss() }.buttonStyle(.bordered)
            }
            if let id = vm.sessionId, locks.isVisuallyLocked(id) {
                Text("Locked")
            } else {
                GeometryReader { bounds in
                    ScrollView {
                        VStack(spacing: 18) {
                            TimelineView(.periodic(from: .now, by: 1)) { tick in
                                face(at: tick.date, wide: bounds.size.width >= 475 && bounds.size.height < 380)
                            }
                            if let notice = board.notice { Text(notice).font(.footnote) }
                            if board.post == nil {
                                Text("Ask Eto to guide you through a recipe, or try a short timer.")
                                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                                Button("Try a 30-second timer") {
                                    Task {
                                        _ = await board.publish(["message": "Steep the tea", "next": "Remove the tea bag", "seconds": 30])
                                    }
                                }.buttonStyle(.bordered)
                            } else {
                                Button("Clear board and timer") { Task { await board.replace(nil) } }
                                    .font(.subheadline)
                            }
                        }.padding(.vertical, 8)
                    }
                }
                if EtoSpeaking.enabled {
                    EtoWalkiePanel(walkie: walkie, actions: actions,
                                   available: actions.send(.walkieAvailable), hasDraft: vm.editingMessageIndex != nil,
                                   talkSize: 88)
                        .padding(.bottom, 12)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(.white)
        .onAppear {
            board.active = true
            board.sessionID = vm.sessionId
            IdleTimerLease.set(.etoBoard, held: true)
        }
        .onDisappear {
            board.active = false
            walkie.cancel()
            IdleTimerLease.set(.etoBoard, held: false)
        }
        .onChange(of: vm.sessionId) { _, id in board.sessionID = id }
        .onChange(of: phase) { _, value in
            if value != .active { walkie.cancel() }
        }
    }

    private func countdown(_ left: Int, size: CGFloat) -> some View {
        let time = left >= 3600
            ? String(format: "%d:%02d:%02d", left / 3600, left / 60 % 60, left % 60)
            : String(format: "%02d:%02d", left / 60, left % 60)
        return EtoFlipLine(text: time, color: .orange, size: size)
    }

    @ViewBuilder private func instruction(at now: Date, compact: Bool) -> some View {
        if let post = board.post {
            VStack(alignment: .leading, spacing: compact ? 8 : 14) {
                EtoFlipLine(text: post.headline(at: now), color: .white, size: compact ? 24 : 30)
                if post.remaining(at: now) != 0 && !post.next.isEmpty {
                    Text("Up next").font(.caption.bold()).textCase(.uppercase).tracking(2).foregroundStyle(.secondary)
                    Text(post.next).font(.title3.weight(.medium))
                }
            }
        } else {
            EtoFlipLine(text: "Ready", color: .mint, size: 48)
        }
    }

    @ViewBuilder private func face(at now: Date, wide: Bool) -> some View {
        let left = board.post?.remaining(at: now)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Circle().fill(left == 0 ? Color.orange : Color.mint).frame(width: 8, height: 8)
                Text(vm.isProcessing ? "Working" : left == 0 ? "Time’s up" : "Now")
                    .font(.caption.bold()).textCase(.uppercase).tracking(2)
                Spacer()
                if left == nil { Text(now, style: .time).monospacedDigit().foregroundStyle(.secondary) }
            }
            if wide, let left {
                HStack(spacing: 16) {
                    countdown(left, size: 56).frame(maxWidth: 230)
                    instruction(at: now, compact: true)
                }
            } else {
                if let left { countdown(left, size: 74) }
                instruction(at: now, compact: false)
            }
        }
        .padding(16)
        .background(Color(white: 0.075), in: RoundedRectangle(cornerRadius: 24))
    }
}

/// Keep each flap's identity when its character changes. Only the changed
/// letters turn over, including just the last digit on most timer ticks.
private struct EtoFlipLine: View {
    let text: String
    let color: Color
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let columns = size >= 48 ? max(text.count, 5) : 13
        let lines = Self.rows(text.uppercased(), columns: columns)
        VStack(spacing: 4) {
            ForEach(lines.indices, id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(0..<columns, id: \.self) { col in
                        let glyph = col < lines[row].count ? String(lines[row][col]) : " "
                        ZStack {
                            RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.16).gradient)
                            Text(verbatim: glyph)
                                .font(.system(size: size, weight: .bold, design: .monospaced))
                                .lineLimit(1).minimumScaleFactor(0.2)
                                .padding(.horizontal, 2)
                                .foregroundStyle(color)
                                .id(glyph)
                                .transition(reduced ? .identity : .modifier(active: Turn(angle: -88), identity: Turn(angle: 0)))
                            Rectangle().fill(.black.opacity(0.65)).frame(height: 1)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: size * 1.22)
                        .clipped()
                        .animation(reduced ? nil : .easeInOut(duration: 0.28).delay(0.012 * Double(col)), value: glyph)
                    }
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
    }

    static func rows(_ text: String, columns: Int) -> [[Character]] {
        var result: [[Character]] = []
        for word in text.split(whereSeparator: { $0.isWhitespace }) {
            if let last = result.last, last.count + 1 + word.count <= columns {
                result[result.count - 1] += [" "] + Array(word)
            } else {
                var rest = word
                while !rest.isEmpty {
                    result.append(Array(rest.prefix(columns)))
                    rest = rest.dropFirst(columns)
                }
            }
        }
        return result
    }

    private struct Turn: ViewModifier {
        let angle: Double
        func body(content: Content) -> some View {
            content.rotation3DEffect(.degrees(angle), axis: (x: 1, y: 0, z: 0), perspective: 0.45)
        }
    }
}
