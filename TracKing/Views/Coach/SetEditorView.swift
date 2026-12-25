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
        _draft = State(initialValue: existing.flatMap { $0.isGone ? nil : SetDraft(from: $0) } ?? SetDraft())
    }

    var body: some View {
        if workout.isGone || existing?.isGone == true {
            RemovedView()
        } else {
            liveBody
        }
    }

    @ViewBuilder
    private var liveBody: some View {
        NavigationStack {
            Form { Group {
                SetDraftSections(draft: $draft)
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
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
            NumberField(title: "Distance", unit: "m", prompt: draft.label.isBlank ? "Required" : "—", text: $draft.distanceText)
            Stepper("Reps: \(draft.reps)", value: $draft.reps, in: 1...50)
            Stepper("Sets: \(draft.setCount)", value: $draft.setCount, in: 1...20)
        } header: {
            Text("Reps")
        }

        Section {
            TimeField(title: "Between Reps", prompt: "e.g. 4:00", text: $draft.restText)
            if draft.setCount > 1 {
                TimeField(title: "Between Sets", prompt: "e.g. 8:00", text: $draft.setRestText)
            }
        } header: {
            Text("Rest · Optional")
        }

        Section {
            TargetFields(target: $draft.men)
        } header: {
            Text("Goal Times · Men · Optional")
        }

        Section {
            Button("Copy Men's Goals to Women", systemImage: "arrow.down.doc") {
                draft.women = draft.men
            }
            .disabled(draft.men == TargetDraft() || draft.women == draft.men)
            TargetFields(target: $draft.women)
        } header: {
            Text("Goal Times · Women · Optional")
        }

        if draft.hasGoal {
            Section {
                Toggle(isOn: $draft.isPRDay) {
                    InfoLabel(title: "PR Day", info: "Turn on when you want athletes to beat the goal. Reps faster than the goal count as on target instead of off pace.")
                }
            }
        }

        Section {
            NumberField(title: "Intensity", unit: "%", prompt: "e.g. 85", text: $draft.intensityText)
            TextField("Notes", text: $draft.notes, axis: .vertical)
                .lineLimit(1...6)
        } header: {
            Text("Details · Optional")
        } footer: {
            Text("For a percentage workout, set Intensity and leave the goal times blank.")
        }
    }
}

// MARK: - Draft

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
    /// Faster than the goal counts as on target.
    var isPRDay = false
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
            men = TargetDraft(menTarget)
            women = TargetDraft(womenTarget)
        } else if let shared = targets.first {
            // One goal for everyone fills both boxes.
            men = TargetDraft(shared)
            women = TargetDraft(shared)
        }
    }

    /// Whether men or women have a goal time.
    var hasGoal: Bool {
        !men.goalText.isBlank || !women.goalText.isBlank
    }

    /// A set needs a distance, or a name for reps that don't have one.
    var hasDistanceOrName: Bool {
        !distanceText.isBlank || !label.isBlank
    }

    var isValid: Bool {
        guard hasDistanceOrName else { return false }
        let numbersValid = [distanceText, intensityText].allSatisfy { $0.isBlank || Int($0) != nil }
        let restValid = [restText, setRestText].allSatisfy { $0.isBlank || TimeFormatting.parse($0) != nil }
        return numbersValid && restValid && men.isValid && women.isValid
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
        workoutSet.isPRDay = hasGoal && isPRDay
        // The same goal in both boxes is saved once, for everyone.
        workoutSet.targets = men == women
            ? [men.target(for: nil)].compactMap(\.self)
            : [men.target(for: TrainingGroup.men.id), women.target(for: TrainingGroup.women.id)].compactMap(\.self)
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
    var info: String? = nil
    let prompt: String
    @Binding var text: String

    var body: some View {
        LabeledContent {
            TextField(title, text: $text, prompt: Text(prompt))
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
        } label: {
            if let info {
                InfoLabel(title: title, info: info)
            } else {
                Text(title)
            }
        }
    }
}

/// Goal, optional upper end of a range, optional pace per 100m, and the on-target window.
private struct TargetFields: View {
    @Binding var target: TargetDraft

    var body: some View {
        TimeField(title: "Goal", prompt: "e.g. 16.0", text: $target.goalText)
        TimeField(
            title: "Up To (Range)",
            info: "Makes the goal a range. Goal 17 up to 18 counts anything from 17.00 to 18.99 as on target.",
            prompt: "Optional",
            text: $target.maxText
        )
        TimeField(
            title: "Pace /100m",
            info: "For longer reps: the pace per 100m athletes should hold, e.g. 16.0 for a 300m in 48.0.",
            prompt: "Optional",
            text: $target.paceText
        )
        TimeField(
            title: "On Target ±",
            info: "How close to the goal counts as on target, in seconds either side. Leave blank for 0.2s, or the top second of a range.",
            prompt: target.maxText.isBlank ? "0.2" : "Top second",
            text: $target.windowText
        )
    }
}

/// A field's name with an ⓘ the coach can tap for a short explanation.
struct InfoLabel: View {
    let title: String
    let info: String

    @State private var isShowingInfo = false

    var body: some View {
        HStack(spacing: 6) {
            // The label keeps its full width; the field next to it shrinks instead.
            Text(title)
                .lineLimit(1)
                .fixedSize()
            Button {
                isShowingInfo = true
            } label: {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("About \(title)")
            .popover(isPresented: $isShowingInfo) {
                // A fixed width, then as tall as the text needs, so no line is cut off.
                Text(info)
                    .font(.callout)
                    .lineLimit(nil)
                    .multilineTextAlignment(.leading)
                    .frame(width: 260, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .presentationCompactAdaptation(.popover)
            }
        }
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
