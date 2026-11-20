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

    var body: some View {
        NavigationStack {
            List {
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
                    }
                    .onDelete { offsets in offsets.forEach { modelContext.delete(weeks[$0]) } }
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
                    }
                    .onDelete { offsets in offsets.forEach { modelContext.delete(workouts[$0]) } }
                } header: {
                    Text("Workouts")
                } footer: {
                    if workouts.isEmpty {
                        Text("A single day you can put on any date.")
                    }
                }

                Section {
                    ForEach(routines) { routine in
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
                    }
                    .onDelete { offsets in offsets.forEach { modelContext.delete(routines[$0]) } }
                } header: {
                    Text("Warm-ups & Routines")
                } footer: {
                    Text("Warm-ups, cool-downs, and drill series. Add them to any day's units.")
                }
            }
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu("Add", systemImage: "plus") {
                        Button("New Week Plan", systemImage: "calendar") { sheet = .newWeek }
                        Button("New Workout", systemImage: "figure.run") { sheet = .newWorkout }
                        Button("New Warm-up", systemImage: "flame") { sheet = .newRoutine }
                        Divider()
                        Button("Import from PDF", systemImage: "doc.viewfinder") { sheet = .importPDF }
                    }
                }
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

    /// The kinds a Library routine can be.
    static let routineKinds: [UnitKind] = [.warmUp, .coolDown, .drills, .mobility, .rehab]
}

#Preview {
    LibraryView()
        .modelContainer(SampleData.previewContainer)
}
