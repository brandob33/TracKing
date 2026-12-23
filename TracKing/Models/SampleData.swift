import Foundation
import SwiftData

/// Sample data modeled on a real weekly plan, for previews and demo mode.
enum SampleData {
    static let modelTypes: [any PersistentModel.Type] = [TrainingWeek.self, Workout.self, RoutineSeries.self, Athlete.self, EventGroup.self, WorkoutTemplate.self, WeekTemplate.self, WorkoutCheckIn.self]

    /// Demo mode: the sample team, plan, and warm-ups, kept on this phone only. On in debug builds
    /// run with the launch argument `-DemoData YES` (Edit Scheme > Run > Arguments); always off in
    /// TestFlight and App Store builds. Team sync is paused in demo mode, so the sample plan never
    /// reaches a real team.
    static var isDemo: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "DemoData") || isAppStoreDemo
        #else
        false
        #endif
    }

    /// App Store demo: demo mode with a made-up team for App Store screenshots and the preview
    /// video. Debug builds run with `-AppStoreDemo YES` (the "TracKing App Store Demo" scheme).
    /// It seeds only into an empty install, so delete the app (or erase the simulator) first.
    static var isAppStoreDemo: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "AppStoreDemo")
        #else
        false
        #endif
    }

    /// Sets up a new install. Real installs start with only the default event groups; the roster
    /// and plan come from the team in Firestore. Demo mode adds the sample team.
    @MainActor
    static func seedIfNeeded(_ context: ModelContext) {
        // Checked separately so installs from before event groups existed still get them.
        let groupCount = (try? context.fetchCount(FetchDescriptor<EventGroup>())) ?? 0
        if groupCount == 0 {
            EventGroup.defaults().forEach { context.insert($0) }
        }

        guard isDemo else { return }
        if isAppStoreDemo {
            AppStoreDemo.seedIfNeeded(context)
            return
        }
        let rosterCount = (try? context.fetchCount(FetchDescriptor<Athlete>(predicate: #Predicate { !$0.isDeviceUser }))) ?? 0
        if rosterCount == 0 {
            roster().forEach { context.insert($0) }
        }
        let routineCount = (try? context.fetchCount(FetchDescriptor<RoutineSeries>())) ?? 0
        if routineCount == 0 {
            seriesLibrary().forEach { context.insert($0) }
        }
        let workoutCount = (try? context.fetchCount(FetchDescriptor<Workout>())) ?? 0
        if workoutCount == 0 {
            makeWeeks().forEach { context.insert($0) }
            logPracticeHistory(in: context)
        }
    }

    /// An in-memory container populated with sample data for previews.
    @MainActor
    static let previewContainer: ModelContainer = {
        do {
            let container = try ModelContainer(
                for: Schema(modelTypes),
                configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
            insertAll(into: container.mainContext)
            return container
        } catch {
            fatalError("Failed to create preview container: \(error)")
        }
    }()

    @MainActor
    private static func insertAll(into context: ModelContext) {
        EventGroup.defaults().forEach { context.insert($0) }
        roster().forEach { context.insert($0) }
        seriesLibrary().forEach { context.insert($0) }
        makeWeeks().forEach { context.insert($0) }
        logPracticeHistory(in: context)
    }

    /// The roster athlete the athlete view shows in demo mode.
    static var demoAthleteName: String {
        isAppStoreDemo ? AppStoreDemo.athleteName : "Brandon"
    }

    /// Teammates for the coach to time, until athletes sign in with their own accounts.
    static func roster() -> [Athlete] {
        let men = TrainingGroup.men.id
        let women = TrainingGroup.women.id
        return [
            Athlete(name: "Justin", genderGroupID: men, eventGroupID: TrainingGroup.shortSprint.id),
            Athlete(name: "Brandon", genderGroupID: men, eventGroupID: TrainingGroup.shortSprint.id),
            Athlete(name: "Marcus", genderGroupID: men, eventGroupID: TrainingGroup.shortSprint.id),
            Athlete(name: "Sara", genderGroupID: women, eventGroupID: TrainingGroup.shortSprint.id),
            Athlete(name: "Jordan", genderGroupID: women, eventGroupID: TrainingGroup.shortSprint.id),
            Athlete(name: "Macaria", genderGroupID: women, eventGroupID: TrainingGroup.longSprint.id),
            Athlete(name: "Devon", genderGroupID: men, eventGroupID: TrainingGroup.longSprint.id),
            Athlete(name: "Ava", genderGroupID: women, eventGroupID: TrainingGroup.shortHurdles.id),
            Athlete(name: "Tyler", genderGroupID: men, eventGroupID: TrainingGroup.longHurdles.id),
        ]
    }

    // MARK: - Weeks

    /// Four weeks back through next week, all using the same plan, so Analytics has history.
    static func makeWeeks(around referenceDate: Date = .now, calendar: Calendar = .current) -> [TrainingWeek] {
        let today = calendar.startOfDay(for: referenceDate)
        // Monday is weekday 2 in the Gregorian calendar.
        let daysSinceMonday = (calendar.component(.weekday, from: today) - 2 + 7) % 7
        guard let thisMonday = calendar.date(byAdding: .day, value: -daysSinceMonday, to: today) else { return [] }

        return (-4...1).compactMap { weekOffset in
            guard let monday = calendar.date(byAdding: .weekOfYear, value: weekOffset, to: thisMonday) else { return nil }
            let week = TrainingWeek(
                startDate: monday,
                teamName: "UCI SPR + HUR",
                season: "26-27",
                phase: "General Prep",
                mesocycle: 4,
                microcycle: 4 + weekOffset,
                focus: weekOffset == 0 ? "Deload" : "",
                notes: "Sundays: Rest"
            )
            week.workouts = makeSessions(startingOn: monday, calendar: calendar)
            return week
        }
    }

    // MARK: - Practice history

    /// Fills past sessions with times and check-ins for the sample roster, so Analytics and
    /// Results have something to show. Athletes get a little faster each week and a little
    /// slower each rep, with some day-to-day noise. Seeded, so previews look the same each run.
    @MainActor
    static func logPracticeHistory(in context: ModelContext, now: Date = .now, before cutoff: Date? = nil) {
        let athletes = ((try? context.fetch(FetchDescriptor<Athlete>())) ?? []).filter { !$0.isDeviceUser }
        let workouts = ((try? context.fetch(FetchDescriptor<Workout>(sortBy: [SortDescriptor(\.date)]))) ?? [])
            .filter { $0.date < (cutoff ?? now) }
        guard let firstDay = workouts.first?.date else { return }
        var random = SeededRandom(seed: 26)
        let methods: [TimingMethod] = [.coachStopwatch, .coachStopwatch, .coachStopwatch, .typed, .selfTimed]
        var latest: [String: WorkoutCheckIn] = [:]
        let notes = ["Hamstring felt tight on the last rep.", "Felt fast today!", "Shins a little sore.", "Didn't sleep much.", ""]

        for workout in workouts {
            let weeksIn = workout.date.timeIntervalSince(firstDay) / (7 * 86_400)
            for (index, athlete) in athletes.enumerated() {
                let profile = athlete.profile
                // Each athlete is a bit faster or slower than the goal, and improves about 0.6% a week.
                let ability = 1 + Double(index % 5 - 2) * 0.015
                let progress = 1 - weeksIn * 0.006
                var loggedAny = false

                for workoutSet in workout.visibleSets(for: profile) {
                    guard let meters = workoutSet.distanceMeters else { continue }
                    let base = baseSeconds(for: workoutSet, meters: meters, profile: profile)
                    for rep in 1...workoutSet.totalReps {
                        let fatigue = 1 + Double(rep - 1) * 0.004
                        let noise = 1 + random.next(in: -0.02...0.02)
                        let method = methods[random.nextInt(methods.count)]
                        let result = RepResult(
                            repNumber: rep,
                            seconds: ((base * ability * progress * fatigue * noise) * 100).rounded() / 100,
                            athleteID: athlete.athleteID,
                            loggedByCoach: method == .coachStopwatch,
                            timingMethod: method,
                            loggedAt: workout.date.addingTimeInterval(Double(rep) * 240)
                        )
                        workoutSet.results.append(result)
                        loggedAny = true
                    }
                }

                // Most athletes check in after timed days, and some after the rest.
                guard random.next(in: 0...1) < (loggedAny ? 0.85 : 0.4) else { continue }
                let feel = min(10, max(1, 7 + random.nextInt(5) - 2 - (weeksIn > 3 ? 1 : 0)))
                let soreness = min(10, max(1, (loggedAny ? 5 : 3) + random.nextInt(4) - 1))
                let note = random.next(in: 0...1) < 0.25 ? notes[random.nextInt(notes.count)] : ""
                let checkIn = WorkoutCheckIn(
                    workoutID: workout.syncID,
                    day: workout.date,
                    athleteID: athlete.athleteID,
                    feel: feel,
                    soreness: soreness,
                    note: note,
                    updatedAt: workout.date.addingTimeInterval(3 * 3600)
                )
                context.insert(checkIn)
                latest[athlete.athleteID] = checkIn
            }
        }

        // Two athletes the coach should hear about, so the check-ins page has something to show.
        for athlete in athletes {
            guard let checkIn = latest[athlete.athleteID] else { continue }
            switch athlete.name {
            case "Marcus":
                checkIn.soreness = 8
                checkIn.note = "Left calf is really tight."
            case "Ava", "Chloe":
                checkIn.feel = 3
                checkIn.note = "Didn't sleep much, exams this week."
            default:
                break
            }
        }
    }

    /// The time a rep is aimed at: the middle of the coach's goal, or a typical time for the
    /// distance when there's no goal.
    fileprivate static func baseSeconds(for workoutSet: WorkoutSet, meters: Int, profile: AthleteProfile) -> Double {
        if let goal = workoutSet.goal(for: profile) {
            return (goal.low + goal.high) / 2
        }
        let isWoman = profile.groupIDs.contains(women)
        let per100 = meters <= 60 ? (isWoman ? 14.6 : 13.2) : (isWoman ? 15.5 : 14.0)
        return Double(meters) / 100 * per100
    }

    /// A small seeded random generator (SplitMix64).
    fileprivate struct SeededRandom {
        var state: UInt64
        init(seed: UInt64) { state = seed }

        mutating func nextRaw() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }

        mutating func next(in range: ClosedRange<Double>) -> Double {
            let unit = Double(nextRaw() >> 11) / Double(1 << 53)
            return range.lowerBound + unit * (range.upperBound - range.lowerBound)
        }

        mutating func nextInt(_ upperBound: Int) -> Int {
            Int(nextRaw() % UInt64(upperBound))
        }
    }

    /// Monday through Saturday sessions. Sunday is a rest day, so it has no workout.
    private static func makeSessions(startingOn monday: Date, calendar: Calendar) -> [Workout] {
        let builders = [monday1, tuesday2, wednesday3, thursday4, friday5, saturday6]
        return builders.enumerated().compactMap { offset, build in
            guard let day = calendar.date(byAdding: .day, value: offset, to: monday),
                  let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) else { return nil }
            return build(noon)
        }
    }

    // MARK: - Shared units

    private static let men = TrainingGroup.men.id
    private static let women = TrainingGroup.women.id
    private static let shortHurdles = TrainingGroup.shortHurdles.id
    private static let longHurdles = TrainingGroup.longHurdles.id
    private static let shortSprint = TrainingGroup.shortSprint.id
    private static let longSprint = TrainingGroup.longSprint.id

    private static func nutritionAndSleep(order: Int) -> WorkoutUnit {
        WorkoutUnit(order: order, kind: .lifestyle, title: "Quality Nutrition + Quality Sleep")
    }

    private static func liftWeights(order: Int) -> WorkoutUnit {
        WorkoutUnit(order: order, kind: .strength, title: "Lift Weights")
    }

    private static func rollOutAndIceBath(order: Int) -> WorkoutUnit {
        WorkoutUnit(order: order, kind: .recovery, title: "Roll Out + Ice Bath", details: "Roll out for 15 minutes, then ice bath.")
    }

    // MARK: - Sessions

    fileprivate static func monday1(_ date: Date) -> Workout {
        Workout(date: date, sessionNumber: 1, title: "Acceleration Development", units: [
            WorkoutUnit(
                order: 0, kind: .warmUp, title: "Warm Up",
                details: "BRING SPIKES (Finesse only, or spikes from your former school). Sprint Drills A: omit the last 2 drills and implement Accel Sprint Drills A.",
                seriesNames: ["Band Series 1", "Warm Up Series A", "Sprint Drills A", "Accel Sprint Drills A"],
                startTimes: [GroupStartTime(hour: 13, minute: 30)]
            ),
            WorkoutUnit(
                order: 1, kind: .running, title: "Acceleration Development",
                groupNotes: [
                    GroupNote(groupID: shortHurdles, text: "Hurdlers = above (6 accels) + drills."),
                    GroupNote(groupID: longHurdles, text: "Hurdlers = above (6 accels) + drills."),
                    GroupNote(groupID: TrainingGroup.athlete("Macaria").id, text: "Drills specific to HJ."),
                ],
                sets: [
                    WorkoutSet(order: 0, label: "Accelerations", reps: 8),
                    WorkoutSet(
                        order: 1, reps: 4, distanceMeters: 35, restSeconds: 240,
                        targets: [
                            GroupTarget(groupID: men, goalSeconds: 4.5),
                            GroupTarget(groupID: women, goalSeconds: 5.0),
                        ]
                    ),
                ]
            ),
            WorkoutUnit(order: 2, kind: .coolDown, title: "Cool Down", seriesNames: ["Cool Down Series C"]),
            WorkoutUnit(order: 3, kind: .drills, title: "Walking Drills", seriesNames: ["Walking Drills Series A"]),
            liftWeights(order: 4),
            rollOutAndIceBath(order: 5),
            nutritionAndSleep(order: 6),
        ])
    }

    fileprivate static func tuesday2(_ date: Date) -> Workout {
        Workout(date: date, sessionNumber: 2, title: "Speed Endurance", units: [
            WorkoutUnit(
                order: 0, kind: .warmUp, title: "Warm Up",
                seriesNames: ["Warm Up Series C"],
                startTimes: [
                    GroupStartTime(groupID: men, hour: 13, minute: 15),
                    GroupStartTime(groupID: women, hour: 14, minute: 15),
                    GroupStartTime(groupID: TrainingGroup.athlete("Sara").id, hour: 10, minute: 0),
                    GroupStartTime(groupID: TrainingGroup.athlete("Justin").id, hour: 11, minute: 0),
                    GroupStartTime(groupID: TrainingGroup.athlete("Brandon").id, hour: 11, minute: 0),
                ]
            ),
            WorkoutUnit(
                order: 1, kind: .running, title: "Speed Endurance",
                sets: [
                    WorkoutSet(
                        order: 0, label: "SS", reps: 2, distanceMeters: 120, intensityPercent: 85, surface: "Grass", restSeconds: 360,
                        groupID: shortSprint,
                        targets: [
                            GroupTarget(groupID: men, pacePer100: 13.5, goalSeconds: 16.0),
                            GroupTarget(groupID: women, pacePer100: 14.5, goalSeconds: 17.5),
                        ]
                    ),
                    WorkoutSet(
                        order: 1, label: "SS", reps: 3, distanceMeters: 80, intensityPercent: 85, surface: "Grass", restSeconds: 240,
                        groupID: shortSprint,
                        targets: [
                            GroupTarget(groupID: men, goalSeconds: 9, goalMaxSeconds: 10),
                            GroupTarget(groupID: women, goalSeconds: 10, goalMaxSeconds: 11),
                        ]
                    ),
                    WorkoutSet(
                        order: 2, label: "LS", reps: 3, distanceMeters: 300, intensityPercent: 80, surface: "Grass", restSeconds: 420,
                        groupID: longSprint,
                        targets: [
                            GroupTarget(groupID: men, pacePer100: 15.0, goalSeconds: 45),
                            GroupTarget(groupID: women, pacePer100: 17.0, goalSeconds: 51),
                        ]
                    ),
                    WorkoutSet(
                        order: 3, label: "LS", reps: 2, distanceMeters: 150, intensityPercent: 80, surface: "Grass", restSeconds: 300,
                        groupID: longSprint,
                        targets: [
                            GroupTarget(groupID: men, pacePer100: 14, goalSeconds: 17, goalMaxSeconds: 18),
                            GroupTarget(groupID: women, pacePer100: 16, goalSeconds: 20, goalMaxSeconds: 21),
                        ]
                    ),
                    WorkoutSet(
                        order: 4, setCount: 3, reps: 2, distanceMeters: 50, restSeconds: 180,
                        groupID: TrainingGroup.athlete("Macaria").id
                    ),
                ]
            ),
            WorkoutUnit(order: 2, kind: .coolDown, title: "Cool Down", seriesNames: ["Cool Down Series B"]),
            WorkoutUnit(order: 3, kind: .mobility, title: "Hurdle Mobility", seriesNames: ["Hurdle Mobility Series E"]),
            WorkoutUnit(order: 4, kind: .recovery, title: "Roll + Stretch + Contrast"),
            nutritionAndSleep(order: 5),
        ])
    }

    fileprivate static func wednesday3(_ date: Date) -> Workout {
        Workout(date: date, sessionNumber: 3, title: "Mobility & Muscle Activation", units: [
            WorkoutUnit(
                order: 0, kind: .warmUp, title: "Warm Up",
                seriesNames: ["Jog Mobility Series C"],
                startTimes: [GroupStartTime(hour: 14, minute: 15)]
            ),
            WorkoutUnit(
                order: 1, kind: .mobility, title: "Mobility – Muscle Activation",
                exercises: [
                    UnitExercise(name: "Hip Thrust Complex", sets: 2, reps: 8, notes: "Complete Russian hamstrings with a partner."),
                    UnitExercise(name: "Superman Complex", sets: 2, reps: 12),
                ]
            ),
            WorkoutUnit(order: 2, kind: .rehab, title: "Shin Health", seriesNames: ["Shin Circuit"]),
            liftWeights(order: 3),
            WorkoutUnit(order: 4, kind: .recovery, title: "Stretch + Foam Roll", details: "20 minutes."),
        ])
    }

    fileprivate static func thursday4(_ date: Date) -> Workout {
        let workout = Workout(date: date, sessionNumber: 4, title: "Technical Running + Plyos", units: [
            WorkoutUnit(
                order: 0, kind: .warmUp, title: "Warm Up",
                seriesNames: ["Warm Up Series B"],
                startTimes: [
                    GroupStartTime(groupID: men, hour: 13, minute: 15),
                    GroupStartTime(groupID: women, hour: 14, minute: 15),
                ]
            ),
            WorkoutUnit(
                order: 1, kind: .plyometrics, title: "Technical Running + Plyos + Med Ball Throws",
                details: "Speed drills + box jumps + med ball throws.",
                groupNotes: [
                    GroupNote(groupID: shortHurdles, text: "Hurdlers = above + drills."),
                    GroupNote(groupID: longHurdles, text: "Hurdlers = above + drills."),
                ]
            ),
            WorkoutUnit(order: 2, kind: .coolDown, title: "Cool Down", seriesNames: ["Cool Down Series A"]),
            WorkoutUnit(order: 3, kind: .drills, title: "Walking Drills", seriesNames: ["Walking Drills Series B"]),
            rollOutAndIceBath(order: 4),
            nutritionAndSleep(order: 5),
        ])
        // "Hurdlers = above + drills": short hurdlers run with the short sprinters today.
        workout.combine([TrainingGroup.shortSprint.id, shortHurdles])
        return workout
    }

    private static func friday5(_ date: Date) -> Workout {
        Workout(date: date, sessionNumber: 5, title: "Workout", location: "Track", units: [
            WorkoutUnit(
                order: 0, kind: .warmUp, title: "Warm Up",
                details: "TBD. Meet at the track.",
                startTimes: [GroupStartTime(hour: 13, minute: 30)]
            ),
            WorkoutUnit(order: 1, kind: .running, title: "Workout", details: "TBD"),
            WorkoutUnit(order: 2, kind: .coolDown, title: "Cool Down", details: "TBD"),
            liftWeights(order: 3),
            WorkoutUnit(order: 4, kind: .recovery, title: "Stretch + Contrast"),
            nutritionAndSleep(order: 5),
        ])
    }

    fileprivate static func saturday6(_ date: Date) -> Workout {
        Workout(date: date, sessionNumber: 6, title: "Active Rest", units: [
            WorkoutUnit(
                order: 0, kind: .activeRest, title: "Full or Optional Active Rest",
                details: "Swim for 15 minutes, bike for 10 minutes, or take a yoga class."
            ),
        ])
    }

    // MARK: - Series library

    /// Example drills so each series has something to show. The coach will define the real ones.
    static func seriesLibrary() -> [RoutineSeries] {
        [
            RoutineSeries(name: "Band Series 1", kind: .warmUp, drills: [
                "Lateral band walks, 2 × 10m", "Monster walks, 2 × 10m", "Glute bridges with band, 15",
            ]),
            RoutineSeries(name: "Warm Up Series A", kind: .warmUp, drills: [
                "800m jog", "Leg swings, front and side, 10 each", "Walking lunges, 20m", "A-skips, 2 × 20m", "3 × 60m build-ups",
            ]),
            RoutineSeries(name: "Warm Up Series B", kind: .warmUp, drills: [
                "600m jog", "Hip circuit", "High knees, 2 × 20m", "B-skips, 2 × 20m", "2 × 60m build-ups",
            ]),
            RoutineSeries(name: "Warm Up Series C", kind: .warmUp, drills: [
                "800m jog", "Dynamic stretching circuit", "Carioca, 2 × 20m", "Straight-leg bounds, 2 × 20m", "3 × 80m build-ups",
            ]),
            RoutineSeries(name: "Jog Mobility Series C", kind: .warmUp, drills: [
                "10 minute easy jog", "Hip openers and closers", "World's greatest stretch, 5 per side",
            ]),
            RoutineSeries(name: "Sprint Drills A", kind: .drills, drills: [
                "A-march", "A-skip", "B-skip", "Fast leg", "Straight-leg bound", "Dribbles",
            ]),
            RoutineSeries(name: "Accel Sprint Drills A", kind: .drills, drills: [
                "Wall drives, 3 × 5", "Falling starts, 3 × 10m", "Half-kneeling starts, 3 × 10m",
            ]),
            RoutineSeries(name: "Cool Down Series A", kind: .coolDown, drills: ["800m easy jog", "Static stretching, 10 minutes"]),
            RoutineSeries(name: "Cool Down Series B", kind: .coolDown, drills: ["1200m easy jog", "Static stretching, 10 minutes"]),
            RoutineSeries(name: "Cool Down Series C", kind: .coolDown, drills: ["4 × 100m barefoot strides on grass", "Static stretching, 10 minutes"]),
            RoutineSeries(name: "Walking Drills Series A", kind: .drills, drills: ["Heel walks, 20m", "Toe walks, 20m", "Walking A-march, 2 × 20m"]),
            RoutineSeries(name: "Walking Drills Series B", kind: .drills, drills: ["Inverted hamstring walks, 20m", "Walking quad pulls, 20m", "Lateral lunges, 20m"]),
            RoutineSeries(name: "Hurdle Mobility Series E", kind: .mobility, drills: [
                "Lead-leg walkovers, 2 × 6 hurdles", "Trail-leg walkovers, 2 × 6 hurdles", "Over-unders, 2 × 6 hurdles",
            ]),
            RoutineSeries(name: "Shin Circuit", kind: .rehab, drills: [
                "Toe raises, 2 × 20", "Heel walks, 2 × 20m", "Ankle alphabet, each foot", "Banded dorsiflexion, 2 × 15",
            ]),
        ]
    }
}

// MARK: - App Store demo

/// A made-up team for App Store screenshots and the preview video: four event groups with four
/// athletes each, a track workout every week on today's weekday (so Analytics can compare the
/// same reps week to week), and today's workout already underway. Debug builds only, through
/// `SampleData.isAppStoreDemo`. Nothing here reaches Firestore: team sync and chat sync are
/// paused in demo mode.
enum AppStoreDemo {
    static let teamName = "Westview Track & Field"
    /// The athlete the athlete screens show.
    static let athleteName = "Maya"
    static let coachName = "Coach Reed"
    static let assistantName = "Coach Alvarez"
    static let assistantID = "demo.coach.alvarez"
    /// A distance group, added next to the default sprint and hurdle groups.
    static let distanceID = "distance"

    private static let men = TrainingGroup.men.id
    private static let women = TrainingGroup.women.id
    private static let shortSprint = TrainingGroup.shortSprint.id
    private static let longSprint = TrainingGroup.longSprint.id
    private static let hurdles = TrainingGroup.shortHurdles.id

    /// Fills an empty install. An install that already has a roster is left alone, so delete
    /// the app (or erase the simulator) before turning this on.
    @MainActor
    static func seedIfNeeded(_ context: ModelContext) {
        let rosterCount = (try? context.fetchCount(FetchDescriptor<Athlete>(predicate: #Predicate { !$0.isDeviceUser }))) ?? 0
        guard rosterCount == 0 else { return }

        setUpEventGroups(in: context)
        roster().forEach { context.insert($0) }
        let routineCount = (try? context.fetchCount(FetchDescriptor<RoutineSeries>())) ?? 0
        if routineCount == 0 {
            SampleData.seriesLibrary().forEach { context.insert($0) }
        }
        let workoutCount = (try? context.fetchCount(FetchDescriptor<Workout>())) ?? 0
        if workoutCount == 0 {
            makeWeeks().forEach { context.insert($0) }
            // Past days get full results; today is left for the coach to time on camera.
            SampleData.logPracticeHistory(in: context, before: Calendar.current.startOfDay(for: .now))
            startToday(in: context)
        }
    }

    /// Short Sprints, Long Sprints, Hurdles, and Distance. The defaults are renamed in place
    /// rather than replaced, since group IDs are unique.
    @MainActor
    private static func setUpEventGroups(in context: ModelContext) {
        let existing = (try? context.fetch(FetchDescriptor<EventGroup>())) ?? []
        for group in existing {
            switch group.groupID {
            case shortSprint: group.name = "Short Sprints"; group.order = 0
            case longSprint: group.name = "Long Sprints"; group.order = 1
            case hurdles: group.name = "Hurdles"; group.order = 2
            default: context.delete(group)
            }
        }
        let have = Set(existing.map(\.groupID))
        let wanted: [(String, String, Int)] = [
            (shortSprint, "Short Sprints", 0), (longSprint, "Long Sprints", 1), (hurdles, "Hurdles", 2),
        ]
        for (id, name, order) in wanted where !have.contains(id) {
            context.insert(EventGroup(groupID: id, name: name, order: order))
        }
        context.insert(EventGroup(groupID: distanceID, name: "Distance", order: 3))
    }

    static func roster() -> [Athlete] {
        let athletes = [
            Athlete(name: "Maya", genderGroupID: women, eventGroupID: shortSprint),
            Athlete(name: "Jaylen", genderGroupID: men, eventGroupID: shortSprint),
            Athlete(name: "Sofia", genderGroupID: women, eventGroupID: shortSprint),
            Athlete(name: "Marcus", genderGroupID: men, eventGroupID: shortSprint),
            Athlete(name: "Aaliyah", genderGroupID: women, eventGroupID: longSprint),
            Athlete(name: "Ethan", genderGroupID: men, eventGroupID: longSprint),
            Athlete(name: "Destiny", genderGroupID: women, eventGroupID: longSprint),
            Athlete(name: "Caleb", genderGroupID: men, eventGroupID: longSprint),
            Athlete(name: "Nia", genderGroupID: women, eventGroupID: hurdles),
            Athlete(name: "Isaiah", genderGroupID: men, eventGroupID: hurdles),
            Athlete(name: "Chloe", genderGroupID: women, eventGroupID: hurdles),
            Athlete(name: "Andre", genderGroupID: men, eventGroupID: hurdles),
            Athlete(name: "Emma", genderGroupID: women, eventGroupID: distanceID),
            Athlete(name: "Diego", genderGroupID: men, eventGroupID: distanceID),
            Athlete(name: "Grace", genderGroupID: women, eventGroupID: distanceID),
            Athlete(name: "Owen", genderGroupID: men, eventGroupID: distanceID),
        ]
        // The chats use the same IDs, so messaging someone from the roster finds them there.
        athletes.forEach { $0.athleteID = memberID($0.name) }
        return athletes
    }

    // MARK: Weeks

    /// Four weeks back through next week. Today's weekday is the track day every week.
    static func makeWeeks(around referenceDate: Date = .now, calendar: Calendar = .current) -> [TrainingWeek] {
        let today = calendar.startOfDay(for: referenceDate)
        let daysSinceMonday = (calendar.component(.weekday, from: today) - 2 + 7) % 7
        guard let thisMonday = calendar.date(byAdding: .day, value: -daysSinceMonday, to: today) else { return [] }

        return (-4...1).compactMap { weekOffset in
            guard let monday = calendar.date(byAdding: .weekOfYear, value: weekOffset, to: thisMonday) else { return nil }
            let week = TrainingWeek(
                startDate: monday,
                teamName: teamName,
                season: "26-27",
                phase: "Pre-Season",
                mesocycle: 2,
                microcycle: 5 + weekOffset,
                focus: weekOffset == 0 ? "Speed Endurance" : "",
                notes: "Sundays: Rest"
            )
            week.workouts = sessions(startingOn: monday, trackDayOffset: daysSinceMonday, calendar: calendar)
            return week
        }
    }

    private static func sessions(startingOn monday: Date, trackDayOffset: Int, calendar: Calendar) -> [Workout] {
        let builders: [(Date) -> Workout] = [
            SampleData.monday1, SampleData.tuesday2, SampleData.wednesday3,
            SampleData.thursday4, startsAndFlys, SampleData.saturday6,
        ]
        return (0..<7).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: monday),
                  let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) else { return nil }
            if offset == trackDayOffset {
                return trackDay(noon, sessionNumber: offset + 1)
            }
            return offset < builders.count ? builders[offset](noon) : nil
        }
    }

    /// The workout the screenshots and video show: every group on the track at once.
    private static func trackDay(_ date: Date, sessionNumber: Int) -> Workout {
        Workout(date: date, sessionNumber: sessionNumber, title: "Track Day", location: "Track", units: [
            WorkoutUnit(
                order: 0, kind: .warmUp, title: "Warm Up",
                details: "Meet at the far turn. Spikes for sprinters and hurdlers.",
                seriesNames: ["Warm Up Series A", "Sprint Drills A"],
                startTimes: [GroupStartTime(hour: 15, minute: 0)]
            ),
            WorkoutUnit(
                order: 1, kind: .running, title: "Workout",
                sets: [
                    WorkoutSet(
                        order: 0, label: "SS", reps: 4, distanceMeters: 150, intensityPercent: 90, restSeconds: 300,
                        groupID: shortSprint,
                        targets: [
                            GroupTarget(groupID: men, goalSeconds: 17, goalMaxSeconds: 18),
                            GroupTarget(groupID: women, goalSeconds: 19, goalMaxSeconds: 20),
                        ]
                    ),
                    WorkoutSet(
                        order: 1, label: "LS", reps: 3, distanceMeters: 300, intensityPercent: 85, restSeconds: 480,
                        groupID: longSprint,
                        targets: [
                            GroupTarget(groupID: men, goalSeconds: 39, goalMaxSeconds: 41),
                            GroupTarget(groupID: women, goalSeconds: 45, goalMaxSeconds: 47),
                        ]
                    ),
                    WorkoutSet(
                        order: 2, label: "Hurdles", reps: 5, distanceMeters: 60, restSeconds: 240,
                        groupID: hurdles,
                        targets: [
                            GroupTarget(groupID: men, goalSeconds: 8.6, goalMaxSeconds: 9),
                            GroupTarget(groupID: women, goalSeconds: 9.2, goalMaxSeconds: 9.6),
                        ]
                    ),
                    WorkoutSet(
                        order: 3, label: "Distance", reps: 6, distanceMeters: 400, restSeconds: 90,
                        groupID: distanceID,
                        targets: [
                            GroupTarget(groupID: men, goalSeconds: 66, goalMaxSeconds: 68),
                            GroupTarget(groupID: women, goalSeconds: 76, goalMaxSeconds: 78),
                        ]
                    ),
                ]
            ),
            WorkoutUnit(order: 2, kind: .coolDown, title: "Cool Down", seriesNames: ["Cool Down Series A"]),
            WorkoutUnit(order: 3, kind: .recovery, title: "Stretch + Foam Roll", details: "15 minutes."),
        ])
    }

    /// Replaces the sample plan's "TBD" Friday, so the week view looks finished.
    private static func startsAndFlys(_ date: Date) -> Workout {
        Workout(date: date, sessionNumber: 5, title: "Starts + Flys", location: "Track", units: [
            WorkoutUnit(
                order: 0, kind: .warmUp, title: "Warm Up",
                seriesNames: ["Warm Up Series B", "Accel Sprint Drills A"],
                startTimes: [GroupStartTime(hour: 15, minute: 0)]
            ),
            WorkoutUnit(
                order: 1, kind: .running, title: "Flys",
                details: "20m build, 30m fly.",
                sets: [
                    WorkoutSet(
                        order: 0, label: "Fly", reps: 5, distanceMeters: 30, restSeconds: 180,
                        targets: [
                            GroupTarget(groupID: men, goalSeconds: 3.0, goalMaxSeconds: 3.2),
                            GroupTarget(groupID: women, goalSeconds: 3.4, goalMaxSeconds: 3.6),
                        ]
                    ),
                ]
            ),
            WorkoutUnit(order: 2, kind: .coolDown, title: "Cool Down", seriesNames: ["Cool Down Series B"]),
            WorkoutUnit(order: 3, kind: .strength, title: "Lift Weights"),
        ])
    }

    /// Today's workout, already underway: short sprints have run their first 150, distance has
    /// two 400s done, and one distance runner is marked absent. Long sprints and hurdles are
    /// still to start.
    @MainActor
    private static func startToday(in context: ModelContext) {
        let calendar = Calendar.current
        let workouts = (try? context.fetch(FetchDescriptor<Workout>())) ?? []
        guard let today = workouts.first(where: { calendar.isDateInToday($0.date) }) else { return }
        let athletes = ((try? context.fetch(FetchDescriptor<Athlete>())) ?? []).filter { !$0.isDeviceUser }
        var random = SampleData.SeededRandom(seed: 7)
        let start = Date.now.addingTimeInterval(-25 * 60)

        func log(groupID: String, reps: Int) {
            guard let workoutSet = today.units.flatMap(\.sets).first(where: { $0.groupID == groupID }),
                  let meters = workoutSet.distanceMeters else { return }
            let runners = athletes.filter { $0.eventGroupID == groupID && !today.absentAthleteIDs.contains($0.athleteID) }
            for rep in 1...reps {
                for (index, athlete) in runners.enumerated() {
                    let base = SampleData.baseSeconds(for: workoutSet, meters: meters, profile: athlete.profile)
                    let ability = 1 + Double(index % 3 - 1) * 0.01
                    let seconds = base * ability * (1 + random.next(in: -0.01...0.01))
                    workoutSet.results.append(RepResult(
                        repNumber: rep,
                        seconds: (seconds * 100).rounded() / 100,
                        athleteID: athlete.athleteID,
                        loggedByCoach: true,
                        timingMethod: .coachStopwatch,
                        loggedAt: start.addingTimeInterval(Double(rep) * 6 * 60)
                    ))
                }
            }
        }

        if let owen = athletes.first(where: { $0.name == "Owen" }) {
            today.absentAthleteIDs = [owen.athleteID]
        }
        log(groupID: shortSprint, reps: 1)
        log(groupID: distanceID, reps: 2)
    }

    // MARK: Chat

    /// The demo chats: announcements, the whole team, and two event groups, with a second
    /// coach so nothing shows the "needs a second coach" notes.
    static func chats(coachID: String, now: Date = .now) -> (members: [ChatMember], chats: [(Chat, [ChatMessage])]) {
        var members = [
            ChatMember(id: coachID, name: coachName, role: .coach),
            ChatMember(id: assistantID, name: assistantName, role: .coach),
        ]
        for athlete in roster() {
            members.append(ChatMember(
                id: memberID(athlete.name), name: athlete.name, role: .athlete,
                eventGroupID: athlete.eventGroupID, genderGroupID: athlete.genderGroupID
            ))
        }

        func message(_ id: String, _ text: String, from name: String, minutesAgo: Double) -> ChatMessage {
            let sender: String
            switch name {
            case coachName: sender = coachID
            case assistantName: sender = assistantID
            default: sender = memberID(name)
            }
            return ChatMessage(id: id, text: text, senderID: sender, senderName: name, sentAt: now.addingTimeInterval(-minutesAgo * 60))
        }

        let announcements = Chat(id: "demo.announcements", name: "Announcements", isAnnouncement: true)
        let team = Chat(id: "demo.team", name: "Team")
        let sprints = Chat(id: "demo.shortSprint", name: "Short Sprints", isWholeTeam: false, groupIDs: [shortSprint])
        let distance = Chat(id: "demo.distance", name: "Distance", isWholeTeam: false, groupIDs: [distanceID])

        return (members, [
            (announcements, [
                message("a1", "Meet bus leaves at 7:15 AM Saturday. Uniform, spikes, and a water bottle.", from: coachName, minutesAgo: 26 * 60),
                message("a2", "Track day today. Warm-up starts at 3:00 at the far turn.", from: coachName, minutesAgo: 6 * 60),
            ]),
            (team, [
                message("t1", "Great week, everyone. Your times from Tuesday are in the app.", from: coachName, minutesAgo: 5 * 60),
                message("t2", "Can we do relay handoffs Friday?", from: "Jaylen", minutesAgo: 4 * 60 + 40),
                message("t3", "Yes. 4x100 groups after the flys.", from: assistantName, minutesAgo: 4 * 60 + 30),
                message("t4", "Is weights still at 5?", from: "Sofia", minutesAgo: 3 * 60),
                message("t5", "5:15 today, right after cool-down.", from: coachName, minutesAgo: 2 * 60 + 50),
                message("t6", "🔥🔥", from: "Maya", minutesAgo: 2 * 60 + 45),
            ]),
            (sprints, [
                message("s1", "4 × 150 today. Guys 17-18, girls 19-20. Run them even.", from: coachName, minutesAgo: 90),
                message("s2", "Got it, coach", from: "Marcus", minutesAgo: 80),
            ]),
            (distance, [
                message("d1", "6 × 400 with 90 seconds rest. Guys 66-68, girls 76-78.", from: assistantName, minutesAgo: 70),
                message("d2", "Should the last one be faster?", from: "Grace", minutesAgo: 60),
                message("d3", "Same pace as the first. Even splits are the goal today.", from: assistantName, minutesAgo: 55),
            ]),
        ])
    }

    private static func memberID(_ name: String) -> String {
        "demo.\(name.lowercased())"
    }
}
