import Foundation
import SwiftData

// MARK: - Plan values

/// One set in a saved plan, e.g. "SS · 2 × 120m @ 85%". A plain value, so plans can be copied,
/// edited as drafts, and saved to Firestore as-is. Becomes a `WorkoutSet` when scheduled.
struct PlannedSet: Codable, Hashable, Identifiable {
    var id = UUID()
    var label = ""
    var setCount = 1
    var reps = 1
    var distanceMeters: Int?
    var intensityPercent: Int?
    var surface = ""
    var restSeconds = 0
    var setRestSeconds = 0
    var notes = ""
    /// The event group (or athlete) this set is for; `nil` means everyone.
    var groupID: String?
    var targets: [GroupTarget] = []
    /// Optional so plans saved before these existed still load.
    var isPRDay: Bool?

    init() {}

    init(from workoutSet: WorkoutSet) {
        label = workoutSet.label
        setCount = workoutSet.setCount
        reps = workoutSet.reps
        distanceMeters = workoutSet.distanceMeters
        intensityPercent = workoutSet.intensityPercent
        surface = workoutSet.surface
        restSeconds = workoutSet.restSeconds
        setRestSeconds = workoutSet.setRestSeconds
        notes = workoutSet.notes
        groupID = workoutSet.groupID
        targets = workoutSet.targets
        isPRDay = workoutSet.isPRDay ? true : nil
    }

    func makeWorkoutSet(order: Int) -> WorkoutSet {
        let workoutSet = WorkoutSet(
            order: order,
            label: label,
            setCount: setCount,
            reps: reps,
            distanceMeters: distanceMeters,
            intensityPercent: intensityPercent,
            surface: surface,
            restSeconds: restSeconds,
            setRestSeconds: setRestSeconds,
            notes: notes,
            groupID: groupID,
            targets: targets
        )
        workoutSet.isPRDay = isPRDay ?? false
        return workoutSet
    }

    /// The editor's draft for this set.
    var draft: SetDraft {
        SetDraft(from: makeWorkoutSet(order: 0))
    }

    /// Takes the editor's changes, keeping this set's ID and group.
    mutating func apply(_ draft: SetDraft) {
        let scratch = makeWorkoutSet(order: 0)
        draft.apply(to: scratch)
        var updated = PlannedSet(from: scratch)
        updated.id = id
        updated.groupID = groupID
        self = updated
    }

    /// e.g. "SS · 2 × 120m · 85% · Grass"
    var summary: String {
        makeWorkoutSet(order: 0).summary
    }
}

/// One numbered unit of a saved plan: a warm-up, running block, lift, recovery, and so on.
struct PlannedUnit: Codable, Hashable, Identifiable {
    var id = UUID()
    var kind: UnitKind
    var title: String
    var details = ""
    /// Routines from the Library's warm-ups and drills, by name.
    var seriesNames: [String] = []
    var groupNotes: [GroupNote] = []
    var exercises: [UnitExercise] = []
    var sets: [PlannedSet] = []
    /// Start times aimed at groups, e.g. men 1:00 PM and women 1:30 PM for the warm-up.
    /// Optional so plans saved before this existed still load.
    var startTimes: [GroupStartTime]?

    func makeUnit(order: Int, startTimes: [GroupStartTime]) -> WorkoutUnit {
        WorkoutUnit(
            order: order,
            kind: kind,
            title: title,
            details: details,
            seriesNames: seriesNames,
            startTimes: startTimes,
            groupNotes: groupNotes,
            exercises: exercises,
            sets: sets.enumerated().map { $0.element.makeWorkoutSet(order: $0.offset) }
        )
    }
}

extension PlannedDay {
    /// A scheduled session as a plan, to copy it to another day. Its logged times, attendance,
    /// and day groups stay behind.
    init(copying workout: Workout) {
        self.init()
        title = workout.title
        notes = workout.notes
        location = workout.location
        units = workout.orderedUnits.map { unit in
            PlannedUnit(
                kind: unit.kind,
                title: unit.title,
                details: unit.details,
                seriesNames: unit.seriesNames,
                groupNotes: unit.groupNotes,
                exercises: unit.exercises,
                sets: unit.orderedSets.map(PlannedSet.init(from:)),
                startTimes: unit.startTimes.isEmpty ? nil : unit.startTimes
            )
        }
    }
}

/// One day of a saved plan. In a week plan, a day with nothing in it is a rest day.
struct PlannedDay: Codable, Hashable {
    var title = ""
    var notes = ""
    var location = ""
    /// When practice starts for everyone, if the coach set one.
    var startTime: GroupStartTime?
    var units: [PlannedUnit] = []

    /// A rest day: nothing to do and nothing to read. A day with only notes (a lift, recovery)
    /// still goes on the calendar.
    var isEmpty: Bool {
        title.trimmingCharacters(in: .whitespaces).isEmpty && units.isEmpty
            && notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A workout for this day, ready to insert. The start time goes on the first unit.
    func makeWorkout(on date: Date, sessionNumber: Int, calendar: Calendar = .current) -> Workout {
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
        let workout = Workout(
            date: noon,
            sessionNumber: sessionNumber,
            title: title.isEmpty ? "Workout" : title,
            notes: notes,
            location: location
        )
        workout.units = units.enumerated().map { index, unit in
            let general = index == 0 ? (startTime.map { [$0] } ?? []) : []
            return unit.makeUnit(order: index, startTimes: (unit.startTimes ?? []) + general)
        }
        return workout
    }
}

// MARK: - The builder's shape

/// The workout builder keeps a day simple: one Workout part holding every timed set, and a
/// coach's note for the warm-up, the workout, and the cool-down. Underneath it's still units,
/// so the Track Board and athlete screens show it the same way as before.
extension PlannedDay {
    /// Which note a field edits.
    enum NotePart {
        case warmUp, workout, coolDown

        var kind: UnitKind {
            switch self {
            case .warmUp: .warmUp
            case .workout: .running
            case .coolDown: .coolDown
            }
        }

        var title: String {
            switch self {
            case .warmUp: "Warm Up"
            case .workout: "Workout"
            case .coolDown: "Cool Down"
            }
        }
    }

    /// The day in the builder's shape. Anything the old builder allowed that this one doesn't
    /// (routines, exercises, notes aimed at a group, extra parts like a lift, and the day's
    /// general notes) is written into the matching note, so nothing a coach typed is lost.
    func simplified() -> PlannedDay {
        var warmUp: [String] = []
        var workout: [String] = []
        var coolDown: [String] = []
        var sets: [PlannedSet] = []
        var startTimes: [GroupStartTime] = []

        for unit in units {
            var lines: [String] = []
            // An extra part, like a lift or mobility, keeps its name as a heading in the note.
            let isExtraPart = unit.kind != .warmUp && unit.kind != .running && unit.kind != .coolDown && unit.kind != .rehab
            let detail = unit.details.trimmingCharacters(in: .whitespacesAndNewlines)
            let extras = unit.seriesNames
                + unit.exercises.map { exercise in
                    let base = "\(exercise.name) · \(exercise.sets) × \(exercise.reps)"
                    return exercise.notes.isEmpty ? base : "\(base) (\(exercise.notes))"
                }
                + unit.groupNotes.map { note in
                    (note.groupID.map { "\(TrainingGroup.name(for: $0)): " } ?? "") + note.text
                }
            if isExtraPart, !detail.isEmpty || !extras.isEmpty {
                lines.append(unit.title.isEmpty ? unit.kind.title : unit.title)
            }
            if !detail.isEmpty { lines.append(detail) }
            lines += extras.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

            switch unit.kind {
            case .warmUp: warmUp += lines
            case .coolDown, .rehab: coolDown += lines
            default: workout += lines
            }
            sets += unit.sets
            for time in unit.startTimes ?? [] where !startTimes.contains(where: { $0.groupID == time.groupID }) {
                startTimes.append(time)
            }
        }
        if let general = startTime, !startTimes.contains(where: { $0.groupID == nil }) {
            startTimes.insert(general, at: 0)
        }
        let dayNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !dayNotes.isEmpty { workout.append(dayNotes) }

        var result = PlannedDay()
        result.title = title
        result.location = location
        if !warmUp.isEmpty {
            result.units.append(PlannedUnit(kind: .warmUp, title: NotePart.warmUp.title, details: warmUp.joined(separator: "\n")))
        }
        if !workout.isEmpty || !sets.isEmpty || !startTimes.isEmpty {
            var unit = PlannedUnit(kind: .running, title: NotePart.workout.title, details: workout.joined(separator: "\n"))
            unit.sets = sets
            unit.startTimes = startTimes.isEmpty ? nil : startTimes
            result.units.append(unit)
        }
        if !coolDown.isEmpty {
            result.units.append(PlannedUnit(kind: .coolDown, title: NotePart.coolDown.title, details: coolDown.joined(separator: "\n")))
        }
        return result
    }

    /// A note for the warm-up, the workout, or the cool-down.
    func note(_ part: NotePart) -> String {
        units.first { $0.kind == part.kind }?.details ?? ""
    }

    mutating func setNote(_ text: String, for part: NotePart) {
        if let index = units.firstIndex(where: { $0.kind == part.kind }) {
            units[index].details = text
        } else if !text.isEmpty {
            insert(PlannedUnit(kind: part.kind, title: part.title, details: text))
        }
        removeEmptyParts()
    }

    /// Every timed set, in order. They all live in the Workout part.
    var timedSets: [PlannedSet] {
        get { units.first { $0.kind == .running }?.sets ?? [] }
        set {
            if let index = units.firstIndex(where: { $0.kind == .running }) {
                units[index].sets = newValue
            } else if !newValue.isEmpty {
                var unit = PlannedUnit(kind: .running, title: NotePart.workout.title)
                unit.sets = newValue
                insert(unit)
            }
            removeEmptyParts()
        }
    }

    /// When practice starts: one time for everyone, or one per group.
    var startTimes: [GroupStartTime] {
        get { units.first { $0.kind == .running }?.startTimes ?? [] }
        set {
            if let index = units.firstIndex(where: { $0.kind == .running }) {
                units[index].startTimes = newValue.isEmpty ? nil : newValue
            } else if !newValue.isEmpty {
                var unit = PlannedUnit(kind: .running, title: NotePart.workout.title)
                unit.startTimes = newValue
                insert(unit)
            }
            removeEmptyParts()
        }
    }

    /// e.g. "3 timed sets", for a day's row in a week plan.
    var timedSetSummary: String? {
        let count = timedSets.count
        guard count > 0 else { return nil }
        return count == 1 ? "1 timed set" : "\(count) timed sets"
    }

    /// Keeps the parts in practice order: warm-up, workout, cool-down.
    private mutating func insert(_ unit: PlannedUnit) {
        let rank: (UnitKind) -> Int = { kind in
            switch kind {
            case .warmUp: 0
            case .coolDown, .rehab: 2
            default: 1
            }
        }
        let index = units.firstIndex { rank($0.kind) > rank(unit.kind) } ?? units.count
        units.insert(unit, at: index)
    }

    /// Drops a part with nothing left in it, so an untouched day stays a rest day.
    private mutating func removeEmptyParts() {
        units.removeAll { unit in
            unit.details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && unit.sets.isEmpty
                && (unit.startTimes ?? []).isEmpty
                && unit.seriesNames.isEmpty
                && unit.exercises.isEmpty
                && unit.groupNotes.isEmpty
        }
    }
}

// MARK: - Library items

/// A saved single-day workout in the Library.
@Model
final class WorkoutTemplate {
    /// The template's ID in the team's Firestore Library.
    var syncID: String = UUID().uuidString
    var name: String
    var createdAt: Date
    /// The Library folder it's filed in, e.g. "November 2026". Empty means not filed.
    var folder: String = ""
    /// When it was last put on the calendar, so a folder can be repeated a year later.
    var lastScheduled: Date?
    /// The day, stored as JSON so the whole plan is one value.
    var dayData: Data

    init(name: String, day: PlannedDay, createdAt: Date = .now) {
        self.name = name
        self.createdAt = createdAt
        self.dayData = (try? JSONEncoder().encode(day)) ?? Data()
    }

    var day: PlannedDay {
        get { (try? JSONDecoder().decode(PlannedDay.self, from: dayData)) ?? PlannedDay() }
        set { dayData = (try? JSONEncoder().encode(newValue)) ?? dayData }
    }
}

/// A saved week in the Library: Monday through Sunday, with any days left empty.
@Model
final class WeekTemplate {
    /// The template's ID in the team's Firestore Library.
    var syncID: String = UUID().uuidString
    var name: String
    var createdAt: Date
    var phase: String
    var focus: String
    var notes: String
    /// The Library folder it's filed in, e.g. "November 2026". Empty means not filed.
    var folder: String = ""
    /// The Monday it was last put on the calendar, so a folder can be repeated a year later.
    var lastScheduled: Date?
    /// Seven days, Monday first, stored as JSON.
    var daysData: Data

    init(name: String, days: [PlannedDay] = Array(repeating: PlannedDay(), count: 7), phase: String = "", focus: String = "", notes: String = "", createdAt: Date = .now) {
        self.name = name
        self.phase = phase
        self.focus = focus
        self.notes = notes
        self.createdAt = createdAt
        self.daysData = (try? JSONEncoder().encode(days)) ?? Data()
    }

    var days: [PlannedDay] {
        get {
            let decoded = (try? JSONDecoder().decode([PlannedDay].self, from: daysData)) ?? []
            return decoded + Array(repeating: PlannedDay(), count: max(0, 7 - decoded.count))
        }
        set { daysData = (try? JSONEncoder().encode(newValue)) ?? daysData }
    }

    var plannedDayCount: Int {
        days.count { !$0.isEmpty }
    }
}

extension Calendar {
    static let weekdayNames = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    /// The Monday on or before a date.
    func monday(onOrBefore date: Date) -> Date {
        let day = startOfDay(for: date)
        let daysSinceMonday = (component(.weekday, from: day) - 2 + 7) % 7
        return self.date(byAdding: .day, value: -daysSinceMonday, to: day) ?? day
    }
}

// MARK: - Scheduling

enum PlanScheduler {
    /// Workouts already on any of these days. Scheduling replaces them, along with their logged times.
    @MainActor
    static func existingWorkouts(on dates: [Date], in context: ModelContext, calendar: Calendar = .current) -> [Workout] {
        let all = (try? context.fetch(FetchDescriptor<Workout>())) ?? []
        return all.filter { workout in dates.contains { calendar.isDate(workout.date, inSameDayAs: $0) } }
    }

    /// Puts one day's plan on the calendar, replacing anything already on that date.
    @MainActor
    static func schedule(_ day: PlannedDay, on date: Date, from templateID: String? = nil, in context: ModelContext, calendar: Calendar = .current) {
        for workout in existingWorkouts(on: [date], in: context, calendar: calendar) {
            context.delete(workout)
        }
        let monday = calendar.monday(onOrBefore: date)
        let week = trainingWeek(startingOn: monday, in: context)
        let sessionNumber = calendar.dateComponents([.day], from: monday, to: calendar.startOfDay(for: date)).day.map { $0 + 1 } ?? 1
        let workout = day.makeWorkout(on: date, sessionNumber: sessionNumber, calendar: calendar)
        workout.week = week
        workout.sourceTemplateID = templateID
        context.insert(workout)
        markScheduled(templateID, on: date, in: context, calendar: calendar)
    }

    /// Puts a week's plan on the calendar starting that Monday. Empty days are left as rest days
    /// and anything already on them stays.
    @MainActor
    static func schedule(
        days: [PlannedDay],
        phase: String,
        focus: String,
        notes: String,
        weekOf monday: Date,
        from templateID: String? = nil,
        in context: ModelContext,
        calendar: Calendar = .current
    ) {
        let week = trainingWeek(startingOn: monday, in: context)
        if !phase.isEmpty { week.phase = phase }
        week.focus = focus
        if !notes.isEmpty { week.notes = notes }

        for (offset, day) in days.enumerated() where !day.isEmpty {
            guard let date = calendar.date(byAdding: .day, value: offset, to: monday) else { continue }
            for workout in existingWorkouts(on: [date], in: context, calendar: calendar) {
                context.delete(workout)
            }
            let workout = day.makeWorkout(on: date, sessionNumber: offset + 1, calendar: calendar)
            workout.week = week
            workout.sourceTemplateID = templateID
            context.insert(workout)
        }
        markScheduled(templateID, on: monday, in: context, calendar: calendar)
    }

    /// Notes when a Library plan was last used, and files it in that month's folder if it isn't
    /// in one yet, e.g. "November 2026".
    @MainActor
    private static func markScheduled(_ templateID: String?, on date: Date, in context: ModelContext, calendar: Calendar) {
        guard let templateID else { return }
        let folder = monthFolder(for: date, calendar: calendar)
        if let week = try? context.fetch(FetchDescriptor<WeekTemplate>(predicate: #Predicate { $0.syncID == templateID })).first {
            week.lastScheduled = calendar.startOfDay(for: date)
            if week.folder.isEmpty { week.folder = folder }
        } else if let workout = try? context.fetch(FetchDescriptor<WorkoutTemplate>(predicate: #Predicate { $0.syncID == templateID })).first {
            workout.lastScheduled = calendar.startOfDay(for: date)
            if workout.folder.isEmpty { workout.folder = folder }
        }
    }

    /// Where to suggest scheduling a plan again: 52 weeks after it was last used (same weekday),
    /// or `nil` if it's never been on the calendar.
    static func suggestedDate(after lastScheduled: Date?, calendar: Calendar = .current) -> Date? {
        lastScheduled.flatMap { calendar.date(byAdding: .weekOfYear, value: 52, to: $0) }
    }

    /// A month's folder name, e.g. "November 2026".
    static func monthFolder(for date: Date, calendar: Calendar = .current) -> String {
        date.formatted(.dateTime.month(.wide).year())
    }

    /// Puts plans back on the calendar `weeks` weeks after they were last used, which keeps
    /// each day on the same weekday. Plans never put on the calendar are skipped. Returns how
    /// many were scheduled.
    @MainActor
    @discardableResult
    static func repeatLater(weeks plans: [WeekTemplate], workouts: [WorkoutTemplate], byWeeks weeks: Int = 52, in context: ModelContext, calendar: Calendar = .current) -> Int {
        var count = 0
        for week in plans {
            guard let last = week.lastScheduled, let monday = calendar.date(byAdding: .weekOfYear, value: weeks, to: last) else { continue }
            schedule(days: week.days, phase: week.phase, focus: week.focus, notes: week.notes, weekOf: calendar.monday(onOrBefore: monday), from: week.syncID, in: context, calendar: calendar)
            count += 1
        }
        for workout in workouts {
            guard let last = workout.lastScheduled, let date = calendar.date(byAdding: .weekOfYear, value: weeks, to: last) else { continue }
            schedule(workout.day, on: date, from: workout.syncID, in: context, calendar: calendar)
            count += 1
        }
        return count
    }

    /// The days repeating these plans would fill, for warning about what they'd replace.
    static func repeatDates(weeks plans: [WeekTemplate], workouts: [WorkoutTemplate], byWeeks weeks: Int = 52, calendar: Calendar = .current) -> [Date] {
        let weekDates = plans.flatMap { week -> [Date] in
            guard let last = week.lastScheduled, let monday = calendar.date(byAdding: .weekOfYear, value: weeks, to: last) else { return [] }
            return plannedDates(for: week.days, weekOf: calendar.monday(onOrBefore: monday), calendar: calendar)
        }
        let workoutDates = workouts.compactMap { workout in
            workout.lastScheduled.flatMap { calendar.date(byAdding: .weekOfYear, value: weeks, to: $0) }
        }
        return weekDates + workoutDates
    }

    /// Sessions on the calendar scheduled from these Library plans, by template syncID.
    @MainActor
    static func scheduledSessions(from templateIDs: Set<String>, in context: ModelContext) -> [Workout] {
        guard !templateIDs.isEmpty else { return [] }
        let all = (try? context.fetch(FetchDescriptor<Workout>())) ?? []
        return all.filter { $0.sourceTemplateID.map(templateIDs.contains) ?? false }
    }

    /// Takes a deleted plan's sessions off the calendar. Sessions with logged times stay, so
    /// athletes keep their history. Returns how many stayed.
    @MainActor
    @discardableResult
    static func removeSessions(from templateIDs: Set<String>, in context: ModelContext) -> Int {
        var kept = 0
        for workout in scheduledSessions(from: templateIDs, in: context) {
            if workout.hasLoggedTimes {
                kept += 1
            } else {
                context.delete(workout)
            }
        }
        return kept
    }

    /// The dates a week plan would fill, for warning about what it replaces.
    static func plannedDates(for days: [PlannedDay], weekOf monday: Date, calendar: Calendar = .current) -> [Date] {
        days.enumerated().compactMap { offset, day in
            day.isEmpty ? nil : calendar.date(byAdding: .day, value: offset, to: monday)
        }
    }

    /// Copies the sessions from the week holding `source` onto the same weekdays of the week
    /// holding `target`. Days in the target week that already have a session are left alone,
    /// and no logged times, attendance, or day groups come along. Returns how many were copied.
    @MainActor
    @discardableResult
    static func copyWeek(from source: Date, to target: Date, in context: ModelContext, calendar: Calendar = .current) -> Int {
        let sourceMonday = calendar.monday(onOrBefore: source)
        let targetMonday = calendar.monday(onOrBefore: target)
        guard sourceMonday != targetMonday else { return 0 }
        let all = (try? context.fetch(FetchDescriptor<Workout>())) ?? []
        var copied = 0
        var targetWeek: TrainingWeek?
        for offset in 0..<7 {
            guard let fromDay = calendar.date(byAdding: .day, value: offset, to: sourceMonday),
                  let toDay = calendar.date(byAdding: .day, value: offset, to: targetMonday) else { continue }
            let sources = all.filter { calendar.isDate($0.date, inSameDayAs: fromDay) }.sorted { $0.date < $1.date }
            guard !sources.isEmpty, !all.contains(where: { calendar.isDate($0.date, inSameDayAs: toDay) }) else { continue }
            let week = targetWeek ?? trainingWeek(startingOn: targetMonday, in: context)
            if targetWeek == nil, let sourceWeek = sources.first?.week {
                // A new week picks up the copied week's phase and cycle info.
                if week.phase.isEmpty { week.phase = sourceWeek.phase }
                if week.season.isEmpty { week.season = sourceWeek.season }
                if week.location.isEmpty { week.location = sourceWeek.location }
                if week.mesocycle == 0 { week.mesocycle = sourceWeek.mesocycle }
                if week.microcycle == 0, sourceWeek.microcycle > 0 { week.microcycle = sourceWeek.microcycle + 1 }
            }
            targetWeek = week
            for original in sources {
                let workout = PlannedDay(copying: original).makeWorkout(on: toDay, sessionNumber: original.sessionNumber, calendar: calendar)
                workout.groupCombinations = original.groupCombinations
                workout.sourceTemplateID = original.sourceTemplateID
                workout.week = week
                context.insert(workout)
                copied += 1
            }
        }
        return copied
    }

    /// The training week starting that Monday, made if there isn't one.
    @MainActor
    private static func trainingWeek(startingOn monday: Date, in context: ModelContext) -> TrainingWeek {
        let weeks = (try? context.fetch(FetchDescriptor<TrainingWeek>())) ?? []
        if let existing = weeks.first(where: { Calendar.current.isDate($0.startDate, inSameDayAs: monday) }) {
            return existing
        }
        let week = TrainingWeek(startDate: monday, teamName: "", phase: "", mesocycle: 0, microcycle: 0)
        context.insert(week)
        return week
    }
}

// MARK: - Renaming routines

extension RoutineSeries {
    /// Renames the routine, and every saved plan and scheduled session that names it, since days
    /// refer to routines by name.
    func rename(to newName: String, in context: ModelContext) {
        let oldName = name
        guard oldName != newName else { return }
        name = newName
        func renamed(_ names: [String]) -> [String] {
            names.map { $0 == oldName ? newName : $0 }
        }
        func renamed(_ day: PlannedDay) -> PlannedDay? {
            guard day.units.contains(where: { $0.seriesNames.contains(oldName) }) else { return nil }
            var day = day
            for index in day.units.indices {
                day.units[index].seriesNames = renamed(day.units[index].seriesNames)
            }
            return day
        }

        for unit in (try? context.fetch(FetchDescriptor<WorkoutUnit>())) ?? [] where unit.seriesNames.contains(oldName) {
            unit.seriesNames = renamed(unit.seriesNames)
        }
        for template in (try? context.fetch(FetchDescriptor<WorkoutTemplate>())) ?? [] {
            if let day = renamed(template.day) { template.day = day }
        }
        for template in (try? context.fetch(FetchDescriptor<WeekTemplate>())) ?? [] {
            let days = template.days.map { renamed($0) }
            if days.contains(where: { $0 != nil }) {
                template.days = zip(template.days, days).map { $1 ?? $0 }
            }
        }
    }
}
