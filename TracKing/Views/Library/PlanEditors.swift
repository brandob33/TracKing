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
        let days = imported?.days ?? template?.days ?? Array(repeating: PlannedDay(), count: 7)
        _days = State(initialValue: days.map { $0.simplified() })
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
        return day.timedSetSummary ?? "Notes"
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
        _day = State(initialValue: (imported ?? template?.day ?? PlannedDay()).simplified())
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

/// One day, kept simple: a name, the timed reps, and a note each for the warm-up, the
/// workout, and the cool-down. Only timed reps go on the Track Board; everything else a coach
/// wants athletes to know goes in the notes. Optional extras (location, start times) sit at
/// the bottom.
struct DayPlanEditor: View {
    @Binding var day: PlannedDay
    let heading: String

    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @State private var editingSet: SetEditing?

    var body: some View {
        Form {
            Section {
                TextField("Workout name, e.g. Acceleration Development", text: $day.title)
            } header: {
                Text("Name")
            }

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
            } header: {
                Text("Timed Reps")
            } footer: {
                Text("These are what get timed on the Track Board, in this order. Everything else goes in the notes below.")
            }

            Section {
                NoteField(title: "Warm-up", prompt: "e.g. Warm Up Series A, 3 × 30m build-ups", text: note(.warmUp))
                NoteField(title: "Workout", prompt: "e.g. Walk back recovery. Hurdlers add 3 × 5 hurdles.", text: note(.workout))
                NoteField(title: "Cool-down", prompt: "e.g. 800m jog, stretch, foam roll", text: note(.coolDown))
            } header: {
                Text("Coach Notes")
            } footer: {
                Text("Athletes see these with the workout. Leave any of them blank.")
            }

            Section {
                TextField("Location, e.g. Track or Turf", text: $day.location)
                StartTimeRows(startTimes: $day.startTimes, groups: groups)
            } header: {
                Text("Optional")
            }
        }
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
    }

    private func note(_ part: PlannedDay.NotePart) -> Binding<String> {
        Binding {
            day.note(part)
        } set: { text in
            day.setNote(text, for: part)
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
            Form {
                SetDraftSections(draft: $draft, groupID: $plannedSet.groupID)
            }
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

