import SwiftUI

private extension EtoConnector {
    var symbol: String {
        switch self {
        case .gmail: "envelope.fill"
        case .slack: "number"
        case .zapier: "bolt.fill"
        }
    }

    var icon: some View {
        Image(systemName: symbol)
            .font(.title2.weight(.semibold))
            .foregroundStyle(self == .gmail ? Color.red : self == .slack ? .purple : .orange)
            .frame(width: 34).accessibilityHidden(true)
    }

    var example: LocalizedStringKey {
        switch self {
        case .gmail: "Find emails and summarize threads."
        case .slack: "Catch up on channels and messages."
        case .zapier: "Use apps connected to Zapier."
        }
    }

    @MainActor var signedIn: Bool {
        guard let server = saved else { return false }
        return MCPOAuthController.isAuthorized(server: server.id)
    }
}

/// Reused during setup and in Settings. Only a direct sign-in gets a check
/// next to the app. Zapier can be signed in with no apps linked at all.
struct EtoConnectionsView: View {
    @ObservedObject private var store = MCPStore.shared
    @State private var selected: EtoConnector?

    var body: some View {
        VStack(spacing: 0) {
            row(.gmail)
            Divider().padding(.leading, 46)
            row(.slack)
        }
        .disabled(store.waitingForProtectedData)
        .sheet(item: $selected) { app in
            EtoConnectSheet(app: app)
        }
    }

    private func row(_ app: EtoConnector) -> some View {
        let connected = app.signedIn && app.saved?.enabled == true
        return Button { selected = app } label: {
            HStack(spacing: 12) {
                app.icon
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: app.name).font(.headline)
                    Text(app.example).font(.subheadline).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if connected {
                    Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green)
                        .accessibilityLabel("Connected")
                } else {
                    Text(app.saved != nil ? "Manage" : "Connect")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tint)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(EtoPalette.accentWashColor.opacity(0.10), in: Capsule())
                        .frame(minHeight: 44)
                }
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("eto.connect.\(app.id)")
    }
}

private struct EtoConnectSheet: View {
    let app: EtoConnector
    @ObservedObject private var store = MCPStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var phase: MCPOAuthController.SignInPhase?
    @State private var error: String?
    @State private var disconnect: EtoConnector?
    @State private var tools: MCPServerConfig?

    private var directID: String {
        app.bundledID.isEmpty ? app.saved?.oauth?.clientId ?? "" : app.bundledID
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        app.icon
                        Text(app == .gmail ? "“Which emails need a reply today?”" : "“What did I miss in #general?”")
                            .font(.headline)
                    }
                    .padding(.vertical, 8)
                } footer: {
                    Text("When you ask a question, relevant messages may be shared with your AI provider.")
                }
                if let phase {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(status(phase))
                    }
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").font(.subheadline)
                }
                direct
                if EtoConnector.zapier.saved != nil {
                    zapier
                } else if !app.signedIn {
                    Section {
                        DisclosureGroup("Other ways to connect") { zapierOptions }
                    }
                }
            }
            .disabled(phase != nil || store.waitingForProtectedData)
            .navigationTitle(app.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.disabled(phase != nil)
                }
            }
            .interactiveDismissDisabled(phase != nil)
            .confirmationDialog("Disconnect \(disconnect?.name ?? "")?", isPresented: Binding(
                get: { disconnect != nil }, set: { if !$0 { disconnect = nil } }
            ), presenting: disconnect) { service in
                Button("Disconnect", role: .destructive) {
                    if let server = service.saved {
                        MCPOAuthController.signOut(server: server.id)
                        store.load()
                    }
                }
            } message: { service in
                Text(service == .zapier
                     ? "This signs R. Eto out of Zapier on this device for all apps, including Gmail and Slack. Your accounts stay linked in Zapier."
                     : "This signs R. Eto out on this device. You can reconnect at any time.")
            }
            .sheet(item: $tools) { MCPToolsSheet(serverName: $0.id) }
        }
        .tint(EtoPalette.accentColor)
    }

    private var direct: some View {
        Section {
            if app.signedIn, let server = app.saved {
                management(app, server: server)
            } else if app.directConfig(clientID: directID, loopback: MCPOAuthController.defaultRedirectURI) != nil {
                directAction
            } else {
                Label("Direct sign-in for \(app.name) isn’t available in this build.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var directAction: some View {
        Text(app == .gmail
             ? "Allow read-only access to your Gmail inbox through Google."
             : "Allow read-only access to Slack channels, private conversations and direct messages you can see.")
            .font(.subheadline).foregroundStyle(.secondary)
        Button { connect(app) } label: {
            Text("Sign in with \(app == .gmail ? "Google" : "Slack")")
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        .accessibilityIdentifier("eto.signin.\(app.id)")
    }

    private var zapier: some View {
        Section("Zapier") { zapierOptions }
    }

    @ViewBuilder private var zapierOptions: some View {
        let service = EtoConnector.zapier
        if service.signedIn, let server = service.saved {
            management(service, server: server)
            Text("In Zapier, add \(app.name) to your app connections. Then return to R. Eto.")
            Link("Open App Connections", destination: URL(string: "https://zapier.com/app/assets/connections")!)
        } else {
            Text("You can also link \(app.name) through Zapier. Zapier processes your requests and may give R. Eto access to other connected apps and actions, including sending messages.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button("Continue with Zapier") { connect(service) }
        }
        Link("Manage apps and actions in Zapier", destination: URL(string: "https://mcp.zapier.com")!)
    }

    @ViewBuilder private func management(_ service: EtoConnector, server: MCPServerConfig) -> some View {
        Label("Signed in to \(service.name)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        Toggle("Available in chats", isOn: Binding(get: { server.enabled }, set: { enabled in
            guard let current = service.saved, current.enabled != enabled else { return }
            store.toggle(id: current.id)
        }))
        DisclosureGroup("Connection details") {
            Button("Check Available Tools") { tools = server }
        }
        Button("Disconnect \(service.name)", role: .destructive) { disconnect = service }
    }

    private func status(_ phase: MCPOAuthController.SignInPhase) -> LocalizedStringKey {
        switch phase {
        case .discovering, .registeringAgain: "Preparing sign-in…"
        case .waitingForBrowser: "Waiting for sign-in…"
        case .finishing: "Finishing sign-in…"
        }
    }

    private func connect(_ service: EtoConnector) {
        guard phase == nil else { return }
        error = nil
        phase = .discovering
        Task {
            defer { phase = nil }
            do {
                try await service.connect(clientID: directID) { phase = $0 }
            } catch MCPOAuthController.OAuthError.cancelled {
                // Cancelling consent leaves both the server list and existing sign-ins unchanged.
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
