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

/// What Save does in a plan editor.
enum PlanEditorMode {
    /// A new plan, or one read from a file: Save asks for its date, puts it on the calendar,
    /// and files it in the Library under that date.
    case new
    /// A Library plan: Save keeps the changes. "Use on Another Day" makes a copy.
    case edit
    /// A Library plan opened to use again: Save asks for the new date and which groups, then
    /// puts a copy on the calendar and in that month's folder. The original stays as it was.
    case reuse
}

/// Builds or edits a week plan: each day Monday through Sunday, built the same way as a single
/// workout. Name, phase, and focus are optional. Edits stay in a draft until Save, so Cancel
/// throws them away.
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
    @State private var isPickingWeek = false
    /// Set once it's on the calendar, so the editor closes when the date sheet does.
    @State private var didSchedule = false
    private let mode: PlanEditorMode
    /// The week the sheet first suggests: an import's own week, or 52 weeks after last use.
    private let suggestedMonday: Date?

    /// - Parameter schedulesOnSave: Opened to use again: Save puts a copy on the calendar.
    init(template: WeekTemplate?, imported: WeekImport? = nil, schedulesOnSave: Bool = false) {
        // Deleted by another coach while it was open: what's typed is kept as a new one.
        let template = template?.isGone == true ? nil : template
        self.template = template
        self.mode = template == nil ? .new : (schedulesOnSave ? .reuse : .edit)
        self.suggestedMonday = imported?.startDate ?? PlanScheduler.suggestedDate(after: template?.lastScheduled)
        _name = State(initialValue: imported?.name ?? template?.name ?? "")
        _phase = State(initialValue: imported?.phase ?? template?.phase ?? "")
        _focus = State(initialValue: imported?.focus ?? template?.focus ?? "")
        _notes = State(initialValue: imported?.notes ?? template?.notes ?? "")
        var days = imported?.days ?? template?.days ?? []
        if days.count < 7 { days += Array(repeating: PlannedDay(), count: 7 - days.count) }
        _days = State(initialValue: days.prefix(7).map { $0.simplified() })
    }

    private var groupChoices: [String] {
        Array(days.reduce(into: Set<String>()) { $0.formUnion($1.groupIDs) }).sorted()
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    ForEach(days.indices, id: \.self) { index in
                        NavigationLink {
                            DayPlanEditor(day: $days[index], heading: Calendar.weekdayNames[index])
                        } label: {
                            LabeledContent(Calendar.weekdayNames[index]) {
                                Text(dayStatus(days[index]))
                                    .foregroundStyle(days[index].isEmpty ? .tertiary : .secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                } header: {
                    Text("Days")
                } footer: {
                    Text("Each day has a warm-up, timed reps, and a cool-down. Leave a day empty for rest.")
                }

                if mode == .edit {
                    Section {
                        Button("Use for Another Week…", systemImage: "calendar.badge.plus") {
                            isPickingWeek = true
                        }
                        .disabled(days.allSatisfy(\.isEmpty))
                    } footer: {
                        Text("Puts a copy on the calendar and in that month's folder. This week stays as it is.")
                    }
                }

                Section {
                    TextField("Name, e.g. General Prep Week 8", text: $name)
                    TextField("Phase, e.g. General Prep", text: $phase)
                    TextField("Focus, e.g. Deload", text: $focus)
                    TextField("Notes, e.g. Sundays: Rest", text: $notes, axis: .vertical)
                        .lineLimit(1...4)
                } header: {
                    Text("Optional")
                } footer: {
                    Text("Without a name, the week is saved as \"Week of\" its Monday.")
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mode == .edit ? "Save" : "Next") {
                        if mode == .edit {
                            saveTemplate()
                            dismiss()
                        } else {
                            isPickingWeek = true
                        }
                    }
                    .disabled(days.allSatisfy(\.isEmpty))
                }
            }
            .sheet(isPresented: $isPickingWeek, onDismiss: {
                if didSchedule { dismiss() }
            }) {
                ScheduleSheet(
                    kind: .week,
                    title: mode == .new ? "Pick the Week" : "Use for Another Week",
                    initialDate: suggestedMonday,
                    groupChoices: mode == .new ? [] : groupChoices,
                    plannedDates: { monday in PlanScheduler.plannedDates(for: days, weekOf: monday) }
                ) { monday, groupID in
                    schedule(weekOf: monday, groupID: groupID)
                    didSchedule = true
                }
            }
        }
    }

    private var navigationTitle: String {
        switch mode {
        case .new: "New Week Plan"
        case .edit: "Week Plan"
        case .reuse: "Use Again"
        }
    }

    private func dayStatus(_ day: PlannedDay) -> String {
        day.isEmpty ? "Rest" : day.workoutSummary
    }

    private func saveTemplate() {
        guard let template, !template.isGone else { return }
        template.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? template.name : name
        template.phase = phase
        template.focus = focus
        template.notes = notes
        template.days = days
    }

    /// Puts the week on the calendar and files each day and the week in the Library. A copy
    /// gets its own name, so the original isn't renamed.
    private func schedule(weekOf monday: Date, groupID: String?) {
        let planned = groupID.map { id in days.map { $0.only(groupID: id) } } ?? days
        PlanScheduler.scheduleAndFileWeek(
            days: planned,
            name: mode == .new ? name : "",
            phase: phase,
            focus: focus,
            notes: notes,
            weekOf: monday,
            in: modelContext
        )
    }
}

// MARK: - Workout

/// Builds or edits one day's workout. A new one is put on the date the coach picks and saved
/// in the Library as that date and the workout, e.g. "Tue Nov 26 · 4 × 200m".
struct WorkoutPlanEditor: View {
    let template: WorkoutTemplate?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var day: PlannedDay
    @State private var isPickingDay = false
    /// Set once it's on the calendar, so the editor closes when the date sheet does.
    @State private var didSchedule = false
    private let mode: PlanEditorMode
    private let suggestedDate: Date?

    /// - Parameter schedulesOnSave: Opened to use again: Save puts a copy on the calendar.
    init(template: WorkoutTemplate?, imported: PlannedDay? = nil, schedulesOnSave: Bool = false) {
        // Deleted by another coach while it was open: what's typed is kept as a new one.
        let template = template?.isGone == true ? nil : template
        self.template = template
        self.mode = template == nil ? .new : (schedulesOnSave ? .reuse : .edit)
        self.suggestedDate = PlanScheduler.suggestedDate(after: template?.lastScheduled)
        _day = State(initialValue: (imported ?? template?.day ?? PlannedDay()).simplified())
    }

    var body: some View {
        NavigationStack {
            DayPlanEditor(day: $day, heading: navigationTitle) {
                if mode == .edit {
                    Section {
                        Button("Use on Another Day…", systemImage: "calendar.badge.plus") {
                            isPickingDay = true
                        }
                        .disabled(day.isEmpty)
                    } footer: {
                        Text("Puts a copy on the calendar and in that month's folder. This workout stays as it is.")
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mode == .edit ? "Save" : "Next") {
                        if mode == .edit {
                            saveTemplate()
                            dismiss()
                        } else {
                            isPickingDay = true
                        }
                    }
                    .disabled(day.isEmpty)
                }
            }
            .sheet(isPresented: $isPickingDay, onDismiss: {
                if didSchedule { dismiss() }
            }) {
                ScheduleSheet(
                    kind: .day,
                    title: mode == .new ? "Pick the Day" : "Use on Another Day",
                    initialDate: suggestedDate,
                    groupChoices: mode == .new ? [] : Array(day.groupIDs).sorted(),
                    plannedDates: { [$0] }
                ) { date, groupID in
                    var planned = groupID.map { day.only(groupID: $0) } ?? day
                    // A copy is named for its own date and workout.
                    if mode != .new { planned.title = "" }
                    PlanScheduler.scheduleAndFile(planned, on: date, in: modelContext)
                    didSchedule = true
                }
            }
        }
    }

    private var navigationTitle: String {
        switch mode {
        case .new: "New Workout"
        case .edit: "Workout"
        case .reuse: "Use Again"
        }
    }

    /// Keeps the Library name in step with the workout, e.g. "Tue Nov 26 · 4 × 200m".
    private func saveTemplate() {
        guard let template, !template.isGone else { return }
        template.day = day
        if let date = template.lastScheduled, template.name.hasPrefix(PlannedDay.datePrefix(for: date)) {
            template.name = day.libraryName(on: date)
        }
    }
}

// MARK: - Day

/// One day, built in practice order:
/// - Warm-up: saved warm-ups from the Library (for everyone or one group), and a note.
/// - Timed Reps: what gets timed on the Track Board, and a note.
/// - Cool-down: like the warm-up.
/// Optional extras (location, start times) sit at the bottom. The same builder is used for a
/// single workout and for each day of a week plan.
struct DayPlanEditor<Extra: View>: View {
    @Binding var day: PlannedDay
    let heading: String
    /// Anything the screen adds at the bottom, like "Use on Another Day".
    let extra: Extra

    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @State private var editingSet: SetEditing?
    @State private var newRoutinePart: PlannedDay.Part?
    @State private var isPickingSaved = false

    init(day: Binding<PlannedDay>, heading: String, @ViewBuilder extra: () -> Extra) {
        _day = day
        self.heading = heading
        self.extra = extra()
    }

    var body: some View {
        Form { Group {
            Section {
                Button(day.isEmpty ? "Start from a Saved Workout…" : "Replace with a Saved Workout…", systemImage: "tray.and.arrow.down") {
                    isPickingSaved = true
                }
            } footer: {
                Text("Pick one from a month folder or an uploaded workout, then change anything you like.")
            }

            RoutinePartSection(day: $day, part: .warmUp, groups: groupOptions, newRoutinePart: $newRoutinePart)

            Section {
                ForEach(day.timedSets) { plannedSet in
                    Button {
                        editingSet = .existing(plannedSet.id)
                    } label: {
                        TimedSetRow(plannedSet: plannedSet, groupName: groupName(plannedSet.groupID))
                    }
                    .tint(.primary)
                }
                .onDelete { day.timedSets.remove(atOffsets: $0) }
                .onMove { day.timedSets.move(fromOffsets: $0, toOffset: $1) }

                Button("Add Timed Reps", systemImage: "plus") {
                    editingSet = .new
                }
                NoteField(title: "Workout Note", prompt: "e.g. Walk back recovery. Hurdlers add 3 × 5 hurdles.", text: note(.workout))
            } header: {
                Text("Timed Reps")
            } footer: {
                Text("Timed reps go on the Track Board in this order.")
            }

            RoutinePartSection(day: $day, part: .coolDown, groups: groupOptions, newRoutinePart: $newRoutinePart)

            Section {
                TextField("Location, e.g. Track or Turf", text: $day.location)
                StartTimeRows(startTimes: $day.startTimes, groups: groups)
            } header: {
                Text("Optional")
            }

            extra
        }
        .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle(heading)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingSet) { editing in
            switch editing {
            case .new:
                PlannedSetEditor(plannedSet: PlannedSet(), isNew: true) { day.timedSets.append($0) }
            case .existing(let id):
                if let index = day.timedSets.firstIndex(where: { $0.id == id }) {
                    PlannedSetEditor(plannedSet: day.timedSets[index], isNew: false) { day.timedSets[index] = $0 }
                }
            }
        }
        .sheet(isPresented: $isPickingSaved) {
            SavedWorkoutPicker { picked in
                day = picked
            }
        }
        .sheet(item: $newRoutinePart) { part in
            // A new warm-up or cool-down is saved to the Library and added to this day.
            RoutineEditor(routine: nil, kind: part.kind) { name in
                day.setRoutines(day.routines(part) + [name], for: part)
            }
        }
    }

    private func note(_ part: PlannedDay.Part) -> Binding<String> {
        Binding {
            day.note(part)
        } set: { text in
            day.setNote(text, for: part)
        }
    }

    /// Groups a warm-up can be just for: men, women, and the team's event groups.
    private var groupOptions: [(id: String, name: String)] {
        [(TrainingGroup.men.id, TrainingGroup.men.name), (TrainingGroup.women.id, TrainingGroup.women.name)]
            + groups.map { ($0.groupID, $0.name) }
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

extension DayPlanEditor where Extra == EmptyView {
    init(day: Binding<PlannedDay>, heading: String) {
        self.init(day: day, heading: heading) { EmptyView() }
    }
}

extension PlannedDay.Part: Identifiable {
    var id: Self { self }
}

/// The warm-up or cool-down: saved routines from the Library for everyone, ones for a single
/// group, and a note.
private struct RoutinePartSection: View {
    @Binding var day: PlannedDay
    let part: PlannedDay.Part
    let groups: [(id: String, name: String)]
    @Binding var newRoutinePart: PlannedDay.Part?

    @Query(sort: \RoutineSeries.name) private var routines: [RoutineSeries]

    var body: some View {
        Section {
            ForEach(day.routines(part), id: \.self) { name in
                Label(name, systemImage: part.kind.systemImage)
            }
            .onDelete { offsets in
                var names = day.routines(part)
                names.remove(atOffsets: offsets)
                day.setRoutines(names, for: part)
            }

            ForEach(Array(day.groupRoutines(part).enumerated()), id: \.offset) { _, note in
                Label {
                    HStack {
                        Text(note.text)
                        Spacer()
                        Text(groupName(note.groupID))
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: part.kind.systemImage)
                }
            }
            .onDelete { offsets in
                var notes = day.groupRoutines(part)
                notes.remove(atOffsets: offsets)
                day.setGroupRoutines(notes, for: part)
            }

            Menu {
                Section("For Everyone") {
                    routineButtons { name in
                        guard !day.routines(part).contains(name) else { return }
                        day.setRoutines(day.routines(part) + [name], for: part)
                    }
                    Button("New \(part.title)…", systemImage: "plus") {
                        newRoutinePart = part
                    }
                }
                if !routines.isEmpty {
                    Menu("For One Group", systemImage: "person.2") {
                        ForEach(groups, id: \.id) { group in
                            Menu(group.name) {
                                routineButtons { name in
                                    day.setGroupRoutines(day.groupRoutines(part) + [GroupNote(groupID: group.id, text: name)], for: part)
                                }
                            }
                        }
                    }
                }
            } label: {
                Label("Add \(part.title)", systemImage: "plus")
            }

            NoteField(title: "\(part.title) Note", prompt: prompt, text: noteBinding)
        } header: {
            Text(part.title)
        }
    }

    /// Saved routines, this part's kind first (warm-ups for the warm-up), then the rest.
    @ViewBuilder
    private func routineButtons(_ add: @escaping (String) -> Void) -> some View {
        let matching = routines.filter { PlannedDay.Part.of($0.kind) == part }
        let others = routines.filter { PlannedDay.Part.of($0.kind) != part }
        ForEach(matching) { routine in
            Button(routine.name) { add(routine.name) }
        }
        if !others.isEmpty {
            Menu("Other Routines") {
                ForEach(others) { routine in
                    Button(routine.name) { add(routine.name) }
                }
            }
        }
    }

    private var prompt: String {
        part == .warmUp ? "e.g. 3 × 30m build-ups" : "e.g. 800m jog, stretch, foam roll"
    }

    private var noteBinding: Binding<String> {
        Binding {
            day.note(part)
        } set: { text in
            day.setNote(text, for: part)
        }
    }

    private func groupName(_ id: String?) -> String {
        guard let id else { return "Everyone" }
        return groups.first { $0.id == id }?.name ?? TrainingGroup.name(for: id)
    }
}

/// Picks a saved workout to start a day from: any workout in the Library, newest first and
/// by folder, narrowed to one event group if the coach wants only what that group ran.
private struct SavedWorkoutPicker: View {
    let onPick: (PlannedDay) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \WorkoutTemplate.createdAt, order: .reverse) private var workouts: [WorkoutTemplate]
    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @State private var groupID: String?
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    Picker("Which Group", selection: $groupID) {
                        Text("All Groups").tag(String?.none)
                        ForEach(groups) { group in
                            Text(group.name).tag(String?.some(group.groupID))
                        }
                    }
                } footer: {
                    Text(groupID == nil ? "Brings in every group's reps." : "Brings in only that group's reps, plus anything for everyone.")
                }

                ForEach(folders, id: \.self) { folder in
                    Section(folder.isEmpty ? "Uploaded" : folder) {
                        ForEach(matching.filter { $0.folder == folder }) { workout in
                            Button {
                                let day = workout.day.simplified()
                                onPick(groupID.map { day.only(groupID: $0) } ?? day)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(workout.name)
                                        .foregroundStyle(.primary)
                                    if let summary = workout.day.simplified().timedSetSummary {
                                        Text(summary)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }

                if matching.isEmpty {
                    ContentUnavailableView("No Saved Workouts", systemImage: "tray", description: Text("Workouts you save or upload show up here."))
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .searchable(text: $search, prompt: "e.g. 200m")
            .navigationTitle("Saved Workouts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    /// Workouts that match the search and, with a group picked, have something for that group.
    private var matching: [WorkoutTemplate] {
        workouts
            .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            .filter { workout in groupID.map { workout.day.includes(groupID: $0) } ?? true }
            .sorted { ($0.lastScheduled ?? $0.createdAt) > ($1.lastScheduled ?? $1.createdAt) }
    }

    /// Folders in the order their newest workout appears.
    private var folders: [String] {
        var seen: [String] = []
        for workout in matching where !seen.contains(workout.folder) {
            seen.append(workout.folder)
        }
        return seen
    }
}

/// One timed set in the builder: what it is, then who runs it and the rest.
private struct TimedSetRow: View {
    let plannedSet: PlannedSet
    let groupName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(plannedSet.summary)
                .fontWeight(.medium)
            Text(details)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    /// e.g. "Everyone · Rest 4:00 · Goal 16.0"
    private var details: String {
        var parts = [groupName]
        if plannedSet.restSeconds > 0 {
            parts.append("Rest \(TimeFormatting.rest(plannedSet.restSeconds))")
        }
        if let goal = plannedSet.targets.first {
            parts.append(plannedSet.targets.count > 1 ? "Goals set" : "Goal \(goal.goalText)")
        }
        return parts.joined(separator: " · ")
    }
}

/// A labeled, growing text field for one of the day's notes.
private struct NoteField: View {
    let title: String
    let prompt: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            TextField(title, text: $text, prompt: Text(prompt), axis: .vertical)
                .lineLimit(1...6)
        }
        .padding(.vertical, 2)
    }
}

/// Start times: none, one for everyone, or one per group (e.g. men 1:00 PM, women 1:30 PM).
private struct StartTimeRows: View {
    @Binding var startTimes: [GroupStartTime]
    let groups: [EventGroup]

    var body: some View {
        ForEach(startTimes.indices, id: \.self) { index in
            HStack {
                Picker("Who", selection: $startTimes[index].groupID) {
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
        .onDelete { startTimes.remove(atOffsets: $0) }

        Button(startTimes.isEmpty ? "Add Start Time" : "Add Another Start Time", systemImage: "clock") {
            startTimes.append(GroupStartTime(groupID: nil, hour: 15, minute: 0))
        }
    }

    private func timeBinding(_ index: Int) -> Binding<Date> {
        Binding {
            startTimes[index].date(on: .now)
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            startTimes[index].hour = parts.hour ?? 15
            startTimes[index].minute = parts.minute ?? 0
        }
    }
}

/// A sheet for one timed set: who runs it and the same fields as the per-group set editor.
private struct PlannedSetEditor: View {
    let isNew: Bool
    let onSave: (PlannedSet) -> Void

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
            Form { Group {
                SetDraftSections(draft: $draft, groupID: $plannedSet.groupID)
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle(isNew ? "New Timed Reps" : "Edit Timed Reps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Save") {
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
    /// Called with the new routine's name once it's saved, e.g. to add it to a day.
    var onSaved: ((String) -> Void)? = nil

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var allRoutines: [RoutineSeries]

    @State private var name: String
    @State private var kind: UnitKind
    @State private var drills: [String]
    @State private var notes: String

    init(routine: RoutineSeries?, kind: UnitKind = .warmUp, imported: (name: String, drills: [String])? = nil, onSaved: ((String) -> Void)? = nil) {
        // Deleted by another coach while it was open: what's typed is kept as a new one.
        let routine = routine?.isGone == true ? nil : routine
        self.routine = routine
        self.onSaved = onSaved
        _name = State(initialValue: imported?.name ?? routine?.name ?? "")
        _kind = State(initialValue: routine?.kind ?? kind)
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
            Form { Group {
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
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle(routine == nil ? (kind == .coolDown ? "New Cool-down" : "New Warm-up") : "Routine")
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
        if let routine, !routine.isGone {
            routine.rename(to: trimmedName, in: modelContext)
            routine.kind = kind
            routine.drills = cleanDrills
            routine.notes = notes
        } else {
            modelContext.insert(RoutineSeries(name: trimmedName, kind: kind, drills: cleanDrills, notes: notes))
        }
        onSaved?(trimmedName)
    }
}

// MARK: - Scheduling

/// Picks the date (or week) to put a plan on, and which groups when it's a copy, and warns
/// about anything it would replace.
struct ScheduleSheet: View {
    enum Kind {
        case day
        case week
    }

    let kind: Kind
    let title: String
    /// Groups the coach can narrow a copy to. Empty hides the choice.
    let groupChoices: [String]
    /// The dates the plan would fill, given the picked day (or that week's Monday).
    let plannedDates: (Date) -> [Date]
    /// The picked day (or Monday), and the one group picked, or `nil` for all of them.
    let onSchedule: (Date, String?) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @State private var date: Date
    @State private var groupID: String?

    init(
        kind: Kind,
        title: String = "Add to Calendar",
        initialDate: Date? = nil,
        groupChoices: [String] = [],
        plannedDates: @escaping (Date) -> [Date],
        onSchedule: @escaping (Date, String?) -> Void
    ) {
        self.kind = kind
        self.title = title
        self.groupChoices = groupChoices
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
            Form { Group {
                Section {
                    DatePicker(kind == .week ? "Week of" : "Date", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                } footer: {
                    if kind == .week {
                        Text("Starts Monday, \(target.formatted(.dateTime.month(.wide).day())).")
                    } else {
                        Text("Saved in the Library as \(PlannedDay.datePrefix(for: target)), in the \(PlanScheduler.monthFolder(for: target)) folder.")
                    }
                }

                if groupChoices.count > 1 {
                    Section {
                        Picker("Which Groups", selection: $groupID) {
                            Text("All Groups").tag(String?.none)
                            ForEach(groupChoices, id: \.self) { id in
                                Text(groupName(id)).tag(String?.some(id))
                            }
                        }
                    } footer: {
                        Text(groupID == nil ? "Every group's reps come along." : "Only that group's reps come along, plus anything for everyone.")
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
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(replacing.isEmpty ? "Save" : "Replace") {
                        onSchedule(target, groupID)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func groupName(_ id: String) -> String {
        groups.first { $0.groupID == id }?.name ?? TrainingGroup.name(for: id)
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

