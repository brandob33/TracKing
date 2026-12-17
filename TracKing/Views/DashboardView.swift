import SwiftUI
import SwiftData

/// The athlete's home: the picked day's workout first (today by default) with a Start button,
/// a week of days to move between, and that week's plan info. The ••• on the week strip
/// opens a full month calendar.
struct DashboardView: View {
    @Query(sort: \Workout.date) private var workouts: [Workout]
    @Query(sort: \TrainingWeek.startDate) private var weeks: [TrainingWeek]
    @Environment(\.athleteProfile) private var profile
    @State private var selectedDate: Date = Calendar.current.startOfDay(for: .now)

    private let calendar = Calendar.current

    private var workoutDays: Set<Date> {
        Set(workouts.map { calendar.startOfDay(for: $0.date) })
    }

    private var selectedDayWorkouts: [Workout] {
        workouts.filter { calendar.isDate($0.date, inSameDayAs: selectedDate) }
    }

    private var selectedWeek: TrainingWeek? {
        weeks.first { $0.contains(selectedDate) }
    }

    private var isToday: Bool {
        calendar.isDateInToday(selectedDate)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s3) {
                    greeting

                    RosterClaimCard()

                    WeekStrip(selectedDate: $selectedDate, workoutDays: workoutDays)

                    VStack(alignment: .leading, spacing: Space.s2) {
                        selectedDaySection
                    }
                    .id(selectedDate)
                    .transition(.settle)

                    if let selectedWeek {
                        VStack(alignment: .leading, spacing: Space.s1) {
                            SectionHeader("This Week")
                            WeekCard(week: selectedWeek)
                        }
                        .transition(.settle)
                    }
                }
                .padding(.horizontal, Space.screen)
                .padding(.top, Space.s1)
                .padding(.bottom, Space.s4)
                .animation(Motion.page, value: selectedDate)
            }
            .scrollIndicators(.hidden)
            .screenBackground()
            .navigationTitle(isToday ? "Today" : selectedDate.formatted(.dateTime.weekday(.wide)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Today") {
                        withAnimation(Motion.page) {
                            selectedDate = calendar.startOfDay(for: .now)
                        }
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
        HStack(alignment: .center, spacing: Space.s2) {
            VStack(alignment: .leading, spacing: Space.half) {
                Text(selectedDate, format: .dateTime.weekday(.wide).month(.wide).day())
                    .capsLabel(isToday ? Theme.accent : nil)
                    .contentTransition(.opacity)
                Text(firstName.isEmpty ? "Your Training" : "Hi, \(firstName)")
                    .font(.display)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Space.s1)
            if isToday {
                WeatherChip()
            }
        }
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
            .padding(.vertical, Space.s2)
            .cardSurface()
        } else {
            ForEach(selectedDayWorkouts) { workout in
                NavigationLink(value: workout) {
                    WorkoutCard(workout: workout)
                }
                .buttonStyle(PressableStyle())
            }
        }
    }
}

/// A session on the athlete's home: its start time, numbered units, how much is logged, and
/// a Start button. The whole card opens the workout.
struct WorkoutCard: View {
    let workout: Workout

    @Environment(\.athleteProfile) private var profile

    var body: some View {
        let totalReps = workout.visibleSets(for: profile).reduce(0) { $0 + $1.totalReps }
        let loggedReps = workout.loggedRepCount(for: profile)
        let isDone = totalReps > 0 && loggedReps >= totalReps
        let action = totalReps == 0 ? "Open" : isDone ? "Review" : loggedReps == 0 ? "Start" : "Continue"

        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(spacing: Space.s1) {
                Text("Session \(workout.sessionNumber)")
                    .capsLabel()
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

            VStack(alignment: .leading, spacing: Space.s1 + Space.half) {
                ForEach(workout.orderedUnits) { unit in
                    HStack(alignment: .firstTextBaseline, spacing: Space.s1 + Space.half) {
                        Image(systemName: unit.kind.systemImage)
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Space.half / 2) {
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
                VStack(alignment: .leading, spacing: Space.s1) {
                    ProgressBar(value: Double(min(loggedReps, totalReps)) / Double(totalReps))
                    Text(isDone ? "All \(totalReps) reps logged" : "\(loggedReps) of \(totalReps) reps logged")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            // The card's one loud thing: the accent button, until the workout is done.
            Label(action, systemImage: isDone ? "checkmark" : "play.fill")
                .font(.headline)
                .foregroundStyle(isDone ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.white))
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(isDone ? Theme.sunken : Theme.accentFill, in: .rect(cornerRadius: Theme.buttonRadius, style: .continuous))
        }
        .padding(Space.card)
        .cardSurface()
        .contentShape(.rect(cornerRadius: Theme.cardRadius))
    }
}

/// The week's plan info from the top of the coach's sheet, plus coach contact.
struct WeekCard: View {
    let week: TrainingWeek

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            HStack {
                Text(week.teamName)
                    .font(.cardTitle)
                Spacer()
                if !week.focus.isEmpty {
                    FocusBadge(text: week.focus)
                }
            }
            Text(week.cycleSummary)
                .font(.subheadline)
            Text("Week of \(week.startDate.formatted(.dateTime.month(.abbreviated).day()))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if !week.notes.isEmpty {
                Text(week.notes)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}

/// A thin, rounded progress bar: ink on a soft grey track, the accent once it's full.
struct ProgressBar: View {
    /// From 0 to 1.
    let value: Double

    var body: some View {
        let clamped = max(0, min(1, value))
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.sunken)
                Capsule()
                    .fill(clamped >= 1 ? Theme.accent : Theme.ink)
                    .frame(width: proxy.size.width * clamped)
            }
        }
        .frame(height: 6)
        .animation(Motion.state, value: clamped)
        .accessibilityElement()
        .accessibilityValue(Text(clamped, format: .percent.precision(.fractionLength(0))))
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
