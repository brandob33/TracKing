import SwiftUI
import SwiftData

/// The coach's Library tab: saved week plans, single-day workouts, and warm-ups and other
/// routines. Build them by hand or import them from a PDF, then add them to the calendar.
struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AuthModel.self) private var auth
    @Query(sort: \WeekTemplate.createdAt, order: .reverse) private var weeks: [WeekTemplate]
    @Query(sort: \WorkoutTemplate.createdAt, order: .reverse) private var workouts: [WorkoutTemplate]
    @Query(sort: \RoutineSeries.name) private var routines: [RoutineSeries]
    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @AppStorage(libraryGroupFilterKey) private var groupFilter = ""

    @State private var sheet: LibrarySheet?
    @State private var isConfirmingDelete = false
    /// Edit mode: pick several items, then delete them together.
    @State private var editMode = EditMode.inactive
    @State private var selection = Set<PersistentIdentifier>()
    /// What's waiting on the delete confirmation, from a swipe, Edit, or Delete Library.
    @State private var pendingDelete: LibraryDeletion?
    @State private var newFolder: NewFolderRequest?

    /// Plans not in a folder; filed ones are inside their folder.
    private var unfiledWeeks: [WeekTemplate] { weeks.inFolder("").filter { $0.matches(groupFilter: groupFilter) } }
    private var unfiledWorkouts: [WorkoutTemplate] { workouts.inFolder("").filter { $0.matches(groupFilter: groupFilter) } }
    private var groupNames: [String: String] {
        Dictionary(groups.map { ($0.groupID, $0.name) }, uniquingKeysWith: { first, _ in first })
    }
    private var folders: [String] { libraryFolders(weeks: weeks, workouts: workouts) }

    var body: some View {
        NavigationStack {
            List(selection: $selection) { Group {
                if !folders.isEmpty {
                    Section {
                        ForEach(folders, id: \.self) { name in
                            let count = weeks.inFolder(name).filter { $0.matches(groupFilter: groupFilter) }.count
                                + workouts.inFolder(name).filter { $0.matches(groupFilter: groupFilter) }.count
                            NavigationLink(value: LibraryFolder(name: name)) {
                                LibraryRow(title: name, detail: count == 1 ? "1 plan" : "\(count) plans", systemImage: "folder.fill", showsChevron: false)
                            }
                        }
                    } header: {
                        Text("Folders")
                    } footer: {
                        Text("Every workout you save is filed by its date's month, named for the date and the workout. Open a folder to use it again.")
                    }
                }

                Section {
                    ForEach(unfiledWeeks) { week in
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
                        .contextMenu {
                            Button("Use for Another Week…", systemImage: "calendar.badge.plus") {
                                sheet = .scheduleWeek(week)
                            }
                            MoveToFolderMenu(currentFolder: week.folder, folders: folders, onMove: { week.folder = $0 }) {
                                newFolder = NewFolderRequest(weeks: [week])
                            }
                        }
                    }
                    .onDelete { offsets in confirmDelete(weeks: offsets.map { unfiledWeeks[$0] }) }
                } header: {
                    Text("Week Plans")
                } footer: {
                    if unfiledWeeks.isEmpty {
                        Text("A week plan fills Monday through Sunday. Leave any day empty for rest.")
                    }
                }

                Section {
                    ForEach(unfiledWorkouts) { workout in
                        Button {
                            sheet = .workout(workout)
                        } label: {
                            LibraryRow(
                                title: workout.name,
                                detail: workout.libraryDetail(groupNames: groupNames),
                                systemImage: "figure.run"
                            )
                        }
                        .tint(.primary)
                        .tag(workout.persistentModelID)
                        .contextMenu {
                            Button("Use on Another Day…", systemImage: "calendar.badge.plus") {
                                sheet = .scheduleWorkout(workout)
                            }
                            MoveToFolderMenu(currentFolder: workout.folder, folders: folders, onMove: { workout.folder = $0 }) {
                                newFolder = NewFolderRequest(workouts: [workout])
                            }
                        }
                    }
                    .onDelete { offsets in confirmDelete(workouts: offsets.map { unfiledWorkouts[$0] }) }
                } header: {
                    Text("Workouts")
                } footer: {
                    if unfiledWorkouts.isEmpty {
                        Text("A single day: warm-up, timed reps, and cool-down, on the date you pick.")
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
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Library")
            .navigationDestination(for: LibraryFolder.self) { folder in
                LibraryFolderView(folder: folder)
            }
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
                        Button(selection.count == allIDs.count ? "Deselect All" : "Select All") {
                            selection = selection.count == allIDs.count ? [] : allIDs
                        }
                        Spacer()
                        Menu("Move", systemImage: "folder") {
                            ForEach(folders, id: \.self) { folder in
                                Button(folder, systemImage: "folder") {
                                    selectedPlans.weeks.forEach { $0.folder = folder }
                                    selectedPlans.workouts.forEach { $0.folder = folder }
                                    editMode = .inactive
                                }
                            }
                            Button("New Folder…", systemImage: "folder.badge.plus") {
                                newFolder = NewFolderRequest(weeks: selectedPlans.weeks, workouts: selectedPlans.workouts)
                                editMode = .inactive
                            }
                        }
                        .disabled(selectedPlans.weeks.isEmpty && selectedPlans.workouts.isEmpty)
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
                    LibraryGroupFilterMenu()
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu("Add", systemImage: "plus") {
                        Button("New Week Plan", systemImage: "calendar") { sheet = .newWeek }
                        Button("New Workout", systemImage: "figure.run") { sheet = .newWorkout }
                        Button("New Warm-up or Cool-down", systemImage: "figure.cooldown") { sheet = .newRoutine }
                        Divider()
                        Button("Import from PDF", systemImage: "doc.viewfinder") { sheet = .importPDF }
                        if itemCount > 0 {
                            Divider()
                            Button("Delete Library…", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                        }
                    }
                }
            }
            .libraryDeleteConfirmation($pendingDelete) {
                selection = []
                editMode = .inactive
            }
            .newFolderAlert($newFolder)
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
                case .importPDF:
                    // AI plan uploads are part of the Team plan.
                    if auth.isOnTeamPlan {
                        PlanImportView()
                    } else {
                        NavigationStack {
                            TeamPlanPrompt(message: "Uploading your PDF plans is part of the Team plan.")
                                .navigationTitle("Import from PDF")
                                .navigationBarTitleDisplayMode(.inline)
                        }
                        .presentationDetents([.medium])
                    }
                case .scheduleWeek(let week): WeekPlanEditor(template: week, schedulesOnSave: true)
                case .scheduleWorkout(let workout): WorkoutPlanEditor(template: workout, schedulesOnSave: true)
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

    /// Every item shown at the top level (not inside a folder), for Select All.
    fileprivate var allIDs: Set<PersistentIdentifier> {
        Set(unfiledWeeks.map(\.persistentModelID) + unfiledWorkouts.map(\.persistentModelID) + routines.map(\.persistentModelID))
    }

    /// The week plans and workouts picked in edit mode (routines don't go in folders).
    fileprivate var selectedPlans: (weeks: [WeekTemplate], workouts: [WorkoutTemplate]) {
        (weeks.filter { selection.contains($0.persistentModelID) }, workouts.filter { selection.contains($0.persistentModelID) })
    }

    /// Asks before deleting, counting the sessions scheduled from any plans being deleted.
    fileprivate func confirmDelete(weeks: [WeekTemplate] = [], workouts: [WorkoutTemplate] = [], routines: [RoutineSeries] = []) {
        pendingDelete = LibraryDeletion.make(weeks: weeks, workouts: workouts, routines: routines, in: modelContext)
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
    /// Edit a plan, then put it back on the calendar.
    case scheduleWeek(WeekTemplate)
    case scheduleWorkout(WorkoutTemplate)

    var id: String {
        switch self {
        case .newWeek: "newWeek"
        case .week(let week): "week-\(week.persistentModelID.hashValue)"
        case .newWorkout: "newWorkout"
        case .workout(let workout): "workout-\(workout.persistentModelID.hashValue)"
        case .newRoutine: "newRoutine"
        case .routine(let routine): "routine-\(routine.persistentModelID.hashValue)"
        case .importPDF: "import"
        case .scheduleWeek(let week): "schedule-week-\(week.persistentModelID.hashValue)"
        case .scheduleWorkout(let workout): "schedule-workout-\(workout.persistentModelID.hashValue)"
        }
    }
}

struct LibraryRow: View {
    let title: String
    let detail: String
    let systemImage: String
    /// Off inside a NavigationLink, which draws its own chevron.
    var showsChevron = true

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
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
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
        .environment(AuthModel())
}
