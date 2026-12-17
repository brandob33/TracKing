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

// MARK: - Event group filter

/// The Library's event-group filter, shared by the Library and its folders. Empty shows all.
let libraryGroupFilterKey = "library.groupFilter"

extension WorkoutTemplate {
    /// Whether this workout has anything for a group. An empty filter matches everything.
    func matches(groupFilter: String) -> Bool {
        groupFilter.isEmpty || day.simplified().includes(groupID: groupFilter)
    }

    /// e.g. "3 timed sets · Short Sprints, Long Sprints"
    func libraryDetail(groupNames: [String: String]) -> String {
        let simple = day.simplified()
        var parts = [simple.timedSetSummary ?? "No timed reps"]
        let names = simple.groupIDs.map { TrainingGroup.name(for: $0, eventGroupNames: groupNames) }.sorted()
        if !names.isEmpty { parts.append(names.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }
}

extension WeekTemplate {
    /// Whether any day has something for a group. An empty filter matches everything.
    func matches(groupFilter: String) -> Bool {
        groupFilter.isEmpty || days.contains { !$0.isEmpty && $0.simplified().includes(groupID: groupFilter) }
    }
}

/// The toolbar menu that narrows the Library to one event group.
struct LibraryGroupFilterMenu: View {
    @AppStorage(libraryGroupFilterKey) private var groupFilter = ""
    @Query(sort: \EventGroup.order) private var groups: [EventGroup]

    var body: some View {
        Menu {
            Picker("Event Group", selection: $groupFilter) {
                Text("All Groups").tag("")
                ForEach(groups) { group in
                    Text(group.name).tag(group.groupID)
                }
            }
        } label: {
            Label("Filter", systemImage: groupFilter.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
    }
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
    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @AppStorage(libraryGroupFilterKey) private var groupFilter = ""

    @State private var sheet: LibrarySheet?
    @State private var pendingDelete: LibraryDeletion?
    @State private var newFolder: NewFolderRequest?
    @State private var isConfirmingRepeat = false
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var repeatedCount: Int?

    private var weeks: [WeekTemplate] { allWeeks.inFolder(folder.name).filter { $0.matches(groupFilter: groupFilter) } }
    /// Dated workouts in date order, so a month folder reads like a calendar.
    private var workouts: [WorkoutTemplate] {
        allWorkouts.inFolder(folder.name)
            .filter { $0.matches(groupFilter: groupFilter) }
            .sorted { ($0.lastScheduled ?? $0.createdAt) < ($1.lastScheduled ?? $1.createdAt) }
    }
    private var groupNames: [String: String] {
        Dictionary(groups.map { ($0.groupID, $0.name) }, uniquingKeysWith: { first, _ in first })
    }
    private var folders: [String] { libraryFolders(weeks: allWeeks, workouts: allWorkouts) }

    /// Plans that have been on the calendar, so they can be repeated.
    private var repeatable: (weeks: [WeekTemplate], workouts: [WorkoutTemplate]) {
        (weeks.filter { $0.lastScheduled != nil }, workouts.filter { $0.lastScheduled != nil })
    }

    var body: some View {
        List { Group {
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
                            Button("Use for Another Week…", systemImage: "calendar.badge.plus") {
                                sheet = .scheduleWeek(week)
                            }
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
                        planRow(title: workout.name, detail: workout.libraryDetail(groupNames: groupNames), systemImage: "figure.run") {
                            sheet = .workout(workout)
                        }
                        .contextMenu {
                            Button("Use on Another Day…", systemImage: "calendar.badge.plus") {
                                sheet = .scheduleWorkout(workout)
                            }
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
        .listRowBackground(Theme.card)
        }
        .themedList()
        .overlay {
            if weeks.isEmpty && workouts.isEmpty {
                if groupFilter.isEmpty {
                    ContentUnavailableView("Empty Folder", systemImage: "folder", description: Text("Long-press a plan in the Library to move it here."))
                } else {
                    ContentUnavailableView("Nothing for This Group", systemImage: "line.3.horizontal.decrease.circle", description: Text("Change the filter to see every group's plans."))
                }
            }
        }
        .navigationTitle(folder.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                LibraryGroupFilterMenu()
            }
            ToolbarItem(placement: .primaryAction) {
                Menu("Folder", systemImage: "ellipsis.circle") {
                    Button("Schedule Folder…", systemImage: "calendar.badge.plus") { isConfirmingRepeat = true }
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
        .sheet(isPresented: $isConfirmingRepeat) {
            FolderScheduleSheet(weeks: repeatable.weeks, workouts: repeatable.workouts) { count in
                repeatedCount = count
            }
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
            case .scheduleWeek(let week): WeekPlanEditor(template: week, schedulesOnSave: true)
            case .scheduleWorkout(let workout): WorkoutPlanEditor(template: workout, schedulesOnSave: true)
            default: EmptyView()
            }
        }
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

/// Puts a whole folder back on the calendar starting the week the coach picks (52 weeks after it
/// was first used, by default). Every plan keeps its place relative to the first, on the same
/// weekdays. To change a plan first, use "Use on Another Day" on it instead.
private struct FolderScheduleSheet: View {
    let weeks: [WeekTemplate]
    let workouts: [WorkoutTemplate]
    let onScheduled: (Int) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date

    private let calendar = Calendar.current
    /// The Monday of the earliest plan, as it was last used.
    private let firstMonday: Date?

    init(weeks: [WeekTemplate], workouts: [WorkoutTemplate], onScheduled: @escaping (Int) -> Void) {
        self.weeks = weeks
        self.workouts = workouts
        self.onScheduled = onScheduled
        let earliest = (weeks.compactMap(\.lastScheduled) + workouts.compactMap(\.lastScheduled)).min()
        let monday = earliest.map { Calendar.current.monday(onOrBefore: $0) }
        firstMonday = monday
        _start = State(initialValue: PlanScheduler.suggestedDate(after: monday) ?? .now)
    }

    /// Whole weeks from where the folder was to where it's going.
    private var shift: Int {
        guard let firstMonday else { return 0 }
        let target = calendar.monday(onOrBefore: start)
        return calendar.dateComponents([.weekOfYear], from: firstMonday, to: target).weekOfYear ?? 0
    }

    var body: some View {
        let dates = PlanScheduler.repeatDates(weeks: weeks, workouts: workouts, byWeeks: shift).sorted()
        let replacing = PlanScheduler.existingWorkouts(on: dates, in: modelContext).count
        let count = weeks.count + workouts.count

        NavigationStack {
            Form { Group {
                Section {
                    DatePicker("First week", selection: $start, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                } footer: {
                    if let first = dates.first, let last = dates.last {
                        Text("\(count == 1 ? "1 plan goes" : "\(count) plans go") on the calendar \(first.formatted(.dateTime.month(.abbreviated).day().year())) to \(last.formatted(.dateTime.month(.abbreviated).day().year())), on the same weekdays and spacing as last time.")
                    } else {
                        Text("None of these plans has been on the calendar yet. Use Schedule on each one.")
                    }
                }
                if replacing > 0 {
                    Section {
                        Label(replacing == 1 ? "Replaces 1 session already on those days." : "Replaces \(replacing) sessions already on those days.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.rest)
                    }
                }
                Section {
                    Text("To change a workout or move a day first, close this and long-press the plan, then choose “Use on Another Day” or “Use for Another Week”.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Schedule Folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Schedule") {
                        onScheduled(PlanScheduler.repeatLater(weeks: weeks, workouts: workouts, byWeeks: shift, in: modelContext))
                        dismiss()
                    }
                    .disabled(dates.isEmpty)
                }
            }
        }
    }
}
