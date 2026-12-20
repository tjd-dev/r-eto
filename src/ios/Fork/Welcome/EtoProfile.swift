import Foundation

/// Empty name fields use the placeholder. Unedited fields leave a profile
/// restored or synced during setup alone.
struct EtoProfile: Equatable {
    var name: String
    var style: String

    init(_ metadata: SoulMetadata) {
        name = metadata.name == SoulMetadata.default.name ? "" : metadata.name
        style = metadata.style
    }

    var displayName: String {
        let value = Self.line(name)
        return value.isEmpty ? SoulMetadata.default.name : value
    }

    func applyChanges(from initial: Self, to file: inout SoulFile) {
        if name != initial.name { file.metadata.name = displayName }
        if style != initial.style { file.metadata.style = Self.line(style) }
    }

    // Profile metadata lives in single-line frontmatter.
    private static func line(_ value: String) -> String {
        value.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
}
