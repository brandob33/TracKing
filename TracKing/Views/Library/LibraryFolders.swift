import SwiftUI
import SwiftData

// MARK: - Deleting

/// Library items waiting on the delete confirmation, and how many calendar sessions the plans
/// among them put there.
struct LibraryDeletion {
    var weeks: [WeekTemplate] = []
    var workouts: [WorkoutTemplate] = []
    var routines: [RoutineSeries] = []
    var sessionCount = 0

    var count: Int { weeks.count + workouts.count + routines.count }
    var templateIDs: Set<String> { Set(weeks.map(\.syncID) + workouts.map(\.syncID)) }
    var title: String { count == 1 ? "Delete 1 item?" : "Delete \(count) items?" }

    /// Counts the sessions the plans scheduled, or returns `nil` if there's nothing to delete.
    @MainActor
    static func make(weeks: [WeekTemplate] = [], workouts: [WorkoutTemplate] = [], routines: [RoutineSeries] = [], in context: ModelContext) -> LibraryDeletion? {
        var deletion = LibraryDeletion(weeks: weeks, workouts: workouts, routines: routines)
        guard deletion.count > 0 else { return nil }
        deletion.sessionCount = PlanScheduler.scheduledSessions(from: deletion.templateIDs, in: context).count
        return deletion
    }

    /// Deletes the items, and the sessions their plans scheduled if asked.
    @MainActor
    func perform(removingSessions: Bool, in context: ModelContext) {
        if removingSessions {
            PlanScheduler.removeSessions(from: templateIDs, in: context)
        }
        weeks.forEach(context.delete)
        workouts.forEach(context.delete)
        routines.forEach(context.delete)
    }
}

extension View {
    /// The Library's delete confirmation: when plans are on the calendar, it asks whether to
    /// take their sessions off too. Sessions with logged times always stay.
    func libraryDeleteConfirmation(_ pending: Binding<LibraryDeletion?>, onDeleted: @escaping () -> Void = {}) -> some View {
        modifier(LibraryDeleteConfirmation(pending: pending, onDeleted: onDeleted))
    }
}

private struct LibraryDeleteConfirmation: ViewModifier {
    @Binding var pending: LibraryDeletion?
    let onDeleted: () -> Void
    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content.confirmationDialog(
            pending?.title ?? "Delete?",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible,
            presenting: pending
        ) { deletion in
            if deletion.sessionCount > 0 {
                Button("Delete and Remove \(deletion.sessionCount == 1 ? "1 Session" : "\(deletion.sessionCount) Sessions")", role: .destructive) {
                    finish(deletion, removingSessions: true)
                }
                Button("Delete, Keep Sessions", role: .destructive) {
                    finish(deletion, removingSessions: false)
                }
            } else {
                Button("Delete", role: .destructive) { finish(deletion, removingSessions: false) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { deletion in
            Text(deletion.sessionCount > 0
                ? "These plans are on the calendar. Removing their sessions takes them off the Workout tab for everyone. Sessions with logged times stay, so athletes keep their history. This can't be undone."
                : "This removes them for every coach on your team and can't be undone.")
        }
    }

    private func finish(_ deletion: LibraryDeletion, removingSessions: Bool) {
        deletion.perform(removingSessions: removingSessions, in: modelContext)
        pending = nil
        onDeleted()
    }
}

// MARK: - Folders

/// A folder in the Library, by name.
struct LibraryFolder: Hashable {
    let name: String
}

extension Array where Element == WeekTemplate {
    func inFolder(_ name: String) -> [WeekTemplate] { filter { $0.folder == name } }
}

extension Array where Element == WorkoutTemplate {
    func inFolder(_ name: String) -> [WorkoutTemplate] { filter { $0.folder == name } }
}

/// The Library's folder names, most recently used first.
func libraryFolders(weeks: [WeekTemplate], workouts: [WorkoutTemplate]) -> [String] {
    var latest: [String: Date] = [:]
    for week in weeks where !week.folder.isEmpty {
        latest[week.folder] = Swift.max(latest[week.folder] ?? .distantPast, week.lastScheduled ?? week.createdAt)
    }
    for workout in workouts where !workout.folder.isEmpty {
        latest[workout.folder] = Swift.max(latest[workout.folder] ?? .distantPast, workout.lastScheduled ?? workout.createdAt)
    }
    return latest.sorted { $0.value > $1.value }.map(\.key)
}

/// The long-press menu on a Library plan: move it to a folder, start a new one, or unfile it.
struct MoveToFolderMenu: View {
    let currentFolder: String
    let folders: [String]
    let onMove: (String) -> Void
    let onNewFolder: () -> Void

    var body: some View {
        Menu {
            ForEach(folders.filter { $0 != currentFolder }, id: \.self) { folder in
                Button(folder, systemImage: "folder") { onMove(folder) }
            }
            Button("New Folder…", systemImage: "folder.badge.plus", action: onNewFolder)
            if !currentFolder.isEmpty {
                Divider()
                Button("Remove from Folder", systemImage: "folder.badge.minus") { onMove("") }
            }
        } label: {
            Label("Move to Folder", systemImage: "folder")
        }
    }
}

/// Plans waiting on a name for a new folder.
struct NewFolderRequest: Identifiable {
    let id = UUID()
    var weeks: [WeekTemplate] = []
    var workouts: [WorkoutTemplate] = []
}

extension View {
    /// Asks for a folder name, then files the requested plans in it.
    func newFolderAlert(_ request: Binding<NewFolderRequest?>) -> some View {
        modifier(NewFolderAlert(request: request))
    }
}

private struct NewFolderAlert: ViewModifier {
    @Binding var request: NewFolderRequest?
    @State private var name = ""

    func body(content: Content) -> some View {
        content.alert("New Folder", isPresented: Binding(get: { request != nil }, set: { if !$0 { request = nil } })) {
            TextField("Name, e.g. Fall 2026", text: $name)
            Button("Create") {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                request?.weeks.forEach { $0.folder = trimmed }
                request?.workouts.forEach { $0.folder = trimmed }
                request = nil
                name = ""
            }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) { name = "" }
        } message: {
            Text("Plans you put on the calendar are filed by month automatically. Make your own folders for a season or a block.")
        }
    }
}

// MARK: - One folder

/// The plans in one Library folder, with repeating them a year later, renaming, and unfiling.
struct LibraryFolderView: View {
    let folder: LibraryFolder

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \WeekTemplate.createdAt, order: .reverse) private var allWeeks: [WeekTemplate]
    @Query(sort: \WorkoutTemplate.createdAt, order: .reverse) private var allWorkouts: [WorkoutTemplate]

    @State private var sheet: LibrarySheet?
    @State private var pendingDelete: LibraryDeletion?
    @State private var newFolder: NewFolderRequest?
    @State private var isConfirmingRepeat = false
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var repeatedCount: Int?

    private var weeks: [WeekTemplate] { allWeeks.inFolder(folder.name) }
    private var workouts: [WorkoutTemplate] { allWorkouts.inFolder(folder.name) }
    private var folders: [String] { libraryFolders(weeks: allWeeks, workouts: allWorkouts) }

    /// Plans that have been on the calendar, so they can be repeated.
    private var repeatable: (weeks: [WeekTemplate], workouts: [WorkoutTemplate]) {
        (weeks.filter { $0.lastScheduled != nil }, workouts.filter { $0.lastScheduled != nil })
    }

    var body: some View {
        List {
            if let repeatedCount {
                Section {
                    Label(repeatedCount == 1 ? "1 plan is on the calendar again." : "\(repeatedCount) plans are on the calendar again.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Theme.go)
                }
            }
            if !weeks.isEmpty {
                Section("Week Plans") {
                    ForEach(weeks) { week in
                        planRow(title: week.name, detail: detail(week.plannedDayCount == 1 ? "1 day planned" : "\(week.plannedDayCount) days planned", week.lastScheduled), systemImage: "calendar") {
                            sheet = .week(week)
                        }
                        .contextMenu {
                            MoveToFolderMenu(currentFolder: week.folder, folders: folders, onMove: { week.folder = $0 }) {
                                newFolder = NewFolderRequest(weeks: [week])
                            }
                        }
                    }
                    .onDelete { offsets in
                        pendingDelete = LibraryDeletion.make(weeks: offsets.map { weeks[$0] }, in: modelContext)
                    }
                }
            }
            if !workouts.isEmpty {
                Section("Workouts") {
                    ForEach(workouts) { workout in
                        planRow(title: workout.name, detail: detail(workout.day.units.count == 1 ? "1 unit" : "\(workout.day.units.count) units", workout.lastScheduled), systemImage: "figure.run") {
                            sheet = .workout(workout)
                        }
                        .contextMenu {
                            MoveToFolderMenu(currentFolder: workout.folder, folders: folders, onMove: { workout.folder = $0 }) {
                                newFolder = NewFolderRequest(workouts: [workout])
                            }
                        }
                    }
                    .onDelete { offsets in
                        pendingDelete = LibraryDeletion.make(workouts: offsets.map { workouts[$0] }, in: modelContext)
                    }
                }
            }
        }
        .overlay {
            if weeks.isEmpty && workouts.isEmpty {
                ContentUnavailableView("Empty Folder", systemImage: "folder", description: Text("Long-press a plan in the Library to move it here."))
            }
        }
        .navigationTitle(folder.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Folder", systemImage: "ellipsis.circle") {
                    Button("Repeat 52 Weeks Later…", systemImage: "arrow.clockwise") { isConfirmingRepeat = true }
                        .disabled(repeatable.weeks.isEmpty && repeatable.workouts.isEmpty)
                    Button("Rename Folder…", systemImage: "pencil") {
                        newName = folder.name
                        isRenaming = true
                    }
                    Button("Unfile All", systemImage: "folder.badge.minus") {
                        weeks.forEach { $0.folder = "" }
                        workouts.forEach { $0.folder = "" }
                        dismiss()
                    }
                }
            }
        }
        .confirmationDialog("Repeat this folder 52 weeks later?", isPresented: $isConfirmingRepeat, titleVisibility: .visible) {
            Button("Add to Calendar") {
                let plans = repeatable
                repeatedCount = PlanScheduler.repeatLater(weeks: plans.weeks, workouts: plans.workouts, in: modelContext)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(repeatMessage)
        }
        .alert("Rename Folder", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
            Button("Rename") {
                let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                weeks.forEach { $0.folder = trimmed }
                workouts.forEach { $0.folder = trimmed }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
        .libraryDeleteConfirmation($pendingDelete)
        .newFolderAlert($newFolder)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .week(let week): WeekPlanEditor(template: week)
            case .workout(let workout): WorkoutPlanEditor(template: workout)
            default: EmptyView()
            }
        }
    }

    /// What repeating will do: how many plans, starting when, and what it would replace.
    private var repeatMessage: String {
        let plans = repeatable
        let dates = PlanScheduler.repeatDates(weeks: plans.weeks, workouts: plans.workouts).sorted()
        let count = plans.weeks.count + plans.workouts.count
        guard let first = dates.first else { return "None of these plans has been on the calendar yet." }
        let replaced = PlanScheduler.existingWorkouts(on: dates, in: modelContext).count
        var text = "\(count == 1 ? "1 plan" : "\(count) plans") will go on the calendar starting \(first.formatted(date: .abbreviated, time: .omitted)), on the same weekdays as last time."
        if replaced > 0 {
            text += " This replaces \(replaced == 1 ? "1 session" : "\(replaced) sessions") already on those days."
        }
        return text
    }

    private func detail(_ base: String, _ lastScheduled: Date?) -> String {
        guard let lastScheduled else { return base }
        return "\(base) · Last used \(lastScheduled.formatted(.dateTime.month(.abbreviated).day().year()))"
    }

    private func planRow(title: String, detail: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            LibraryRow(title: title, detail: detail, systemImage: systemImage)
        }
        .tint(.primary)
    }
}
