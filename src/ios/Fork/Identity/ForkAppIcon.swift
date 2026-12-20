//
//  ForkAppIcon.swift
//  Fork - the home-screen icon is always the fork's own.
//
//  Fork/Resources/AppIcon.icon replaces upstream's primary icon by sharing its
//  name (FORK-NOTICE.md). Upstream's alternate icons (Light, Dark and Legacy,
//  in Resources/AlternateIcons and Info.plist's CFBundleAlternateIcons) are
//  upstream's artwork, so the fork offers none of them:
//
//   - the [fork-app-icon] hook in AppearanceSettingsView hides the App Icon
//     section;
//   - the [fork-app-icon] hook in MinisApp's scenePhase → .active puts the
//     fork's icon back when an earlier build left an alternate chosen. iOS
//     shows its own "You have changed the icon" alert, once.
//
//  Every build: this is the fork's identity, not a family-build protection.
//  Upstream's icon files and Info.plist entries stay, so merges don't conflict.
//

import UIKit

enum ForkAppIcon {
    /// Whether Settings › Appearance offers upstream's alternate icons.
    static let offersAlternateIcons = false

    /// The picker's stored choice (also minis-config's `appearance.appIcon`);
    /// 0 is "Automatic", the primary icon.
    static let modeDefaultsKey = "appIconMode"

    /// [fork-app-icon] Back to the fork's primary icon if an alternate is set.
    /// iOS only changes the icon while the app is active.
    @MainActor
    static func restoreForkIcon(defaults: UserDefaults = .standard) {
        guard !offersAlternateIcons else { return }
        if defaults.integer(forKey: modeDefaultsKey) != 0 {
            defaults.removeObject(forKey: modeDefaultsKey)
        }
        let app = UIApplication.shared
        guard app.supportsAlternateIcons, let previous = app.alternateIconName else { return }
        let logger = AppLogger(category: "ForkAppIcon")
        app.setAlternateIconName(nil) { error in
            if let error {
                logger.warning("could not restore the fork's icon over \(previous): \(error.localizedDescription)")
            } else {
                logger.info("restored the fork's icon over \(previous)")
            }
        }
    }
}
