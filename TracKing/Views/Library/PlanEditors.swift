import SwiftUI
import SwiftData

// MARK: - Week

/// A week read from a document, waiting for the coach to review it.
struct WeekImport {
    var name: String
    /// The Monday the document says it's for, if it does.
    var startDate: Date? = nil
    var phase: String
    var focus: String
    var notes: String
    var days: [PlannedDay]
}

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
    /// The new Library plan's ID once saved, so sessions scheduled from it remember where they came from.
    @State private var savedTemplateID: String?
    /// After saving an import, the coach picks its week; the editor closes once that's done.
    @State private var closesAfterScheduling = false
    /// An imported week goes on the calendar when it's saved, starting on the week the sheet says.
    private let importedMonday: Date?
    private let isImport: Bool
    /// Opened with Schedule Again: Save puts it back on the calendar, after any changes.
    private let schedulesOnSave: Bool

    /// - Parameter schedulesOnSave: Save also puts the week on the calendar, suggesting 52 weeks
    ///   after it was last used.
    init(template: WeekTemplate?, imported: WeekImport? = nil, schedulesOnSave: Bool = false) {
        self.template = template
        self.importedMonday = imported?.startDate ?? PlanScheduler.suggestedDate(after: template?.lastScheduled)
        self.isImport = imported != nil
        self.schedulesOnSave = schedulesOnSave
        _name = State(initialValue: imported?.name ?? template?.name ?? "")
        _phase = State(initialValue: imported?.phase ?? template?.phase ?? "")
        _focus = State(initialValue: imported?.focus ?? template?.focus ?? "")
        _notes = State(initialValue: imported?.notes ?? template?.notes ?? "")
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
                    // A new plan is saved first, so the sessions remember which plan they came from.
                    Button(isUnsaved ? "Save and Add to Calendar" : "Add to Calendar", systemImage: "calendar.badge.plus") {
                        if isUnsaved {
                            save()
                            closesAfterScheduling = true
                        }
                        isScheduling = true
                    }
                    .disabled(days.allSatisfy(\.isEmpty) || (isUnsaved && trimmedName.isEmpty))
                }
            }
            .navigationTitle(template == nil ? "New Week Plan" : "Week Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(schedulesOnSave ? "Save & Schedule" : "Save") {
                        save()
                        if isImport || schedulesOnSave {
                            // Saved to the Library; now put it on the calendar so it shows on the Workout tab.
                            closesAfterScheduling = true
                            isScheduling = true
                        } else {
                            dismiss()
                        }
                    }
                    .disabled(trimmedName.isEmpty)
                }
            }
            .sheet(isPresented: $isScheduling, onDismiss: {
                if closesAfterScheduling { dismiss() }
            }) {
                ScheduleSheet(kind: .week, initialDate: importedMonday, plannedDates: { monday in
                    PlanScheduler.plannedDates(for: days, weekOf: monday)
                }) { monday in
                    PlanScheduler.schedule(days: days, phase: phase, focus: focus, notes: notes, weekOf: monday, from: savedTemplateID ?? template?.syncID, in: modelContext)
                }
            }
        }
    }

    private var isUnsaved: Bool {
        template == nil && savedTemplateID == nil
    }

    private func dayStatus(_ day: PlannedDay) -> String {
        if day.isEmpty { return "Rest" }
        if !day.title.isEmpty { return day.title }
        if day.units.isEmpty { return "Notes" }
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
            let saved = WeekTemplate(name: trimmedName, days: days, phase: phase, focus: focus, notes: notes)
            modelContext.insert(saved)
            savedTemplateID = saved.syncID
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
    /// The new Library plan's ID once saved, so sessions scheduled from it remember where they came from.
    @State private var savedTemplateID: String?
    @State private var closesAfterScheduling = false
    private let isImport: Bool
    /// Opened with Schedule Again: Save puts it back on the calendar, after any changes.
    private let schedulesOnSave: Bool

    /// - Parameter schedulesOnSave: Save also puts the workout on the calendar, suggesting 52
    ///   weeks after it was last used.
    init(template: WorkoutTemplate?, imported: PlannedDay? = nil, schedulesOnSave: Bool = false) {
        self.template = template
        self.isImport = imported != nil
        self.schedulesOnSave = schedulesOnSave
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
                        Button(schedulesOnSave ? "Save & Schedule" : "Save") {
                            save()
                            if isImport || schedulesOnSave {
                                // Saved to the Library; now pick its date so it shows on the Workout tab.
                                closesAfterScheduling = true
                                isScheduling = true
                            } else {
                                dismiss()
                            }
                        }
                        .disabled(trimmedTitle.isEmpty)
                    }
                    ToolbarItem(placement: .bottomBar) {
                        // A new plan is saved first, so the session remembers which plan it came from.
                        Button(isUnsaved ? "Save and Add to Calendar" : "Add to Calendar", systemImage: "calendar.badge.plus") {
                            if isUnsaved {
                                save()
                                closesAfterScheduling = true
                            }
                            isScheduling = true
                        }
                        .disabled(day.isEmpty || (isUnsaved && trimmedTitle.isEmpty))
                    }
                }
                .sheet(isPresented: $isScheduling, onDismiss: {
                    if closesAfterScheduling { dismiss() }
                }) {
                    ScheduleSheet(kind: .day, initialDate: PlanScheduler.suggestedDate(after: template?.lastScheduled), plannedDates: { [$0] }) { date in
                        PlanScheduler.schedule(day, on: date, from: savedTemplateID ?? template?.syncID, in: modelContext)
                    }
                }
        }
    }

    private var isUnsaved: Bool {
        template == nil && savedTemplateID == nil
    }

    private func save() {
        if let template {
            template.name = trimmedTitle
            template.day = day
        } else {
            let saved = WorkoutTemplate(name: trimmedTitle, day: day)
            modelContext.insert(saved)
            savedTemplateID = saved.syncID
        }
    }
}

// MARK: - Day

/// One day, laid out the way coaches write it: the workout's name, then Warm-up, Workout,
/// Cool Down, and Coach's Notes. Each section is a unit underneath, so it shows on the
/// Track Board and the athlete's screens the same way.
struct DayPlanEditor: View {
    @Binding var day: PlannedDay
    let heading: String

    @Query(sort: \EventGroup.order) private var groups: [EventGroup]

    private enum Part {
        case warmUp, workout, coolDown

        func contains(_ kind: UnitKind) -> Bool {
            switch self {
            case .warmUp: kind == .warmUp
            case .coolDown: kind == .coolDown || kind == .rehab
            case .workout: kind != .warmUp && kind != .coolDown && kind != .rehab
            }
        }
    }

    private func indices(_ part: Part) -> [Int] {
        day.units.indices.filter { part.contains(day.units[$0].kind) }
    }

    var body: some View {
        Form {
            Section("Name") {
                TextField("e.g. Acceleration Development", text: $day.title)
                TextField("Location (optional)", text: $day.location)
            }

            WarmUpSections(unit: warmUp, groups: groups)

            Section("Workout") {
                ForEach(indices(.workout), id: \.self) { index in
                    NavigationLink {
                        UnitEditor(unit: $day.units[index])
                    } label: {
                        UnitSummary(unit: day.units[index], groups: groups, showsTitle: true)
                    }
                }
                .onDelete { offsets in remove(offsets, from: .workout) }
                Button(indices(.workout).isEmpty ? "Add Workout" : "Add Another Part", systemImage: "plus") {
                    let insertAt = (indices(.workout).last ?? indices(.warmUp).last).map { $0 + 1 } ?? 0
                    day.units.insert(PlannedUnit(kind: .running, title: day.title.isEmpty ? "Workout" : day.title), at: insertAt)
                }
            }

            Section("Cool Down") {
                ForEach(indices(.coolDown), id: \.self) { index in
                    NavigationLink {
                        UnitEditor(unit: $day.units[index])
                    } label: {
                        UnitSummary(unit: day.units[index], groups: groups, showsTitle: false)
                    }
                }
                if indices(.coolDown).isEmpty {
                    Button("Add Cool Down", systemImage: "plus") {
                        day.units.append(PlannedUnit(kind: .coolDown, title: "Cool Down"))
                    }
                }
            }

            Section {
                TextField("e.g. Lift weights, stretch + foam roll, ice bath", text: $day.notes, axis: .vertical)
                    .lineLimit(2...8)
            } header: {
                Text("Coach's Notes")
            } footer: {
                Text("Everything else for the day: lifting, recovery, rest, and reminders.")
            }
        }
        .navigationTitle(heading)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The day's warm-up. It's added the first time something is chosen or typed, so a day
    /// without one doesn't save an empty warm-up.
    private var warmUp: Binding<PlannedUnit> {
        Binding {
            indices(.warmUp).first.map { day.units[$0] } ?? PlannedUnit(kind: .warmUp, title: "Warm Up")
        } set: { unit in
            if let index = indices(.warmUp).first {
                day.units[index] = unit
            } else {
                day.units.insert(unit, at: 0)
            }
        }
    }

    private func remove(_ offsets: IndexSet, from part: Part) {
        let unitIndices = indices(part)
        let toRemove = offsets.map { unitIndices[$0] }.sorted(by: >)
        for index in toRemove {
            day.units.remove(at: index)
        }
    }
}

/// The warm-up: when each group starts, which saved warm-ups they run, and a note. The
/// warm-ups themselves are uploaded once to the Library, so here they're only picked, not edited.
private struct WarmUpSections: View {
    @Binding var unit: PlannedUnit
    let groups: [EventGroup]

    @Query(sort: \RoutineSeries.name) private var routines: [RoutineSeries]

    /// Warm-ups first, then the other routines a coach might start practice with.
    private var available: [RoutineSeries] {
        let unused = routines.filter { !unit.seriesNames.contains($0.name) }
        return unused.filter { $0.kind == .warmUp } + unused.filter { $0.kind != .warmUp }
    }

    var body: some View {
        StartTimesSection(unit: $unit)

        Section {
            ForEach(unit.seriesNames, id: \.self) { name in
                if let routine = routines.first(where: { $0.name == name }) {
                    NavigationLink {
                        RoutinePreview(routine: routine)
                    } label: {
                        Label(name, systemImage: routine.kind.systemImage)
                    }
                } else {
                    Label {
                        VStack(alignment: .leading) {
                            Text(name)
                            Text("Not in your Library yet")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
            }
            .onDelete { unit.seriesNames.remove(atOffsets: $0) }

            if !available.isEmpty {
                Menu {
                    ForEach(available) { routine in
                        Button(routine.name, systemImage: routine.kind.systemImage) {
                            unit.seriesNames.append(routine.name)
                        }
                    }
                } label: {
                    Label(unit.seriesNames.isEmpty ? "Choose Warm-up" : "Add Another", systemImage: "plus")
                }
            } else if routines.isEmpty {
                Text("Add your warm-ups in the Library to pick them here.")
                    .foregroundStyle(.secondary)
            }

            ForEach(unit.groupNotes, id: \.self) { note in
                Text((note.groupID.map { "\(groupName($0)): " } ?? "") + note.text)
            }
            .onDelete { unit.groupNotes.remove(atOffsets: $0) }

            TextField("Note, e.g. bring bands", text: $unit.details, axis: .vertical)
                .lineLimit(1...4)
        } header: {
            Text("Warm-up")
        } footer: {
            Text("Pick from the warm-ups saved in your Library. To change a warm-up's drills, edit it in the Library.")
        }
    }

    private func groupName(_ id: String) -> String {
        groups.first { $0.groupID == id }?.name ?? TrainingGroup.name(for: id)
    }
}

/// A saved warm-up's drills, read-only.
private struct RoutinePreview: View {
    let routine: RoutineSeries

    var body: some View {
        List {
            Section {
                ForEach(Array(routine.drills.enumerated()), id: \.offset) { _, drill in
                    Text(drill)
                }
            }
            if !routine.notes.isEmpty {
                Section("Notes") {
                    Text(routine.notes)
                }
            }
        }
        .navigationTitle(routine.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A section's contents at a glance: start times, routines, items, exercises, and notes.
private struct UnitSummary: View {
    let unit: PlannedUnit
    let groups: [EventGroup]
    let showsTitle: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.half) {
            if showsTitle {
                Text(unit.title.isEmpty ? unit.kind.title : unit.title)
                    .fontWeight(.semibold)
            }
            if let times = startTimes {
                Label(times, systemImage: "clock")
            }
            ForEach(unit.seriesNames, id: \.self) { name in
                Label(name, systemImage: "list.bullet.rectangle")
            }
            ForEach(unit.sets) { set in
                Label {
                    Text(set.summary + groupSuffix(set.groupID) + restSuffix(set))
                } icon: {
                    Image(systemName: "stopwatch")
                }
            }
            ForEach(unit.exercises, id: \.self) { exercise in
                Label("\(exercise.name) · \(exercise.sets) × \(exercise.reps)", systemImage: "dumbbell")
            }
            ForEach(unit.groupNotes, id: \.self) { note in
                Label((note.groupID.map { "\(groupName($0)): " } ?? "") + note.text, systemImage: "text.bubble")
            }
            if !unit.details.isEmpty {
                Text(unit.details)
                    .foregroundStyle(.secondary)
            }
            if isEmpty {
                Text("Tap to fill in")
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.subheadline)
        .padding(.vertical, 2)
    }

    private var isEmpty: Bool {
        unit.seriesNames.isEmpty && unit.sets.isEmpty && unit.exercises.isEmpty
            && unit.groupNotes.isEmpty && unit.details.isEmpty && (unit.startTimes ?? []).isEmpty
    }

    private var startTimes: String? {
        let times = unit.startTimes ?? []
        guard !times.isEmpty else { return nil }
        return times.map { time in
            let clock = time.date(on: .now).formatted(date: .omitted, time: .shortened)
            return time.groupID.map { "\(groupName($0)) \(clock)" } ?? clock
        }
        .joined(separator: " · ")
    }

    private func groupName(_ id: String) -> String {
        groups.first { $0.groupID == id }?.name ?? TrainingGroup.name(for: id)
    }

    private func groupSuffix(_ id: String?) -> String {
        id.map { " · \(groupName($0))" } ?? ""
    }

    private func restSuffix(_ set: PlannedSet) -> String {
        guard set.restSeconds > 0 else { return "" }
        return " · rest \(TimeFormatting.rest(set.restSeconds))"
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

            if unit.kind == .warmUp || !(unit.startTimes ?? []).isEmpty {
                StartTimesSection(unit: $unit)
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
                    VStack(alignment: .leading, spacing: Space.s1) {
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
                    VStack(alignment: .leading, spacing: Space.s1) {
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

/// Start times for a unit: one for everyone, or one per group (e.g. men 1:00 PM, women 1:30 PM).
struct StartTimesSection: View {
    @Binding var unit: PlannedUnit

    @Query(sort: \EventGroup.order) private var groups: [EventGroup]

    private var startTimes: Binding<[GroupStartTime]> {
        Binding { unit.startTimes ?? [] } set: { unit.startTimes = $0 }
    }

    var body: some View {
        Section {
            ForEach(startTimes.wrappedValue.indices, id: \.self) { index in
                HStack {
                    Picker("Who", selection: startTimes[index].groupID) {
                        Text("Everyone").tag(String?.none)
                        Text("Men").tag(String?.some(TrainingGroup.men.id))
                        Text("Women").tag(String?.some(TrainingGroup.women.id))
                        ForEach(groups) { group in
                            Text(group.name).tag(String?.some(group.groupID))
                        }
                    }
                    .labelsHidden()
                    Spacer()
                    DatePicker("Time", selection: timeBinding(index), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
            }
            .onDelete { startTimes.wrappedValue.remove(atOffsets: $0) }

            Button("Add Start Time", systemImage: "clock.badge") {
                startTimes.wrappedValue.append(GroupStartTime(groupID: nil, hour: 15, minute: 0))
            }
        } header: {
            Text("Start Times")
        } footer: {
            Text("One time for everyone, or a time for each group, like men 1:00 PM and women 1:30 PM.")
        }
    }

    private func timeBinding(_ index: Int) -> Binding<Date> {
        Binding {
            startTimes.wrappedValue[index].date(on: .now)
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            startTimes.wrappedValue[index].hour = parts.hour ?? 15
            startTimes.wrappedValue[index].minute = parts.minute ?? 0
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
            routine.rename(to: trimmedName, in: modelContext)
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
    @State private var date: Date

    init(kind: Kind, initialDate: Date? = nil, plannedDates: @escaping (Date) -> [Date], onSchedule: @escaping (Date) -> Void) {
        self.kind = kind
        self.plannedDates = plannedDates
        self.onSchedule = onSchedule
        _date = State(initialValue: Calendar.current.startOfDay(for: initialDate ?? .now))
    }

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

