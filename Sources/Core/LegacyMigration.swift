import Foundation

/// One-time copy of settings and memo from the old app name (ResourceHUD, bundle ID local.resourcehud).
/// The old data is left in place.
enum LegacyMigration {
    private static let legacyDomain = "local.resourcehud"
    private static let legacyFolder = "ResourceHUD"

    static func run() {
        guard !Demo.isOn else { return }
        migrateDefaults()
        migrateMemo()
    }

    /// If the new defaults domain is empty and the old one has values, copy them over
    private static func migrateDefaults() {
        guard let current = Bundle.main.bundleIdentifier, current != legacyDomain else { return }
        let d = UserDefaults.standard
        if let existing = d.persistentDomain(forName: current), !existing.isEmpty { return }
        guard let old = d.persistentDomain(forName: legacyDomain), !old.isEmpty else { return }
        d.setPersistentDomain(old, forName: current)
    }

    /// If there is no memo file yet but one exists at the old location, copy it
    private static func migrateMemo() {
        let fm = FileManager.default
        let newURL = MemoStore.fileURL
        guard !fm.fileExists(atPath: newURL.path) else { return }
        let oldURL = newURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(legacyFolder, isDirectory: true)
            .appendingPathComponent(newURL.lastPathComponent)
        guard fm.fileExists(atPath: oldURL.path) else { return }
        try? fm.copyItem(at: oldURL, to: newURL)
    }
}
