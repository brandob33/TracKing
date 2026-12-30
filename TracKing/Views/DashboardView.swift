import SwiftUI
import SwiftData

/// The athlete's home: the picked day's workout first (today by default) with a Start button,
/// a week of days to move between, and that week's plan info. The ••• on the week strip
/// opens a full month calendar.
struct DashboardView: View {
    @Query(sort: \Workout.date) private var workouts: [Workout]
    @Query(sort: \TrainingWeek.startDate) private var weeks: [TrainingWeek]
    @Environment(\.athleteProfile) private var profile
    @Environment(\.isViewOnly) private var isViewOnly
    @State private var selectedDate: Date = Calendar.current.startOfDay(for: .now)

    private let calendar = Calendar.current

    private var workoutDays: Set<Date> {
        Set(workouts.withoutGone.map { calendar.startOfDay(for: $0.date) })
    }

    private var selectedDayWorkouts: [Workout] {
        workouts.filter { !$0.isGone && calendar.isDate($0.date, inSameDayAs: selectedDate) }
    }

    private var selectedWeek: TrainingWeek? {
        weeks.first { !$0.isGone && $0.contains(selectedDate) }
    }

    private var isToday: Bool {
        calendar.isDateInToday(selectedDate)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    greeting

                    RosterClaimCard()

                    GroupPickCard()

                    WeekStrip(selectedDate: $selectedDate, workoutDays: workoutDays)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 6)
                        .cardSurface()

                    selectedDaySection

                    if let selectedWeek {
                        WeekCard(week: selectedWeek)
                    }
                }
                .padding()
            }
            .background(Color.screenBackground)
            .navigationTitle(isToday ? "Today" : selectedDate.formatted(.dateTime.weekday(.wide)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Today") {
                        selectedDate = calendar.startOfDay(for: .now)
                    }
                    .disabled(isToday)
                }
            }
            .navigationDestination(for: Workout.self) { workout in
                AthleteWorkoutView(workout: workout)
            }
        }
    }

    private var greeting: some View {
        HStack(spacing: 12) {
            LogoMark(size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(greetingText)
                    .font(.screenTitle)
                Text(selectedDate, format: .dateTime.weekday(.wide).month(.wide).day())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if isToday {
                WeatherChip()
            }
        }
    }

    /// Parents see whose training it is, since it isn't their own.
    private var greetingText: String {
        if firstName.isEmpty { return isViewOnly ? "Training" : "Your Training" }
        return isViewOnly ? "\(firstName)'s Training" : "Hi, \(firstName)"
    }

    private var firstName: String {
        profile.name.split(separator: " ").first.map(String.init) ?? ""
    }

    @ViewBuilder
    private var selectedDaySection: some View {
        if selectedDayWorkouts.isEmpty {
            ContentUnavailableView(
                "Rest Day",
                systemImage: "bed.double.fill",
                description: Text("No workout is scheduled for this day.")
            )
            .frame(maxWidth: .infinity)
            .padding(.vertical)
            .cardSurface()
        } else {
            ForEach(selectedDayWorkouts) { workout in
                NavigationLink(value: workout) {
                    WorkoutCard(workout: workout)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// A session on the athlete's home: its start time, numbered units, how much is logged, and
/// a Start button. The whole card opens the workout.
struct WorkoutCard: View {
    let workout: Workout

    @Environment(\.athleteProfile) private var profile
    @Environment(\.isViewOnly) private var isViewOnly

    var body: some View {
        if !workout.isGone { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
        let totalReps = workout.visibleSets(for: profile).reduce(0) { $0 + $1.totalReps }
        let loggedReps = workout.loggedRepCount(for: profile)
        let isDone = totalReps > 0 && loggedReps >= totalReps
        let action = isViewOnly ? "View" : totalReps == 0 ? "Open" : isDone ? "Review" : loggedReps == 0 ? "Start" : "Continue"

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Session \(workout.sessionNumber)")
                    .capsLabel(Theme.blue)
                if let focus = workout.week?.focus, !focus.isEmpty {
                    FocusBadge(text: focus)
                }
                Spacer()
                if let startTime = workout.startTime(for: profile) {
                    Label {
                        Text(startTime, format: .dateTime.hour().minute())
                    } icon: {
                        Image(systemName: "clock")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                }
            }

            Text(workout.title)
                .font(.screenTitle)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(workout.orderedUnits) { unit in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: unit.kind.systemImage)
                            .foregroundStyle(.tint)
                            .frame(width: 20)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(unit.title)
                                .fontWeight(.medium)
                            let sets = unit.orderedSets.filter { profile.canSee($0.groupID) }
                            if !sets.isEmpty {
                                Text(sets.map(\.repsAndDistance).joined(separator: ", "))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .font(.subheadline)

            if totalReps > 0 {
                ProgressView(value: Double(min(loggedReps, totalReps)), total: Double(totalReps))
                    .tint(isDone ? Theme.go : Theme.blue)
            }

            HStack {
                if totalReps > 0 {
                    Text(isDone ? "All \(totalReps) reps logged" : "\(loggedReps) of \(totalReps) reps logged")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Label(action, systemImage: isDone ? "checkmark" : isViewOnly ? "eye.fill" : "play.fill")
                .font(.cardTitle)
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(isDone || isViewOnly ? Theme.finishFill : Theme.goFill, in: .capsule)
            }
        }
        .padding()
        .cardSurface()
        .contentShape(.rect(cornerRadius: Theme.cardRadius))
    }
}

/// The week's plan info from the top of the coach's sheet, plus coach contact.
struct WeekCard: View {
    let week: TrainingWeek

    var body: some View {
        if !week.isGone { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                // Weeks made by adding a session have no team name or cycle.
                Text(week.teamName.isEmpty ? "Training Week" : week.teamName)
                    .font(.cardTitle)
                Spacer()
                if !week.focus.isEmpty {
                    FocusBadge(text: week.focus)
                }
            }
            if !week.cycleSummary.isEmpty {
                Text(week.cycleSummary)
                    .font(.subheadline)
            }
            Text("Week of \(week.startDate.formatted(.dateTime.month(.abbreviated).day()))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if !week.notes.isEmpty {
                Text(week.notes)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}

extension Color {
    /// The screen behind cards. See `Theme.screen`.
    static let screenBackground = Theme.screen
    /// Cards. See `Theme.card`.
    static let cardBackground = Theme.card
}

#Preview {
    DashboardView()
        .modelContainer(SampleData.previewContainer)
}
