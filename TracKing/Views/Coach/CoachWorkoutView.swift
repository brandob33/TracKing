import SwiftUI
import SwiftData

/// The coach's Workout tab: the day's session as a Track Board for timing every group at once,
/// or as the full plan with warm-ups, drills, and notes.
struct CoachWorkoutView: View {
    @Query(sort: \Workout.date) private var workouts: [Workout]
    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @Query(sort: \Athlete.name) private var athletes: [Athlete]
    @Environment(TrackBoardModel.self) private var board
    @Environment(\.eventGroupNames) private var eventGroupNames
    @Environment(\.modelContext) private var modelContext
    @Environment(\.teamAccess) private var access

    @State private var date: Date
    @State private var mode = Mode.timing
    @State private var planSessionID: String?
    @State private var isCombining = false
    @State private var editing: EditPlanRoute?
    @State private var copyResult: String?

    enum Mode: String, CaseIterable {
        case timing = "Timing"
        case plan = "Plan"
        case results = "Results"
    }

    /// The views this coach can use: timing needs timing, results needs timing or results.
    private var modes: [Mode] {
        Mode.allCases.filter { mode in
            switch mode {
            case .timing: access.can(.timing)
            case .plan: true
            case .results: access.can(.timing) || access.can(.results)
            }
        }
    }

    private var shownMode: Mode {
        modes.contains(mode) ? mode : (modes.first ?? .plan)
    }

    private let calendar = Calendar.current

    init(initialDate: Date = .now) {
        _date = State(initialValue: Calendar.current.startOfDay(for: initialDate))
    }

    private var workout: Workout? {
        workouts.first { calendar.isDate($0.date, inSameDayAs: date) }
    }

    /// An empty session on the selected day, opened in Plan to fill in.
    private func addSession() {
        let day = PlannedDay(title: "Workout", units: [PlannedUnit(kind: .running, title: "Workout")])
        PlanScheduler.schedule(day, on: date, in: modelContext)
        mode = .plan
    }

    private var workoutDays: Set<Date> {
        Set(workouts.map { calendar.startOfDay(for: $0.date) })
    }

    /// Copies the week before the one showing onto this week, filling only empty days.
    private func copyLastWeek() {
        guard let lastWeek = calendar.date(byAdding: .day, value: -7, to: date) else { return }
        let copied = PlanScheduler.copyWeek(from: lastWeek, to: date, in: modelContext, calendar: calendar)
        let lastMonday = calendar.monday(onOrBefore: lastWeek).formatted(.dateTime.month(.abbreviated).day())
        if copied == 0 {
            copyResult = "Nothing to copy. Either the week of \(lastMonday) has no sessions, or every one of its days already has a session this week."
        } else {
            Haptics.success()
            copyResult = "Copied \(copied == 1 ? "1 session" : "\(copied) sessions") from the week of \(lastMonday). Days that already had a session were left alone. Edit any of them in Plan."
        }
    }

    var body: some View {
        let sessions = workout.map { GroupSession.all(in: $0, groups: groups, athletes: athletes) } ?? []

        NavigationStack {
            VStack(spacing: 0) {
                DayHeader(date: $date, workout: workout, workoutDays: workoutDays)
                    .padding(.horizontal, Space.screen)
                    .padding(.top, Space.s1)
                    .padding(.bottom, Space.s2)

                if let workout {
                    // Coaches who don't time see only the plan.
                    if modes.count > 1 {
                        ModeSwitcher(
                            selection: Binding(get: { shownMode }, set: { mode = $0 }),
                            options: modes,
                            title: \.rawValue
                        )
                        .padding(.horizontal, Space.screen)
                        .padding(.bottom, Space.s1)
                    }

                    ZStack {
                        switch shownMode {
                        case .timing:
                            TrackBoardView(workout: workout, sessions: sessions)
                                .transition(.settle)
                        case .plan:
                            planView(sessions: sessions)
                                .transition(.settle)
                        case .results:
                            CoachResultsPanel(workout: workout)
                                .transition(.settle)
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    ContentUnavailableView {
                        Label("No Session", systemImage: "calendar.badge.minus")
                    } description: {
                        Text(access.can(.plan)
                            ? "Add a session to plan this day, or add a week or workout from the Library to the calendar."
                            : "Nothing is planned for this day yet.")
                    } actions: {
                        if access.can(.plan) {
                            Button("Add Session", systemImage: "plus") {
                                withAnimation(Motion.page) { addSession() }
                            }
                            .buttonStyle(PrimaryButtonStyle())
                            .fixedSize()
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .transition(.settle)
                }
            }
            .animation(Motion.page, value: workout?.persistentModelID)
            .screenBackground()
            .navigationTitle("Today")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: SeriesRoute.self) { route in
                SeriesDetailView(name: route.name)
            }
            .navigationDestination(item: $editing) { route in
                GroupWorkoutEditor(group: route.group, workout: route.workout)
            }
            .toolbar {
                if access.can(.plan) {
                    ToolbarItem(placement: .primaryAction) {
                        Menu("Plan Options", systemImage: "ellipsis.circle") {
                            Button("Combine Groups", systemImage: "rectangle.stack.badge.plus") {
                                isCombining = true
                            }
                            .disabled(workout == nil)
                            Button("Copy Last Week Here", systemImage: "doc.on.doc") {
                                copyLastWeek()
                            }
                        }
                    }
                }
            }
            .alert("Copy Last Week", isPresented: Binding(get: { copyResult != nil }, set: { if !$0 { copyResult = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(copyResult ?? "")
            }
            .sheet(isPresented: $isCombining) {
                if let workout {
                    CombineGroupsSheet(workout: workout, groups: groups)
                }
            }
        }
        .onAppear { board.workoutTitle = workout?.title ?? "" }
        .onChange(of: date) { board.workoutTitle = workout?.title ?? "" }
    }

    /// Opens the plan editor for the group on screen. Combined groups each have their own
    /// plan, so the coach picks which one to edit.
    @ViewBuilder
    private func editPlanButton(for session: GroupSession) -> some View {
        let editable = access.can(.plan) ? groups.filter { session.groupIDs.contains($0.groupID) } : []
        if editable.count == 1 {
            Button("Edit Plan", systemImage: "pencil") {
                editing = EditPlanRoute(group: editable[0], workout: session.workout)
            }
        } else if editable.count > 1 {
            Menu("Edit Plan", systemImage: "pencil") {
                ForEach(editable) { group in
                    Button(group.name) {
                        editing = EditPlanRoute(group: group, workout: session.workout)
                    }
                }
            }
        }
    }

    /// The full plan for one group, picked from a menu, so warm-ups and notes are a tap away.
    @ViewBuilder
    private func planView(sessions: [GroupSession]) -> some View {
        let index = sessions.firstIndex { $0.id == planSessionID } ?? 0
        if sessions.indices.contains(index) {
            let session = sessions[index]
            VStack(spacing: 0) {
                HStack(spacing: Space.s1) {
                    Picker("Group", selection: Binding(get: { session.id }, set: { id in
                        withAnimation(Motion.page) { planSessionID = id }
                    })) {
                        ForEach(sessions) { Text($0.title(eventGroupNames: eventGroupNames)).tag($0.id) }
                    }
                    .pickerStyle(.menu)
                    .tint(.primary)
                    .font(.subheadline.weight(.semibold))
                    Spacer()
                    editPlanButton(for: session)
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, Space.screen)

                CoachGroupSessionView(
                    session: session,
                    restTimer: board.restBinding(for: session, label: session.label(colorIndex: session.colorIndex, eventGroupNames: eventGroupNames))
                ) { rep in
                    // Put the group on that rep and show the Track Board.
                    board.choose(rep, for: session)
                    mode = .timing
                }
                .id(session.id)
                .transition(.settle)
            }
        } else {
            ContentUnavailableView("No Groups", systemImage: "person.3", description: Text("No athletes are running in this session."))
                .frame(maxHeight: .infinity)
        }
    }
}

extension GroupSession {
    /// e.g. "Short Sprints + Short Hurdles", or a day group's name like "Brandon & Justin".
    func title(eventGroupNames: [String: String]) -> String {
        if isPersonal {
            return "Your Workout"
        }
        if let dayGroup {
            return dayGroup.name
        }
        return groupIDs.map { TrainingGroup.name(for: $0, eventGroupNames: eventGroupNames) }.joined(separator: " + ")
    }
}

/// Identifies one athlete's time field for one rep, for keyboard focus.
struct AthleteRepKey: Hashable {
    let rep: RepKey
    let athleteID: String
}

// MARK: - Header

/// The session's title and a week of days to pick from. Shared by the Workout and Results tabs.
/// The workout's name is the biggest thing; the date sits above it as a quiet label.
struct DayHeader: View {
    @Binding var date: Date
    let workout: Workout?
    /// Start-of-day dates that have a session, for the dots under the week.
    let workoutDays: Set<Date>

    private let calendar = Calendar.current

    private var dateline: String {
        let day = date.formatted(.dateTime.month(.abbreviated).day())
        return calendar.isDateInToday(date) ? "Today · \(day)" : "\(date.formatted(.dateTime.weekday(.wide))) · \(day)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(alignment: .center, spacing: Space.s1) {
                VStack(alignment: .leading, spacing: Space.half) {
                    Text(dateline)
                        .capsLabel(calendar.isDateInToday(date) ? Theme.accent : nil)
                        .contentTransition(.opacity)
                    Text(workout?.title ?? "No Session")
                        .font(.screenTitle)
                        .foregroundStyle(workout == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: Space.half)
                if calendar.isDateInToday(date) {
                    WeatherChip()
                }
                if let focus = workout?.week?.focus, !focus.isEmpty {
                    FocusBadge(text: focus)
                }
                if !calendar.isDateInToday(date) {
                    Button("Today") {
                        withAnimation(Motion.page) {
                            date = calendar.startOfDay(for: .now)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                    .transition(.opacity)
                }
            }
            WeekStrip(selectedDate: $date, workoutDays: workoutDays)
        }
        .frame(maxWidth: .infinity)
        .animation(Motion.page, value: date)
    }
}

/// Opens the editor for one group's part of a session.
struct EditPlanRoute: Hashable {
    let group: EventGroup
    let workout: Workout
}

/// A sheet for picking which groups run together this session.
private struct CombineGroupsSheet: View {
    let workout: Workout
    let groups: [EventGroup]

    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<String> = []

    var body: some View {
        NavigationStack {
            List(groups, selection: $selection) { group in
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name)
                    if let partners = partnerNames(for: group) {
                        Text("Now with \(partners)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tag(group.groupID)
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Combine Groups")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top) {
                Text("Pick the groups running the same workout on \(workout.date.formatted(.dateTime.weekday(.wide))). They'll share one timing screen, and everyone runs every set.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Combine") {
                        workout.combine(groups.map(\.groupID).filter { selection.contains($0) })
                        dismiss()
                    }
                    .disabled(selection.count < 2)
                }
            }
        }
    }

    /// The other groups this one is already combined with, if any.
    private func partnerNames(for group: EventGroup) -> String? {
        guard let combination = workout.groupCombinations.first(where: { $0.groupIDs.contains(group.groupID) }) else { return nil }
        let names = groups.filter { $0.groupID != group.groupID && combination.groupIDs.contains($0.groupID) }.map(\.name)
        return names.isEmpty ? nil : names.formatted(.list(type: .and))
    }
}

// MARK: - Plan

/// One group's whole plan for the day: warm-ups, drills, notes, and every set. Tapping a rep
/// shows its times, to fix one or send the rep back to the Track Board.
struct CoachGroupSessionView: View {
    let session: GroupSession
    @Binding var restTimer: RestTimer?
    /// Called when the coach wants to time a rep again on the Track Board.
    let onRetime: (RepRef) -> Void

    /// The rep whose times are showing.
    @State private var timingRep: TimingRep?

    private var workout: Workout { session.workout }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: Space.s1) {
                    Text(workout.date, format: .dateTime.weekday(.wide).month(.wide).day())
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tint)
                    Text(workout.title)
                        .font(.screenTitle)
                    HStack(spacing: Space.s2) {
                        if let startTime = session.startTime {
                            Label {
                                Text(startTime, format: .dateTime.hour().minute())
                            } icon: {
                                Image(systemName: "clock")
                            }
                        }
                        Label(session.athletes.count == 1 ? "1 athlete" : "\(session.athletes.count) athletes", systemImage: "person.2.fill")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, Space.half)
            }

            ForEach(workout.orderedUnits) { unit in
                UnitInfoSection(unit: unit, number: unit.order + 1, day: workout.date)

                ForEach(unit.orderedSets.filter { session.profile.canSee($0.groupID) }) { workoutSet in
                    CoachSetSection(
                        workoutSet: workoutSet,
                        athletes: session.athletes(for: workoutSet),
                        restTimer: $restTimer
                    ) { repNumber in
                        timingRep = TimingRep(workoutSet: workoutSet, repNumber: repNumber, athletes: session.athletes(for: workoutSet))
                    }
                }
            }
        }
        .appListStyle()
        // Unit notes and start times follow what these groups should see.
        .environment(\.athleteProfile, session.profile)
        .sheet(item: $timingRep) { rep in
            RepTimesSheet(workoutSet: rep.workoutSet, repNumber: rep.repNumber, athletes: rep.athletes) {
                onRetime(RepRef(set: rep.workoutSet, repNumber: rep.repNumber))
            }
        }
    }
}

/// One rep's times for everyone who ran it. Type over a time to fix it, clear it to remove
/// it, or send the rep back to the Track Board to time it again.
struct RepTimesSheet: View {
    let workoutSet: WorkoutSet
    let repNumber: Int
    let athletes: [Athlete]
    /// Leave out to hide "Time This Rep Again".
    var onRetime: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: AthleteRepKey?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if athletes.isEmpty {
                        Text("Nobody in this group runs this rep.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(athletes.enumerated()), id: \.offset) { index, athlete in
                        CoachTimeRow(
                            athlete: athlete,
                            workoutSet: workoutSet,
                            repNumber: repNumber,
                            focusKey: key(for: athlete),
                            nextFocusKey: index + 1 < athletes.count ? key(for: athletes[index + 1]) : nil,
                            focus: $focusedField
                        )
                    }
                } header: {
                    Text(workoutSet.summary)
                } footer: {
                    Text("Type over a time to fix it, or clear it to remove it. Changes save as you type.")
                }

                if let onRetime, !athletes.isEmpty {
                    Section {
                        Button("Time This Rep Again", systemImage: "stopwatch") {
                            onRetime()
                            dismiss()
                        }
                    } footer: {
                        Text("Opens the Track Board on this rep. New times replace the ones here.")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Rep \(repNumber) · \(workoutSet.repName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func key(for athlete: Athlete) -> AthleteRepKey {
        AthleteRepKey(rep: RepKey(setID: workoutSet.persistentModelID, repNumber: repNumber), athleteID: athlete.athleteID)
    }
}

/// The rep whose times are showing, and who ran it.
private struct TimingRep: Identifiable {
    let workoutSet: WorkoutSet
    let repNumber: Int
    let athletes: [Athlete]

    var id: RepKey {
        RepKey(setID: workoutSet.persistentModelID, repNumber: repNumber)
    }
}

// MARK: - Reps

/// A set's reps as rows. Each shows how many athletes have been timed and the rest after it;
/// tapping a rep shows its times.
private struct CoachSetSection: View {
    let workoutSet: WorkoutSet
    let athletes: [Athlete]
    @Binding var restTimer: RestTimer?
    let onTime: (Int) -> Void

    var body: some View {
        Section {
            ForEach(1...workoutSet.totalReps, id: \.self) { repNumber in
                CoachRepRow(
                    workoutSet: workoutSet,
                    repNumber: repNumber,
                    athletes: athletes,
                    restTimer: $restTimer
                ) {
                    onTime(repNumber)
                }
            }
        } header: {
            Text(workoutSet.summary)
        } footer: {
            if !workoutSet.notes.isEmpty {
                Text(workoutSet.notes)
            }
        }
    }
}

private struct CoachRepRow: View {
    let workoutSet: WorkoutSet
    let repNumber: Int
    let athletes: [Athlete]
    @Binding var restTimer: RestTimer?
    let onTime: () -> Void

    private var timedCount: Int {
        athletes.count { workoutSet.result(forRep: repNumber, athleteID: $0.athleteID) != nil }
    }

    private var restSeconds: Int {
        workoutSet.restSeconds(afterRep: repNumber)
    }

    var body: some View {
        let timed = timedCount
        let isDone = !athletes.isEmpty && timed == athletes.count

        HStack(spacing: Space.s2) {
            Button(action: onTime) {
                HStack(spacing: Space.s2) {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "stopwatch")
                        .font(.title2)
                        .foregroundStyle(isDone ? AnyShapeStyle(Theme.go) : AnyShapeStyle(.tint))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Rep \(repNumber) · \(workoutSet.repName)")
                            .fontWeight(.medium)
                        Text(status(timed: timed))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows this rep's times")

            if restSeconds > 0 {
                RestTimerButton(
                    key: RepKey(setID: workoutSet.persistentModelID, repNumber: repNumber),
                    seconds: restSeconds,
                    restTimer: $restTimer
                )
            }
        }
    }

    /// e.g. "Set 2 · 3 of 5 timed"
    private func status(timed: Int) -> String {
        let progress = athletes.isEmpty ? "No athletes" : timed == 0 ? "Not timed" : "\(timed) of \(athletes.count) timed"
        return workoutSet.setCount > 1 ? "Set \(workoutSet.setNumber(forRep: repNumber)) · \(progress)" : progress
    }
}

/// An athlete's name and goal for this rep, and a field for the coach to type their time.
struct CoachTimeRow: View {
    let athlete: Athlete
    let workoutSet: WorkoutSet
    let repNumber: Int
    let focusKey: AthleteRepKey
    let nextFocusKey: AthleteRepKey?
    var focus: FocusState<AthleteRepKey?>.Binding

    @Environment(\.modelContext) private var modelContext
    @State private var text = ""

    /// The athlete's own goal, e.g. the men's or women's time.
    private var target: RepGoal? {
        workoutSet.goal(for: athlete.profile)
    }

    private var comparison: GoalComparison? {
        guard let target, let seconds = TimeFormatting.parse(text) else { return nil }
        return target.compare(seconds)
    }

    var body: some View {
        HStack(spacing: Space.s1 + Space.half) {
            VStack(alignment: .leading, spacing: 2) {
                Text(athlete.name.isEmpty ? "Unnamed Athlete" : athlete.name)
                    .fontWeight(.medium)
                if let target {
                    Text("Goal \(target.text)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let comparison {
                ComparisonIcon(comparison: comparison)
            }
            TextField(
                "\(athlete.name) time",
                text: $text,
                prompt: Text(target?.text ?? "Time")
            )
            .keyboardType(.numbersAndPunctuation)
            .submitLabel(nextFocusKey == nil ? .done : .next)
            .multilineTextAlignment(.center)
            .monospacedDigit()
            .focused(focus, equals: focusKey)
            .onSubmit { focus.wrappedValue = nextFocusKey }
            .frame(width: 88)
            .padding(.vertical, Space.s1)
            .sunkenSurface()
        }
        .onAppear {
            if let result = workoutSet.result(forRep: repNumber, athleteID: athlete.athleteID) {
                text = TimeFormatting.entry(result.seconds)
            }
        }
        .onChange(of: text) { _, newValue in
            workoutSet.logTime(newValue, rep: repNumber, athleteID: athlete.athleteID, byCoach: true, in: modelContext)
        }
    }
}

/// A small marker for how a logged time compares to the goal.
struct ComparisonIcon: View {
    let comparison: GoalComparison

    var body: some View {
        switch comparison {
        case .faster:
            // Ahead of pace is off pace, the same color as behind; the arrow points down.
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Theme.rest)
                .accessibilityLabel("Ahead of pace")
        case .onTarget:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.go)
                .accessibilityLabel("On target")
        case .slower:
            Image(systemName: "arrow.up.circle.fill")
                .foregroundStyle(Theme.rest)
                .accessibilityLabel("Behind pace")
        }
    }
}

#Preview {
    CoachWorkoutView()
        .environment(TrackBoardModel())
        .modelContainer(SampleData.previewContainer)
}
