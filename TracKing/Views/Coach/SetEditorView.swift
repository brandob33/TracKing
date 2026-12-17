import SwiftUI
import SwiftData

/// A sheet where the coach creates or edits one set for an event group. Changes are kept in a
/// draft and only written to the workout on Save, so Cancel discards them.
struct SetEditorView: View {
    let workout: Workout
    let groupID: String
    /// The set being edited, or `nil` to create a new one.
    let existing: WorkoutSet?

    @Environment(\.dismiss) private var dismiss
    @State private var draft: SetDraft

    init(workout: Workout, groupID: String, existing: WorkoutSet?) {
        self.workout = workout
        self.groupID = groupID
        self.existing = existing
        _draft = State(initialValue: existing.map(SetDraft.init(from:)) ?? SetDraft())
    }

    var body: some View {
        NavigationStack {
            Form {
                SetDraftSections(draft: $draft)
            }
            .navigationTitle(existing == nil ? "New Set" : "Edit Set")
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
                    .disabled(!draft.isValid)
                }
            }
        }
    }

    private func save() {
        if let existing {
            draft.apply(to: existing)
        } else {
            let unit = workout.runningUnit()
            let nextOrder = (unit.sets.map(\.order).max() ?? -1) + 1
            let workoutSet = WorkoutSet(order: nextOrder, reps: draft.reps, groupID: groupID)
            draft.apply(to: workoutSet)
            unit.sets.append(workoutSet)
        }
    }
}

/// The fields for one set, required first and optional below: who runs it, distance, reps,
/// and sets at the top; rest, goal times, and details underneath, each marked Optional.
/// Shared by the per-group set editor and the Library's workout builder.
struct SetDraftSections: View {
    @Binding var draft: SetDraft
    /// Who runs the set, in the Library's builder. Leave out when the group is already known.
    var groupID: Binding<String?>? = nil

    @Query(sort: \EventGroup.order) private var groups: [EventGroup]

    var body: some View {
        Section {
            if let groupID {
                Picker("Who Runs It", selection: groupID) {
                    Text("Everyone").tag(String?.none)
                    ForEach(groups) { group in
                        Text(group.name).tag(String?.some(group.groupID))
                    }
                }
            }
            NumberField(title: "Distance", unit: "m", prompt: "Required", text: $draft.distanceText)
            Stepper("Reps: \(draft.reps)", value: $draft.reps, in: 1...50)
            Stepper("Sets: \(draft.setCount)", value: $draft.setCount, in: 1...20)
        } header: {
            Text("Reps")
        } footer: {
            if !draft.hasDistanceOrName {
                Text("Add a distance. For reps without one, give them a name under Details instead.")
            }
        }

        Section {
            TimeField(title: "Between Reps", prompt: "e.g. 4:00", text: $draft.restText)
            if draft.setCount > 1 {
                TimeField(title: "Between Sets", prompt: "e.g. 8:00", text: $draft.setRestText)
            }
        } header: {
            Text("Rest · Optional")
        } footer: {
            Text("Rest starts by itself on the Track Board when a rep ends.")
        }

        Section {
            Picker("Goal Times", selection: $draft.goalMode) {
                ForEach(GoalMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            switch draft.goalMode {
            case .none:
                EmptyView()
            case .same:
                TargetFields(target: $draft.everyone)
            case .separate:
                TargetFields(title: "Men", target: $draft.men)
                TargetFields(title: "Women", target: $draft.women)
            }

            if draft.goalMode != .none {
                Toggle("PR Day", isOn: $draft.isPRDay)
            }
        } header: {
            Text("Goal Times · Optional")
        } footer: {
            Text(draft.goalMode == .none
                ? draft.goalFooter
                : draft.goalFooter + (draft.isPRDay
                    ? " PR Day: reps faster than the goal count as on target."
                    : " Reps faster than the goal show as off pace unless it's a PR Day."))
        }

        Section {
            TextField("Name, e.g. Flys or Accelerations", text: $draft.label)
            NumberField(title: "Intensity", unit: "%", prompt: "—", text: $draft.intensityText)
            TextField("Surface, e.g. Grass or Track", text: $draft.surface)
            TextField("Notes", text: $draft.notes, axis: .vertical)
                .lineLimit(1...6)
        } header: {
            Text("Details · Optional")
        }
    }
}

// MARK: - Draft

/// Whether a set has goal times, and whether men and women share them.
enum GoalMode: CaseIterable {
    case none
    case same
    case separate

    var title: String {
        switch self {
        case .none: "None"
        case .same: "Same"
        case .separate: "Men & Women"
        }
    }

    var footer: String {
        switch self {
        case .none: "Athletes can still log times without a goal."
        case .same: "Men and women share one goal time."
        case .separate: "Men and women each get their own goal. Leave one blank for no goal."
        }
    }
}

extension SetDraft {
    /// What the goal settings mean for athletes, including the on-target window.
    var goalFooter: String {
        switch goalMode {
        case .none:
            return goalMode.footer
        case .same, .separate:
            return goalMode.footer + " A range like 17–18 counts 17.00 to 18.99; a single goal counts within 0.2s. Set On Target ± to use your own window."
        }
    }
}

/// The text fields for one goal time. Times are typed the way athletes enter them, e.g. "16.0" or "1:08.4".
struct TargetDraft: Equatable {
    var goalText = ""
    var maxText = ""
    var paceText = ""
    /// The coach's own on-target window, in seconds either side. Blank uses the standard one.
    var windowText = ""

    init() {}

    init(_ target: GroupTarget?) {
        guard let target else { return }
        goalText = TimeFormatting.compact(target.goalSeconds)
        maxText = target.goalMaxSeconds.map(TimeFormatting.compact) ?? ""
        paceText = target.pacePer100.map(TimeFormatting.compact) ?? ""
        windowText = target.windowSeconds.map(TimeFormatting.entry) ?? ""
    }

    var isValid: Bool {
        guard !goalText.isBlank else {
            // A range, pace, or window without a goal doesn't mean anything.
            return maxText.isBlank && paceText.isBlank && windowText.isBlank
        }
        guard let goal = TimeFormatting.parse(goalText) else { return false }
        if !maxText.isBlank {
            guard let max = TimeFormatting.parse(maxText), max > goal else { return false }
        }
        if !paceText.isBlank, TimeFormatting.parse(paceText) == nil {
            return false
        }
        if !windowText.isBlank, TimeFormatting.parse(windowText) == nil {
            return false
        }
        return true
    }

    /// The goal for a group, or `nil` when the goal is left blank.
    func target(for groupID: String?) -> GroupTarget? {
        guard let goal = TimeFormatting.parse(goalText) else { return nil }
        return GroupTarget(
            groupID: groupID,
            pacePer100: TimeFormatting.parse(paceText),
            goalSeconds: goal,
            goalMaxSeconds: TimeFormatting.parse(maxText),
            windowSeconds: TimeFormatting.parse(windowText)
        )
    }
}

/// An editable copy of a `WorkoutSet`, using text for the optional number fields.
struct SetDraft {
    var label = ""
    var setCount = 1
    var reps = 1
    var distanceText = ""
    var intensityText = ""
    var surface = ""
    var restText = ""
    var setRestText = ""
    var notes = ""
    var goalMode = GoalMode.none
    /// Faster than the goal counts as on target.
    var isPRDay = false
    var everyone = TargetDraft()
    var men = TargetDraft()
    var women = TargetDraft()

    init() {}

    init(from workoutSet: WorkoutSet) {
        label = workoutSet.label
        setCount = max(workoutSet.setCount, 1)
        reps = max(workoutSet.reps, 1)
        distanceText = workoutSet.distanceMeters.map(String.init) ?? ""
        intensityText = workoutSet.intensityPercent.map(String.init) ?? ""
        surface = workoutSet.surface
        restText = workoutSet.restSeconds > 0 ? TimeFormatting.rest(workoutSet.restSeconds) : ""
        setRestText = workoutSet.setRestSeconds > 0 ? TimeFormatting.rest(workoutSet.setRestSeconds) : ""
        notes = workoutSet.notes
        isPRDay = workoutSet.isPRDay

        let targets = workoutSet.targets
        let menTarget = targets.first { $0.groupID == TrainingGroup.men.id }
        let womenTarget = targets.first { $0.groupID == TrainingGroup.women.id }
        if menTarget != nil || womenTarget != nil {
            goalMode = .separate
            men = TargetDraft(menTarget)
            women = TargetDraft(womenTarget)
        } else if let shared = targets.first {
            goalMode = .same
            everyone = TargetDraft(shared)
        }
    }

    /// A set needs a distance, or a name for reps that don't have one.
    var hasDistanceOrName: Bool {
        !distanceText.isBlank || !label.isBlank
    }

    var isValid: Bool {
        guard hasDistanceOrName else { return false }
        let numbersValid = [distanceText, intensityText].allSatisfy { $0.isBlank || Int($0) != nil }
        let restValid = [restText, setRestText].allSatisfy { $0.isBlank || TimeFormatting.parse($0) != nil }
        let goalsValid = switch goalMode {
        case .none: true
        case .same: everyone.isValid
        case .separate: men.isValid && women.isValid
        }
        return numbersValid && restValid && goalsValid
    }

    func apply(to workoutSet: WorkoutSet) {
        workoutSet.label = label.trimmingCharacters(in: .whitespaces)
        workoutSet.setCount = setCount
        workoutSet.reps = reps
        workoutSet.distanceMeters = Int(distanceText)
        workoutSet.intensityPercent = Int(intensityText)
        workoutSet.surface = surface.trimmingCharacters(in: .whitespaces)
        workoutSet.restSeconds = Self.seconds(restText)
        workoutSet.setRestSeconds = setCount > 1 ? Self.seconds(setRestText) : 0
        workoutSet.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        workoutSet.isPRDay = isPRDay
        workoutSet.targets = switch goalMode {
        case .none: []
        case .same: [everyone.target(for: nil)].compactMap(\.self)
        case .separate: [men.target(for: TrainingGroup.men.id), women.target(for: TrainingGroup.women.id)].compactMap(\.self)
        }
    }

    /// Rest typed as "4:00" or "90", in whole seconds.
    private static func seconds(_ text: String) -> Int {
        TimeFormatting.parse(text).map { Int($0.rounded()) } ?? 0
    }
}

private extension String {
    var isBlank: Bool {
        trimmingCharacters(in: .whitespaces).isEmpty
    }
}

// MARK: - Fields

/// A whole-number field with a unit, e.g. "Distance ___ m".
private struct NumberField: View {
    let title: String
    let unit: String
    var prompt = "—"
    @Binding var text: String

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, text: $text, prompt: Text(prompt))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                Text(unit)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A time field typed like "4:00" or "16.5".
private struct TimeField: View {
    let title: String
    let prompt: String
    @Binding var text: String

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: $text, prompt: Text(prompt))
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
        }
    }
}

/// Goal, optional upper end of a range, and optional pace per 100m.
private struct TargetFields: View {
    var title: String?
    @Binding var target: TargetDraft

    var body: some View {
        if let title {
            Text(title)
                .font(.subheadline.weight(.semibold))
        }
        TimeField(title: "Goal", prompt: "e.g. 16.0", text: $target.goalText)
        TimeField(title: "Up To (Range)", prompt: "Optional", text: $target.maxText)
        TimeField(title: "Pace /100m", prompt: "Optional", text: $target.paceText)
        TimeField(title: "On Target ±", prompt: target.maxText.isBlank ? "0.2" : "Top second", text: $target.windowText)
    }
}

#Preview {
    let container = SampleData.previewContainer
    let workout = try? container.mainContext.fetch(
        FetchDescriptor<Workout>(predicate: #Predicate { $0.sessionNumber == 2 }, sortBy: [SortDescriptor(\.date)])
    ).first
    if let workout {
        SetEditorView(workout: workout, groupID: TrainingGroup.shortSprint.id, existing: workout.visibleSets(for: .sample).first)
            .modelContainer(container)
    }
}
