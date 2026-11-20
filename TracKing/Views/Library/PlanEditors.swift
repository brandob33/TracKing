import SwiftUI
import SwiftData

// MARK: - Week

/// Builds or edits a week plan: name, phase and focus, and each day Monday through Sunday.
/// Edits stay in a draft until Save, so Cancel throws them away.
struct WeekPlanEditor: View {
    /// The saved week being edited, or `nil` for a new one.
    let template: WeekTemplate?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var phase: String
    @State private var focus: String
    @State private var notes: String
    @State private var days: [PlannedDay]
    @State private var isScheduling = false

    init(template: WeekTemplate?, imported: (name: String, days: [PlannedDay])? = nil) {
        self.template = template
        _name = State(initialValue: imported?.name ?? template?.name ?? "")
        _phase = State(initialValue: template?.phase ?? "")
        _focus = State(initialValue: template?.focus ?? "")
        _notes = State(initialValue: template?.notes ?? "")
        _days = State(initialValue: imported?.days ?? template?.days ?? Array(repeating: PlannedDay(), count: 7))
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. General Prep Week 8", text: $name)
                    TextField("Phase, e.g. General Prep", text: $phase)
                    TextField("Focus, e.g. Deload", text: $focus)
                    TextField("Notes, e.g. Sundays: Rest", text: $notes, axis: .vertical)
                        .lineLimit(1...4)
                }

                Section {
                    ForEach(days.indices, id: \.self) { index in
                        NavigationLink {
                            DayPlanEditor(day: $days[index], heading: Calendar.weekdayNames[index])
                        } label: {
                            LabeledContent(Calendar.weekdayNames[index]) {
                                Text(dayStatus(days[index]))
                                    .foregroundStyle(days[index].isEmpty ? .tertiary : .secondary)
                            }
                        }
                    }
                } header: {
                    Text("Days")
                } footer: {
                    Text("Leave a day empty for rest. You don't have to fill in the whole week.")
                }

                Section {
                    Button("Add to Calendar", systemImage: "calendar.badge.plus") {
                        isScheduling = true
                    }
                    .disabled(days.allSatisfy(\.isEmpty))
                }
            }
            .navigationTitle(template == nil ? "New Week Plan" : "Week Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save()
                        dismiss()
                    }
                    .disabled(trimmedName.isEmpty)
                }
            }
            .sheet(isPresented: $isScheduling) {
                ScheduleSheet(kind: .week, plannedDates: { monday in
                    PlanScheduler.plannedDates(for: days, weekOf: monday)
                }) { monday in
                    PlanScheduler.schedule(days: days, phase: phase, focus: focus, notes: notes, weekOf: monday, in: modelContext)
                }
            }
        }
    }

    private func dayStatus(_ day: PlannedDay) -> String {
        if day.isEmpty { return "Rest" }
        if !day.title.isEmpty { return day.title }
        return day.units.count == 1 ? "1 unit" : "\(day.units.count) units"
    }

    private func save() {
        if let template {
            template.name = trimmedName
            template.phase = phase
            template.focus = focus
            template.notes = notes
            template.days = days
        } else {
            modelContext.insert(WeekTemplate(name: trimmedName, days: days, phase: phase, focus: focus, notes: notes))
        }
    }
}

// MARK: - Workout

/// Builds or edits a single-day workout. Its title is its name in the Library.
struct WorkoutPlanEditor: View {
    let template: WorkoutTemplate?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var day: PlannedDay
    @State private var isScheduling = false

    init(template: WorkoutTemplate?, imported: PlannedDay? = nil) {
        self.template = template
        _day = State(initialValue: imported ?? template?.day ?? PlannedDay())
    }

    private var trimmedTitle: String {
        day.title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            DayPlanEditor(day: $day, heading: template == nil ? "New Workout" : "Workout")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            save()
                            dismiss()
                        }
                        .disabled(trimmedTitle.isEmpty)
                    }
                    ToolbarItem(placement: .bottomBar) {
                        Button("Add to Calendar", systemImage: "calendar.badge.plus") {
                            isScheduling = true
                        }
                        .disabled(day.isEmpty)
                    }
                }
                .sheet(isPresented: $isScheduling) {
                    ScheduleSheet(kind: .day, plannedDates: { [$0] }) { date in
                        PlanScheduler.schedule(day, on: date, in: modelContext)
                    }
                }
        }
    }

    private func save() {
        if let template {
            template.name = trimmedTitle
            template.day = day
        } else {
            modelContext.insert(WorkoutTemplate(name: trimmedTitle, day: day))
        }
    }
}

// MARK: - Day

/// One day: its title, start time, notes, and numbered units.
struct DayPlanEditor: View {
    @Binding var day: PlannedDay
    let heading: String

    var body: some View {
        Form {
            Section {
                TextField("Title, e.g. Speed Endurance", text: $day.title)
                Toggle("Start Time", isOn: hasStartTime)
                if day.startTime != nil {
                    DatePicker("Starts At", selection: startTime, displayedComponents: .hourAndMinute)
                }
                TextField("Location (optional)", text: $day.location)
                TextField("Notes for everyone (optional)", text: $day.notes, axis: .vertical)
                    .lineLimit(1...5)
            }

            Section {
                ForEach($day.units) { $unit in
                    NavigationLink {
                        UnitEditor(unit: $unit)
                    } label: {
                        UnitRow(unit: unit, number: (day.units.firstIndex { $0.id == unit.id } ?? 0) + 1)
                    }
                }
                .onDelete { day.units.remove(atOffsets: $0) }
                .onMove { day.units.move(fromOffsets: $0, toOffset: $1) }

                Menu {
                    ForEach(UnitKind.allCases, id: \.self) { kind in
                        Button(kind.title, systemImage: kind.systemImage) {
                            day.units.append(PlannedUnit(kind: kind, title: kind.title))
                        }
                    }
                } label: {
                    Label("Add Unit", systemImage: "plus")
                }
            } header: {
                Text("Units")
            } footer: {
                Text("Units run in order, like the rows of a plan sheet: warm-up, workout, cool-down, lift, recovery.")
            }
        }
        .navigationTitle(heading)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !day.units.isEmpty {
                ToolbarItem(placement: .secondaryAction) {
                    EditButton()
                }
            }
        }
    }

    private var hasStartTime: Binding<Bool> {
        Binding {
            day.startTime != nil
        } set: { isOn in
            day.startTime = isOn ? GroupStartTime(groupID: nil, hour: 15, minute: 0) : nil
        }
    }

    private var startTime: Binding<Date> {
        Binding {
            day.startTime?.date(on: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            day.startTime = GroupStartTime(groupID: nil, hour: parts.hour ?? 15, minute: parts.minute ?? 0)
        }
    }
}

private struct UnitRow: View {
    let unit: PlannedUnit
    let number: Int

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: unit.kind.systemImage)
                .foregroundStyle(.tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(number). \(unit.title)")
                    .fontWeight(.medium)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var detail: String? {
        var parts: [String] = []
        if !unit.sets.isEmpty { parts.append(unit.sets.count == 1 ? "1 set" : "\(unit.sets.count) sets") }
        parts.append(contentsOf: unit.seriesNames)
        if !unit.exercises.isEmpty { parts.append(unit.exercises.count == 1 ? "1 exercise" : "\(unit.exercises.count) exercises") }
        if parts.isEmpty, !unit.details.isEmpty { parts.append(unit.details) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - Unit

/// One unit: what it is, its routines from the Library, its timed sets, exercises, and notes for groups.
struct UnitEditor: View {
    @Binding var unit: PlannedUnit

    @Query(sort: \RoutineSeries.name) private var routines: [RoutineSeries]
    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @State private var editingSet: SetEditing?

    var body: some View {
        Form {
            Section {
                Picker("Type", selection: $unit.kind) {
                    ForEach(UnitKind.allCases, id: \.self) { kind in
                        Label(kind.title, systemImage: kind.systemImage).tag(kind)
                    }
                }
                TextField("Title", text: $unit.title)
                TextField("Details (optional)", text: $unit.details, axis: .vertical)
                    .lineLimit(1...6)
            }

            Section {
                ForEach(unit.seriesNames, id: \.self) { name in
                    Label(name, systemImage: "list.bullet.rectangle")
                }
                .onDelete { unit.seriesNames.remove(atOffsets: $0) }

                let available = routines.filter { !unit.seriesNames.contains($0.name) }
                if !available.isEmpty {
                    Menu {
                        ForEach(available) { routine in
                            Button(routine.name, systemImage: routine.kind.systemImage) {
                                unit.seriesNames.append(routine.name)
                            }
                        }
                    } label: {
                        Label("Add Routine", systemImage: "plus")
                    }
                }
            } header: {
                Text("Routines")
            } footer: {
                Text("Warm-ups and drill series from your Library. Athletes can tap them to see each drill.")
            }

            Section {
                ForEach(unit.sets) { plannedSet in
                    Button {
                        editingSet = .existing(plannedSet.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(plannedSet.summary)
                                .fontWeight(.medium)
                                .foregroundStyle(.primary)
                            Text(groupName(plannedSet.groupID))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { unit.sets.remove(atOffsets: $0) }

                Button("Add Set", systemImage: "plus") {
                    editingSet = .new
                }
            } header: {
                Text("Timed Sets")
            } footer: {
                Text("Sets show up on the Track Board for timing. Aim each one at a group, or everyone.")
            }

            Section("Exercises") {
                ForEach(unit.exercises.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Exercise, e.g. Hip Thrust Complex", text: $unit.exercises[index].name)
                        HStack {
                            Stepper("\(unit.exercises[index].sets) sets", value: $unit.exercises[index].sets, in: 1...20)
                            Stepper("\(unit.exercises[index].reps) reps", value: $unit.exercises[index].reps, in: 1...100)
                        }
                        .font(.subheadline)
                    }
                }
                .onDelete { unit.exercises.remove(atOffsets: $0) }

                Button("Add Exercise", systemImage: "plus") {
                    unit.exercises.append(UnitExercise(name: "", sets: 2, reps: 8))
                }
            }

            Section {
                ForEach(unit.groupNotes.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("For", selection: $unit.groupNotes[index].groupID) {
                            Text("Everyone").tag(String?.none)
                            ForEach(groups) { group in
                                Text(group.name).tag(String?.some(group.groupID))
                            }
                        }
                        TextField("Note", text: $unit.groupNotes[index].text, axis: .vertical)
                    }
                }
                .onDelete { unit.groupNotes.remove(atOffsets: $0) }

                Button("Add Note", systemImage: "plus") {
                    unit.groupNotes.append(GroupNote(groupID: nil, text: ""))
                }
            } header: {
                Text("Notes")
            } footer: {
                Text("e.g. \"Hurdlers = above + drills.\" Aim a note at one group so only they see it.")
            }
        }
        .navigationTitle(unit.title.isEmpty ? unit.kind.title : unit.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingSet) { editing in
            switch editing {
            case .new:
                PlannedSetEditor(plannedSet: PlannedSet(), isNew: true) { unit.sets.append($0) }
            case .existing(let id):
                if let index = unit.sets.firstIndex(where: { $0.id == id }) {
                    PlannedSetEditor(plannedSet: unit.sets[index], isNew: false) { unit.sets[index] = $0 }
                }
            }
        }
    }

    private func groupName(_ id: String?) -> String {
        guard let id else { return "Everyone" }
        return groups.first { $0.groupID == id }?.name ?? TrainingGroup.name(for: id)
    }

    private enum SetEditing: Identifiable {
        case new
        case existing(UUID)

        var id: String {
            switch self {
            case .new: "new"
            case .existing(let id): id.uuidString
            }
        }
    }
}

/// A sheet for one planned set: who runs it, then the same fields as the per-group set editor.
private struct PlannedSetEditor: View {
    let isNew: Bool
    let onSave: (PlannedSet) -> Void

    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @Environment(\.dismiss) private var dismiss
    @State private var plannedSet: PlannedSet
    @State private var draft: SetDraft

    init(plannedSet: PlannedSet, isNew: Bool, onSave: @escaping (PlannedSet) -> Void) {
        self.isNew = isNew
        self.onSave = onSave
        _plannedSet = State(initialValue: plannedSet)
        _draft = State(initialValue: plannedSet.draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Who Runs It", selection: $plannedSet.groupID) {
                        Text("Everyone").tag(String?.none)
                        ForEach(groups) { group in
                            Text(group.name).tag(String?.some(group.groupID))
                        }
                    }
                }
                SetDraftSections(draft: $draft)
            }
            .navigationTitle(isNew ? "New Set" : "Edit Set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var saved = plannedSet
                        saved.apply(draft)
                        onSave(saved)
                        dismiss()
                    }
                    .disabled(!draft.isValid)
                }
            }
        }
    }
}

// MARK: - Routine

/// Builds or edits a warm-up, cool-down, or drill series: its name and drills, in order.
struct RoutineEditor: View {
    let routine: RoutineSeries?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var allRoutines: [RoutineSeries]

    @State private var name: String
    @State private var kind: UnitKind
    @State private var drills: [String]
    @State private var notes: String

    init(routine: RoutineSeries?, imported: (name: String, drills: [String])? = nil) {
        self.routine = routine
        _name = State(initialValue: imported?.name ?? routine?.name ?? "")
        _kind = State(initialValue: routine?.kind ?? .warmUp)
        _drills = State(initialValue: imported?.drills ?? routine?.drills ?? [""])
        _notes = State(initialValue: routine?.notes ?? "")
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Routine names are unique, since days refer to them by name.
    private var nameIsTaken: Bool {
        allRoutines.contains { $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame && $0 !== routine }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. Warm Up Series A", text: $name)
                    Picker("Type", selection: $kind) {
                        ForEach(UnitKind.routineKinds, id: \.self) { kind in
                            Label(kind.title, systemImage: kind.systemImage).tag(kind)
                        }
                    }
                } footer: {
                    if nameIsTaken {
                        Text("Another routine already has this name.").foregroundStyle(.red)
                    }
                }

                Section("Drills") {
                    ForEach(drills.indices, id: \.self) { index in
                        TextField("Drill \(index + 1), e.g. A-skips, 2 × 20m", text: $drills[index])
                    }
                    .onDelete { drills.remove(atOffsets: $0) }
                    .onMove { drills.move(fromOffsets: $0, toOffset: $1) }

                    Button("Add Drill", systemImage: "plus") {
                        drills.append("")
                    }
                }

                Section("Coach's Notes") {
                    TextField("Optional", text: $notes, axis: .vertical)
                        .lineLimit(1...5)
                }
            }
            .navigationTitle(routine == nil ? "New Warm-up" : "Routine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save()
                        dismiss()
                    }
                    .disabled(trimmedName.isEmpty || nameIsTaken)
                }
                ToolbarItem(placement: .secondaryAction) {
                    EditButton()
                }
            }
        }
    }

    private func save() {
        let cleanDrills = drills
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let routine {
            routine.name = trimmedName
            routine.kind = kind
            routine.drills = cleanDrills
            routine.notes = notes
        } else {
            modelContext.insert(RoutineSeries(name: trimmedName, kind: kind, drills: cleanDrills, notes: notes))
        }
    }
}

// MARK: - Scheduling

/// Picks the date (or week) to put a plan on, and warns about anything it would replace.
struct ScheduleSheet: View {
    enum Kind {
        case day
        case week
    }

    let kind: Kind
    /// The dates the plan would fill, given the picked day (or that week's Monday).
    let plannedDates: (Date) -> [Date]
    let onSchedule: (Date) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var date = Calendar.current.startOfDay(for: .now)

    private var target: Date {
        kind == .week ? Calendar.current.monday(onOrBefore: date) : Calendar.current.startOfDay(for: date)
    }

    var body: some View {
        let replacing = PlanScheduler.existingWorkouts(on: plannedDates(target), in: modelContext)

        NavigationStack {
            Form {
                Section {
                    DatePicker(kind == .week ? "Week of" : "Date", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                } footer: {
                    if kind == .week {
                        Text("Starts Monday, \(target.formatted(.dateTime.month(.wide).day())).")
                    }
                }

                if !replacing.isEmpty {
                    Section {
                        ForEach(replacing) { workout in
                            LabeledContent(workout.title, value: workout.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                        }
                    } header: {
                        Label("This Replaces", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    } footer: {
                        Text("These workouts, and any times logged on them, will be removed.")
                    }
                }
            }
            .navigationTitle("Add to Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(replacing.isEmpty ? "Add" : "Replace") {
                        onSchedule(target)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.large])
    }
}

#Preview("Week") {
    WeekPlanEditor(template: nil)
        .modelContainer(SampleData.previewContainer)
}

#Preview("Workout") {
    WorkoutPlanEditor(template: nil)
        .modelContainer(SampleData.previewContainer)
}
