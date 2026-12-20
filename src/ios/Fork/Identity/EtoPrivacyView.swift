import SwiftUI

/// Available offline, including before the user chooses a provider.
struct EtoPrivacyView: View {
    var body: some View {
        List {
            Section("Your data") {
                Text("R. Eto stores your conversations, files, and preferences on your device. If you enable iCloud sync or backup, the data you choose is also stored in your iCloud account.")
                Text("You can change what syncs in Settings → iCloud Sync. Manage backups separately in Backup & Restore. Turning off sync does not delete existing copies.")
            }
            Section("AI providers and connected apps") {
                Text("To answer a request, your AI provider may receive messages, conversation history, attachments, and relevant details from tools you use. Connected services such as Gmail or Slack may receive information needed to perform a task. Each service handles that information under its own privacy policy.")
                Text("Manage connections in Settings → Connected Apps. You can revoke access to your calendar, contacts, photos, location, and other device data in iOS Settings → Privacy & Security.")
            }
            #if ETO_FRIENDS
            Section("Claude Sonnet 5") {
                Text("If you choose Claude during setup, R. Eto sends requests directly to Anthropic. They can include your messages, conversation history, attachments, tool results and background tasks.")
                Text("Apple App Attest verifies this installation. Anthropic issues a temporary credential stored on this device. Tim Dolan pays for beta usage. You can turn Claude off in Settings → Personalize Eto & Manage Access.")
            }
            #endif
            Section {
                Link("Full Privacy Policy", destination: ForkIdentity.privacyURL)
            }
            Section("Feedback") {
                Text("Feedback goes to Tim Dolan. The email draft includes your app version, system version, and device model. You can edit it before sending. Only include details you want to share.")
            }
            Section("Contact") {
                Text("For privacy questions or requests about information you have sent me, contact me directly.")
                if let url = URL(string: "mailto:\(ForkIdentity.supportEmail)") {
                    Link(destination: url) {
                        Label(ForkIdentity.supportEmail, systemImage: "envelope")
                    }
                }
            }
        }
        .navigationTitle("Privacy Policy")
        .navigationBarTitleDisplayMode(.inline)
    }
}
