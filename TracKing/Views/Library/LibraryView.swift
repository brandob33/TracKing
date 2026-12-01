import SwiftUI
import SwiftData

/// The coach's Library tab: saved week plans, single-day workouts, and warm-ups and other
/// routines. Build them by hand or import them from a PDF, then add them to the calendar.
struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \WeekTemplate.createdAt, order: .reverse) private var weeks: [WeekTemplate]
    @Query(sort: \WorkoutTemplate.createdAt, order: .reverse) private var workouts: [WorkoutTemplate]
    @Query(sort: \RoutineSeries.name) private var routines: [RoutineSeries]

    @State private var sheet: LibrarySheet?
    @State private var isConfirmingDelete = false
    /// Edit mode: pick several items, then delete them together.
    @State private var editMode = EditMode.inactive
    @State private var selection = Set<PersistentIdentifier>()
    /// What's waiting on the delete confirmation, from a swipe, Edit, or Delete Library.
    @State private var pendingDelete: PendingDelete?

    var body: some View {
        NavigationStack {
            List(selection: $selection) {
                Section {
                    ForEach(weeks) { week in
                        Button {
                            sheet = .week(week)
                        } label: {
                            LibraryRow(
                                title: week.name,
                                detail: week.plannedDayCount == 1 ? "1 day planned" : "\(week.plannedDayCount) days planned",
                                systemImage: "calendar"
                            )
                        }
                        .tint(.primary)
                        .tag(week.persistentModelID)
                    }
                    .onDelete { offsets in confirmDelete(weeks: offsets.map { weeks[$0] }) }
                } header: {
                    Text("Week Plans")
                } footer: {
                    if weeks.isEmpty {
                        Text("A week plan fills Monday through Sunday. Leave any day empty for rest.")
                    }
                }

                Section {
                    ForEach(workouts) { workout in
                        Button {
                            sheet = .workout(workout)
                        } label: {
                            LibraryRow(
                                title: workout.name,
                                detail: workout.day.units.count == 1 ? "1 unit" : "\(workout.day.units.count) units",
                                systemImage: "figure.run"
                            )
                        }
                        .tint(.primary)
                        .tag(workout.persistentModelID)
                    }
                    .onDelete { offsets in confirmDelete(workouts: offsets.map { workouts[$0] }) }
                } header: {
                    Text("Workouts")
                } footer: {
                    if workouts.isEmpty {
                        Text("A single day you can put on any date.")
                    }
                }

                if routines.isEmpty {
                    Section {
                    } header: {
                        Text("Warm-ups & Routines")
                    } footer: {
                        Text("Warm-ups, mobility, drills, and cool-downs, each in its own section. Import your warm-up booklet, or add them one at a time.")
                    }
                }

                // One section per kind of routine, in the order a practice runs.
                ForEach(routineGroups, id: \.kind) { group in
                    Section {
                        ForEach(group.routines) { routine in
                            Button {
                                sheet = .routine(routine)
                            } label: {
                                LibraryRow(
                                    title: routine.name,
                                    detail: routine.drills.count == 1 ? "1 drill" : "\(routine.drills.count) drills",
                                    systemImage: routine.kind.systemImage
                                )
                            }
                            .tint(.primary)
                            .tag(routine.persistentModelID)
                            .contextMenu {
                                Picker(selection: kindBinding(for: routine)) {
                                    ForEach(UnitKind.routineKinds, id: \.self) { kind in
                                        Label(kind.pluralTitle, systemImage: kind.systemImage).tag(kind)
                                    }
                                } label: {
                                    Label("Move To", systemImage: "folder")
                                }
                                .pickerStyle(.menu)
                            }
                        }
                        .onDelete { offsets in offsets.forEach { modelContext.delete(group.routines[$0]) } }
                    } header: {
                        Label(group.kind.pluralTitle, systemImage: group.kind.systemImage)
                    }
                }
            }
            .navigationTitle("Library")
            .environment(\.editMode, $editMode)
            .onChange(of: editMode.isEditing) { if !editMode.isEditing { selection = [] } }
            .toolbar {
                if itemCount > 0 {
                    ToolbarItem(placement: .topBarLeading) {
                        EditButton()
                    }
                }
                if editMode.isEditing {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button(selection.count == itemCount ? "Deselect All" : "Select All") {
                            selection = selection.count == itemCount ? [] : allIDs
                        }
                        Spacer()
                        Button("Delete \(selection.count)", role: .destructive) {
                            confirmDelete(
                                weeks: weeks.filter { selection.contains($0.persistentModelID) },
                                workouts: workouts.filter { selection.contains($0.persistentModelID) },
                                routines: routines.filter { selection.contains($0.persistentModelID) }
                            )
                        }
                        .disabled(selection.isEmpty)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu("Add", systemImage: "plus") {
                        Button("New Week Plan", systemImage: "calendar") { sheet = .newWeek }
                        Button("New Workout", systemImage: "figure.run") { sheet = .newWorkout }
                        Button("New Routine", systemImage: "flame") { sheet = .newRoutine }
                        Divider()
                        Button("Import from PDF", systemImage: "doc.viewfinder") { sheet = .importPDF }
                        if itemCount > 0 {
                            Divider()
                            Button("Delete Library…", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                        }
                    }
                }
            }
            .confirmationDialog(
                pendingDelete?.title ?? "Delete?",
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { pending in
                if pending.sessionCount > 0 {
                    Button("Delete and Remove \(pending.sessionCount == 1 ? "1 Session" : "\(pending.sessionCount) Sessions")", role: .destructive) {
                        delete(pending, removingSessions: true)
                    }
                    Button("Delete, Keep Sessions", role: .destructive) {
                        delete(pending, removingSessions: false)
                    }
                } else {
                    Button("Delete", role: .destructive) { delete(pending, removingSessions: false) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { pending in
                Text(pending.sessionCount > 0
                    ? "These plans are on the calendar. Removing their sessions takes them off the Workout tab for everyone. Sessions with logged times stay, so athletes keep their history. This can't be undone."
                    : "This removes them for every coach on your team and can't be undone.")
            }
            .confirmationDialog("Delete from the Library?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                if !routines.isEmpty {
                    Button("Delete All Routines (\(routines.count))", role: .destructive) {
                        routines.forEach(modelContext.delete)
                    }
                }
                Button("Delete Everything (\(itemCount))…", role: .destructive) {
                    // Asks next whether to take the plans' sessions off the calendar too, once
                    // this dialog has closed.
                    Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        confirmDelete(weeks: weeks, workouts: workouts, routines: routines)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes them for every coach on your team and can't be undone.")
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .newWeek: WeekPlanEditor(template: nil)
                case .week(let week): WeekPlanEditor(template: week)
                case .newWorkout: WorkoutPlanEditor(template: nil)
                case .workout(let workout): WorkoutPlanEditor(template: workout)
                case .newRoutine: RoutineEditor(routine: nil)
                case .routine(let routine): RoutineEditor(routine: routine)
                case .importPDF: PlanImportView()
                }
            }
        }
    }
}

extension LibraryView {
    /// Saved routines grouped by kind, warm-ups first. Kinds with nothing saved are left out.
    fileprivate var routineGroups: [(kind: UnitKind, routines: [RoutineSeries])] {
        let byKind = Dictionary(grouping: routines, by: \.kind)
        let order = UnitKind.routineKinds + UnitKind.allCases.filter { !UnitKind.routineKinds.contains($0) }
        return order.compactMap { kind in byKind[kind].map { (kind, $0) } }
    }

    /// Every item's ID, for Select All.
    fileprivate var allIDs: Set<PersistentIdentifier> {
        Set(weeks.map(\.persistentModelID) + workouts.map(\.persistentModelID) + routines.map(\.persistentModelID))
    }

    /// Items to delete, and how many calendar sessions the plans among them put there.
    fileprivate struct PendingDelete {
        var weeks: [WeekTemplate] = []
        var workouts: [WorkoutTemplate] = []
        var routines: [RoutineSeries] = []
        var sessionCount = 0

        var count: Int { weeks.count + workouts.count + routines.count }
        var templateIDs: Set<String> { Set(weeks.map(\.syncID) + workouts.map(\.syncID)) }
        var title: String { count == 1 ? "Delete 1 item?" : "Delete \(count) items?" }
    }

    /// Asks before deleting, counting the sessions scheduled from any plans being deleted.
    fileprivate func confirmDelete(weeks: [WeekTemplate] = [], workouts: [WorkoutTemplate] = [], routines: [RoutineSeries] = []) {
        var pending = PendingDelete(weeks: weeks, workouts: workouts, routines: routines)
        guard pending.count > 0 else { return }
        pending.sessionCount = PlanScheduler.scheduledSessions(from: pending.templateIDs, in: modelContext).count
        pendingDelete = pending
    }

    /// Deletes the items, and the sessions their plans scheduled if asked, then leaves edit mode.
    fileprivate func delete(_ pending: PendingDelete, removingSessions: Bool) {
        if removingSessions {
            PlanScheduler.removeSessions(from: pending.templateIDs, in: modelContext)
        }
        pending.weeks.forEach(modelContext.delete)
        pending.workouts.forEach(modelContext.delete)
        pending.routines.forEach(modelContext.delete)
        pendingDelete = nil
        selection = []
        editMode = .inactive
    }

    /// Everything saved in the Library: week plans, workouts, and routines.
    fileprivate var itemCount: Int { weeks.count + workouts.count + routines.count }

    /// Changes a routine's kind from its long-press menu, which moves it to that section.
    fileprivate func kindBinding(for routine: RoutineSeries) -> Binding<UnitKind> {
        Binding(get: { routine.kind }, set: { routine.kind = $0 })
    }
}

/// Which Library sheet is open.
enum LibrarySheet: Identifiable {
    case newWeek
    case week(WeekTemplate)
    case newWorkout
    case workout(WorkoutTemplate)
    case newRoutine
    case routine(RoutineSeries)
    case importPDF

    var id: String {
        switch self {
        case .newWeek: "newWeek"
        case .week(let week): "week-\(week.persistentModelID.hashValue)"
        case .newWorkout: "newWorkout"
        case .workout(let workout): "workout-\(workout.persistentModelID.hashValue)"
        case .newRoutine: "newRoutine"
        case .routine(let routine): "routine-\(routine.persistentModelID.hashValue)"
        case .importPDF: "import"
        }
    }
}

private struct LibraryRow: View {
    let title: String
    let detail: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.isEmpty ? "Untitled" : title)
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
    }
}

extension UnitKind {
    var title: String {
        switch self {
        case .warmUp: "Warm Up"
        case .running: "Running"
        case .mobility: "Mobility"
        case .drills: "Drills"
        case .plyometrics: "Plyometrics"
        case .strength: "Lift Weights"
        case .coolDown: "Cool Down"
        case .rehab: "Rehab"
        case .recovery: "Recovery"
        case .lifestyle: "Nutrition & Sleep"
        case .activeRest: "Active Rest"
        }
    }

    /// A Library section's name, e.g. "Warm-ups" or "Mobility".
    var pluralTitle: String {
        switch self {
        case .warmUp: "Warm-ups"
        case .coolDown: "Cool-downs"
        case .drills: "Drills"
        case .strength: "Lifting"
        case .lifestyle: "Nutrition & Sleep"
        default: title
        }
    }

    /// The kinds a Library routine can be, in the order a practice runs.
    static let routineKinds: [UnitKind] = [.warmUp, .mobility, .drills, .plyometrics, .coolDown, .rehab, .recovery]
}

#Preview {
    LibraryView()
        .modelContainer(SampleData.previewContainer)
}
