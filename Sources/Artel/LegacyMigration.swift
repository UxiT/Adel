import AppKit
import ArtelCore

enum LegacyMigration {
    static func run() {
        guard !AppPaths.isOverridden else { return }
        quitAide()
        LegacyAide.migrateDataDirectory()
        migrateDefaults()
    }

    private static func quitAide() {
        func running() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: LegacyAide.bundleID)
        }
        guard !running().isEmpty else { return }
        running().forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(10)
        while !running().isEmpty && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        guard !running().isEmpty else { return }
        _ = NSApplication.shared
        let alert = NSAlert()
        alert.messageText = "Aide is still running"
        alert.informativeText = "Adel is the new name of Aide. Quit Aide and launch Adel again; agents in your sessions keep running."
        alert.runModal()
        exit(0)
    }

    private static func migrateDefaults() {
        let defaults = UserDefaults.standard
        guard let id = Bundle.main.bundleIdentifier, defaults.persistentDomain(forName: id)?.isEmpty ?? true,
              let old = defaults.persistentDomain(forName: LegacyAide.bundleID), !old.isEmpty else { return }
        defaults.setPersistentDomain(old, forName: id)
    }
}
