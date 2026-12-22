import Contacts
import CoreLocation
import EventKit
import HomeKit
import Photos
import SwiftUI

/// Creating a Home manager can itself trigger the system prompt. Keep it
/// absent until the user asks, including when returning from Settings.
@MainActor
final class EtoAccess: NSObject, ObservableObject, CLLocationManagerDelegate, HMHomeManagerDelegate {
    enum Service: CaseIterable {
        case calendar, reminders, contacts, photos, location, home

        var title: LocalizedStringKey {
            switch self {
            case .calendar: "Calendar"
            case .reminders: "Reminders"
            case .contacts: "Contacts"
            case .photos: "Photos"
            case .location: "Location"
            case .home: "HomeKit"
            }
        }

        var example: LocalizedStringKey {
            switch self {
            case .calendar: "Check your schedule and add events."
            case .reminders: "Read lists and set reminders."
            case .contacts: "Look up someone you mention by name."
            case .photos: "Find and share photos you choose."
            case .location: "Find nearby places and support active background tasks."
            case .home: "Check and control your accessories."
            }
        }

        var symbol: String {
            switch self {
            case .calendar: "calendar"
            case .reminders: "list.bullet.circle.fill"
            case .contacts: "person.crop.circle.fill"
            case .photos: "photo.on.rectangle.angled"
            case .location: "location.fill"
            case .home: "house.fill"
            }
        }

        var color: Color {
            switch self {
            case .calendar: .red
            case .reminders: .teal
            case .contacts: .indigo
            case .photos: .pink
            case .location: .blue
            case .home: .orange
            }
        }
    }

    enum Status {
        case available, enabled, limited, settings, restricted

        static func eventKit(_ status: EKAuthorizationStatus) -> Self {
            switch status {
            case .fullAccess: .enabled
            case .restricted: .restricted
            case .notDetermined, .writeOnly: .available
            default: .settings
            }
        }

        static func contacts(_ status: CNAuthorizationStatus) -> Self {
            if #available(iOS 18, *), status == .limited { return .limited }
            switch status {
            case .authorized: return .enabled
            case .restricted: return .restricted
            case .notDetermined: return .available
            default: return .settings
            }
        }

        static func photos(_ status: PHAuthorizationStatus) -> Self {
            switch status {
            case .authorized: .enabled
            case .limited: .limited
            case .restricted: .restricted
            case .notDetermined: .available
            default: .settings
            }
        }

        var canRead: Bool { self == .enabled || self == .limited }
    }

    private let location = CLLocationManager()
    // Reuse a manager only after a user-initiated request in this process.
    // Creating one to probe on launch could prompt before the user taps.
    private static var requestedHome: HMHomeManager?
    private var home: HMHomeManager?
    @Published private(set) var homeNeedsHelp = false
    @Published private(set) var states: [Service: Status] = [:]
    private var requestID = UUID()
    @Published private(set) var pending: Service?
    @Published var error: String?

    override init() {
        super.init()
        location.delegate = self
        home = Self.requestedHome
        home?.delegate = self
        refresh()
    }

    func refresh() {
        let locationStatus: Status = switch location.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: .enabled
        case .notDetermined: .available
        case .restricted: .restricted
        default: .settings
        }
        states = [
            .calendar: .eventKit(EKEventStore.authorizationStatus(for: .event)),
            .reminders: .eventKit(EKEventStore.authorizationStatus(for: .reminder)),
            .contacts: .contacts(CNContactStore.authorizationStatus(for: .contacts)),
            .photos: .photos(PHPhotoLibrary.authorizationStatus(for: .readWrite)),
            .location: locationStatus, .home: Self.homeStatus(home?.authorizationStatus ?? [])
        ]
        if states[.home] != .available { homeNeedsHelp = false }
        if let pending, states[pending] != .available { self.pending = nil }
    }

    func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    func request(_ service: Service) {
        guard pending == nil else { return }
        if states[service] == .settings || states[service] == .limited {
            openSettings()
            return
        }
        guard states[service] == .available else { return }
        let id = UUID()
        requestID = id
        pending = service
        switch service {
        case .location:
            location.requestWhenInUseAuthorization()
        case .home:
            // The access screen starts HomeKit after rendering the tap.
            homeNeedsHelp = false
            return
        case .calendar, .reminders, .contacts, .photos:
            Task { [weak self] in
                do {
                    let granted = try await Self.ask(service)
                    self?.finishRequest(id, service, granted: granted)
                } catch {
                    self?.finishRequest(id, service, granted: false, message: error.localizedDescription)
                }
            }
        }
        // A missing system callback must not block every other service.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            self?.finishRequest(id, service, granted: false)
        }
    }

    private static func ask(_ service: Service) async throws -> Bool {
        switch service {
        case .calendar: try await EKEventStore().requestFullAccessToEvents()
        case .reminders: try await EKEventStore().requestFullAccessToReminders()
        case .contacts: try await CNContactStore().requestAccess(for: .contacts)
        case .photos: Status.photos(await PHPhotoLibrary.requestAuthorization(for: .readWrite)).canRead
        case .home, .location: false // delegate-based
        }
    }

    private func finishRequest(_ id: UUID, _ service: Service, granted: Bool, message: String? = nil) {
        guard requestID == id, pending == service else { return }
        refresh()
        guard pending == service else { return }
        // A successful callback can precede the new status. Check again
        // before showing a retry, and never infer full access from a Bool.
        if granted {
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                self?.finishRequest(id, service, granted: false)
            }
        } else {
            pending = nil
            error = message ?? AppLocalized("Access couldn’t be confirmed. Check your privacy settings or try again later.")
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in refresh() }
    }

    private static func homeStatus(_ status: HMHomeManagerAuthorizationStatus) -> Status {
        if status.contains(.restricted) { return .restricted }
        if status.contains(.authorized) { return .enabled }
        return status.contains(.determined) ? .settings : .available
    }

    /// Creating HMHomeManager is the permission request. Give the button
    /// transaction and any preceding privacy prompt time to finish first.
    func requestHomeIfPending() async {
        guard pending == .home else { return }
        let id = requestID
        var started = false
        var checks = 0
        while checks < 20 {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard pending == .home, requestID == id, !Task.isCancelled else { return }
            // A system sheet makes the app inactive. Only count time during
            // which the user could actually be looking at a stuck spinner.
            guard UIApplication.shared.applicationState == .active else { continue }
            if !started {
                started = true
                if Self.homeStatus(home?.authorizationStatus ?? []) == .available {
                    // A retry must not keep waiting on a silent manager.
                    home?.delegate = nil
                    let manager = HMHomeManager()
                    home = manager
                    Self.requestedHome = manager
                    manager.delegate = self
                }
            }
            updateHome(home?.authorizationStatus ?? [])
            guard pending == .home else { return }
            checks += 1
        }
        // Leave the delegate attached for a late decision. Silence is not a denial.
        pending = nil
        homeNeedsHelp = true
    }

    private func updateHome(_ status: HMHomeManagerAuthorizationStatus) {
        let result = Self.homeStatus(status)
        guard result != .available else { return }
        states[.home] = result
        homeNeedsHelp = false
        if pending == .home { pending = nil }
    }

    nonisolated func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        Task { @MainActor in
            guard manager === home else { return }
            updateHome(status)
        }
    }

    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        Task { @MainActor in
            guard manager === home else { return }
            updateHome(manager.authorizationStatus)
        }
    }
}

struct EtoAccessChoices: View {
    @StateObject private var access = EtoAccess()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 0) {
            ForEach(EtoAccess.Service.allCases, id: \.self) { service in
                if service != .calendar { Divider().padding(.leading, 46) }
                row(service)
                if service == .home && access.homeNeedsHelp {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No HomeKit prompt? Check Privacy & Security → HomeKit in Settings. If R. Eto isn’t listed, try connecting again.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("Open Settings") { access.openSettings() }
                            .frame(minHeight: 44)
                            .disabled(access.pending != nil)
                    }
                    .padding(.leading, 46)
                }
            }
            Divider().padding(.leading, 46)
            EtoConnectionsView().disabled(access.pending != nil)
        }
        .task(id: access.pending == .home) { await access.requestHomeIfPending() }
        .onChange(of: phase) { _, phase in if phase == .active { access.refresh() } }
        .alert("Couldn’t Check Access", isPresented: Binding(get: { access.error != nil }, set: { if !$0 { access.error = nil } })) {
            Button("OK") { access.error = nil }
        } message: { Text(access.error ?? "") }
    }

    private func row(_ service: EtoAccess.Service) -> some View {
        let status = access.states[service] ?? .available
        return HStack(spacing: 12) {
            Image(systemName: service.symbol)
                .font(.title2).foregroundStyle(service.color)
                .frame(width: 34).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(service.title).font(.headline)
                Text(service.example).font(.subheadline).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if access.pending == service {
                ProgressView()
            } else if status == .enabled {
                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green)
                    .accessibilityLabel("Connected")
            } else if status == .restricted {
                Text("Restricted").font(.footnote).foregroundStyle(.secondary)
            } else {
                Button { access.request(service) } label: {
                    Text(status == .limited ? "Limited" : status == .settings ? "Settings" : "Connect").font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(EtoPalette.accentWashColor.opacity(0.10), in: Capsule())
                        .frame(minHeight: 44)
                }
                .disabled(access.pending != nil)
                .accessibilityLabel(Text(service.title) + Text(", ") +
                    Text(status == .limited ? "Limited, open Settings" : status == .settings ? "Open Settings" : "Connect"))
            }
        }
        .padding(.vertical, 14)
        .accessibilityElement(children: .contain)
    }
}
