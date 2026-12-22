import SwiftUI

struct EtoToolReportingChoice: View {
    var onboarding = false
    private let reports = EtoToolReports.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { reports.enabled }, set: { reports.setEnabled($0) })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Share App Diagnostics").font(onboarding ? .headline : .body)
                    if onboarding {
                        Text("Recommended during the beta")
                            .font(.subheadline).foregroundStyle(.tint)
                    }
                }
            }
            .accessibilityIdentifier("eto.diagnostics.share")
            if !onboarding {
                Text("Send Tim Dolan reports about errors, crashes, freezes and missed actions. Eto checks for missed actions on your device. Reports include the issue type, timing and software versions. They exclude messages, recordings, logs and stack traces.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if reports.storageError {
                Text("Couldn’t save the reporting change. Check available storage and try again.")
                    .font(.footnote).foregroundStyle(.red)
            } else if reports.enabled {
                if reports.pendingCount > 0 {
                    Text("Waiting to send: \(reports.pendingCount)")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let date = reports.lastSent {
                    Text("Last sent \(date, style: .relative) ago")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Sharing a report and saving console output are independent choices.
/// Both use the same controls as Settings, including existing opt-outs.
struct EtoDiagnosticsSetup: View {
    @ObservedObject private var logging = LoggingManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            EtoToolReportingChoice(onboarding: true)
                .padding(14)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))

            detail("chart.bar", "What Tim Dolan receives", "Feature, issue type, rough timing, software versions and a random report ID. I keep reports for up to 14 days.")
            detail("lock.shield", "What stays private", "Eto checks for missed actions on this device. Reports exclude chats, recordings, tool results and logs.")

            Divider()
            DisclosureGroup("On-device logging") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Save Detailed Logs", isOn: $logging.isEnabled)
                        .accessibilityIdentifier("eto.diagnostics.local")
                    Text("Save console output on this device for troubleshooting. Logs can contain personal details. Review them before sharing.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.top, 8)
            }
            .frame(minHeight: 44)
            Text("Both are optional. Change them in Settings → Logs.")
                .font(.footnote).foregroundStyle(.secondary)
            NavigationLink("Privacy Policy") { EtoPrivacyView() }
                .frame(minHeight: 44)
        }
        .tint(EtoPalette.accentColor)
    }

    private func detail(_ icon: String, _ title: LocalizedStringKey, _ description: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(.tint)
                .frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(description).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
