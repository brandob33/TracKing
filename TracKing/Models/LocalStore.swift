import Foundation
import Observation
import OSLog
import SwiftData

/// The database on this phone. Signing out or leaving a team switches to a new, empty one
/// rather than deleting everything in the old one: a screen that's still closing can then keep
/// reading what it was showing. Reading an object after it's deleted crashes the app.
@MainActor
@Observable
final class LocalStore {
    static let shared = LocalStore()

    private(set) var container: ModelContainer
    var context: ModelContext { container.mainContext }

    /// Databases replaced since the app opened, kept open for screens that still use them. Their
    /// files are deleted the next time the app opens.
    @ObservationIgnored private var retired: [ModelContainer] = []

    private static let log = Logger(subsystem: "BurnsDev.TracKing", category: "LocalStore")
    /// The file in use. Nothing is saved until the first switch, which means `default.store`,
    /// SwiftData's own name for it.
    private static let nameKey = "LocalStoreName"
    private static let defaultName = "default.store"
    private static let prefix = "team-"

    private init() {
        let name = UserDefaults.standard.string(forKey: Self.nameKey) ?? Self.defaultName
        do {
            container = try Self.open(name)
        } catch {
            fatalError("Couldn't open the database: \(error)")
        }
        Self.deleteFiles(except: name)
    }

    /// Switches to an empty database with the default event groups and this phone's athlete.
    /// - Parameter forgetDeviceAthlete: Start the athlete over too (name, ID, and personal
    ///   records), for signing out or deleting the account. Leaving a team keeps them.
    func startOver(forgetDeviceAthlete: Bool) {
        // Not in an event group until the new team's coach assigns one.
        let athlete = Athlete(eventGroupID: "", isDeviceUser: true)
        let everyone = (try? context.fetch(FetchDescriptor<Athlete>())) ?? []
        if !forgetDeviceAthlete, let old = everyone.first(where: \.isDeviceUser) {
            athlete.name = old.name
            athlete.athleteID = old.athleteID
            athlete.personalRecords = old.personalRecords
        }

        let name = Self.prefix + UUID().uuidString + ".store"
        let new: ModelContainer
        do {
            new = try Self.open(name)
        } catch {
            // Keep going in memory; the next launch opens the new file.
            Self.log.error("Couldn't make a new database: \(error.localizedDescription, privacy: .public)")
            guard let temporary = try? ModelContainer(for: Self.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true)) else { return }
            new = temporary
        }
        EventGroup.defaults().forEach { new.mainContext.insert($0) }
        new.mainContext.insert(athlete)
        try? new.mainContext.save()

        UserDefaults.standard.set(name, forKey: Self.nameKey)
        retired.append(container)
        container = new
    }

    private static let schema = Schema(SampleData.modelTypes)

    private static func open(_ name: String) throws -> ModelContainer {
        // SwiftData makes this folder for its own file, but not for one we name.
        try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        let configuration = name == defaultName
            ? ModelConfiguration(schema: schema)
            : ModelConfiguration(schema: schema, url: .applicationSupportDirectory.appending(path: name))
        let container = try ModelContainer(for: schema, configurations: configuration)
        container.mainContext.autosaveEnabled = true
        return container
    }

    /// Deletes databases that were switched away from, with SQLite's files beside each one.
    private static func deleteFiles(except current: String) {
        let folder = URL.applicationSupportDirectory
        for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [] {
            // e.g. "default.store", "default.store-wal", ".default_SUPPORT"
            let isOurs = file.hasPrefix(prefix) || file.hasPrefix("." + prefix)
                || file.hasPrefix(defaultName) || file == ".default_SUPPORT"
            let stem = String(current.dropLast(".store".count))
            let isCurrent = file.hasPrefix(current) || file == ".\(stem)_SUPPORT"
            if isOurs, !isCurrent {
                try? FileManager.default.removeItem(at: folder.appending(path: file))
            }
        }
    }
}
