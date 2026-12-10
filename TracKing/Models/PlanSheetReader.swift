import Foundation
import PDFKit

/// Reads a weekly plan laid out as a grid (an Excel sheet saved as PDF): a column per weekday
/// and numbered units down each column. It uses where each line sits on the page, so the
/// columns come out exactly, with no AI involved. Apple Intelligence is only used afterward to
/// split each day's workout lines into separate items.
enum PlanSheetReader {
    /// One numbered unit in a day's column, e.g. "2. Acceleration Development - SPIKES" and the
    /// lines under it.
    struct SheetUnit {
        var number: Int
        var heading: String
        var lines: [String]

        var allText: String { ([heading] + lines).joined(separator: " ") }
    }

    struct SheetDay {
        var weekdayIndex: Int
        var units: [SheetUnit]
    }

    /// The week as read from the sheet, before any of it is interpreted.
    struct SheetWeek {
        var days: [SheetDay]
        /// The Monday the sheet is for, from "Week of 11/16", if it says.
        var startDate: Date?
        var name: String
        var phase: String
        var focus: String
        var notes: String
    }

    static func read(_ pdf: PDFDocument) -> SheetWeek? {
        guard let page = pdf.page(at: 0) else { return nil }
        let bounds = page.bounds(for: .mediaBox)

        // The header row is where most weekday names line up at the same height.
        var hits: [(day: Int, rect: CGRect)] = []
        for (index, name) in Calendar.weekdayNames.enumerated() {
            for selection in pdf.findString(name, withOptions: [.caseInsensitive]) {
                hits.append((index, selection.bounds(for: page)))
            }
        }
        let rows = Dictionary(grouping: hits) { Int($0.rect.minY.rounded()) }
        guard let headerRow = rows.values.max(by: { Set($0.map(\.day)).count < Set($1.map(\.day)).count }),
              Set(headerRow.map(\.day)).count >= 4 else { return nil }

        var centers: [Int: CGFloat] = [:]
        for hit in headerRow where centers[hit.day] == nil {
            centers[hit.day] = hit.rect.midX
        }
        let sortedDays = centers.keys.sorted()
        guard sortedDays.count >= 2 else { return nil }
        let headerBottom = headerRow.map(\.rect.minY).min() ?? bounds.maxY
        // Columns run left to right in whatever order the sheet uses (some start on Sunday), so
        // measure their spacing in page order, not weekday order.
        let xs = centers.values.sorted()
        let spacing = (xs.last! - xs.first!) / CGFloat(xs.count - 1)
        guard spacing > 0 else { return nil }

        var days: [SheetDay] = []
        for day in sortedDays {
            let center = centers[day]!
            let rect = CGRect(x: center - spacing / 2, y: bounds.minY, width: spacing, height: headerBottom - bounds.minY - 0.5)
            let lines = (page.selection(for: rect)?.selectionsByLine() ?? [])
                .map { (text: ($0.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines), top: $0.bounds(for: page).maxY) }
                .sorted { $0.top > $1.top }
                .map(\.text)
                // Cell borders sometimes come through as stray letters.
                .filter { $0.count > 2 }
            days.append(SheetDay(weekdayIndex: day, units: units(from: lines)))
        }

        let header = page.string ?? ""
        return SheetWeek(
            days: days,
            startDate: header.firstMatch(of: /Week of\s+(\d{1,2})\/(\d{1,2})/).flatMap { match in
                Int(match.1).flatMap { month in Int(match.2).flatMap { day in mondayNear(month: month, day: day) } }
            },
            name: header.firstMatch(of: /Week of\s+(\d{1,2}\/\d{1,2})/).map { "Week of \($0.1)" } ?? "",
            phase: header.firstMatch(of: /(?i)(general prep|specific prep|pre-?comp\w*|competition phase|transition)/).map { String($0.1).capitalized } ?? "",
            focus: header.localizedCaseInsensitiveContains("deload") ? "Deload" : "",
            notes: [
                header.firstMatch(of: /Meso\s+(\d+)\s+Micro\s+(\d+)/).map { "Meso \($0.1) · Micro \($0.2)" },
                header.firstMatch(of: /Themes\s*=\s*([^\n]+)/).map { "Themes: \(String($0.1).trimmingCharacters(in: .whitespaces))" },
            ].compactMap(\.self).joined(separator: "\n")
        )
    }

    /// The sheet gives a month and day but no year; pick the year that puts it closest to today.
    static func mondayNear(month: Int, day: Int, calendar: Calendar = .current) -> Date? {
        let thisYear = calendar.component(.year, from: .now)
        let candidates = [thisYear - 1, thisYear, thisYear + 1].compactMap {
            calendar.date(from: DateComponents(year: $0, month: month, day: day))
        }
        guard let closest = candidates.min(by: { abs($0.timeIntervalSinceNow) < abs($1.timeIntervalSinceNow) }) else { return nil }
        return calendar.monday(onOrBefore: closest)
    }

    /// Splits a column's lines into numbered units: "2. Speed" starts unit 2, and the lines
    /// after it belong to it until the next number.
    private static func units(from lines: [String]) -> [SheetUnit] {
        var units: [SheetUnit] = []
        for line in lines {
            if let match = line.wholeMatch(of: /(\d{1,2})\.\s*(.*)/), let number = Int(match.1) {
                units.append(SheetUnit(number: number, heading: String(match.2).trimmingCharacters(in: .whitespaces), lines: []))
            } else if !units.isEmpty {
                units[units.count - 1].lines.append(line)
            } else {
                units.append(SheetUnit(number: 0, heading: "", lines: [line]))
            }
        }
        // Units with nothing in them ("6.") are empty rows on the sheet.
        return units.filter { !$0.heading.isEmpty || !$0.lines.isEmpty }
    }
}

// MARK: - Into the day format

/// Turns one day's column into the app's day format: the workout's name, then Warm-up,
/// Workout, Cool Down, and Coach's Notes.
enum SheetDayBuilder {
    /// What the model returns for a day's workout lines.
    typealias WorkoutParser = (_ lines: [String]) async -> ParsedWorkout?

    struct ParsedWorkout {
        var sets: [PlannedSet]
        var exercises: [UnitExercise]
    }

    static func plannedDay(from sheet: PlanSheetReader.SheetDay, groups: [EventGroup], parseWorkout: WorkoutParser) async -> PlannedDay {
        var day = PlannedDay()
        var coachNotes: [String] = []
        var coolDown = PlannedUnit(kind: .coolDown, title: "Cool Down")
        var warmUp: PlannedUnit?
        var workout: PlannedUnit?

        for unit in sheet.units {
            let heading = unit.heading.lowercased()
            if heading == "rest" || heading.isEmpty && unit.lines.isEmpty {
                continue
            } else if heading.contains("warm up") || heading.contains("warm-up") || heading.contains("warmup") {
                warmUp = warmUpUnit(from: unit, groups: groups)
            } else if isCoolDown(heading) {
                addCoolDown(unit, to: &coolDown)
            } else if workout == nil && !isCoachNote(heading) {
                workout = await workoutUnit(from: unit, groups: groups, parseWorkout: parseWorkout)
            } else {
                coachNotes.append(([tidy(unit.heading)] + unit.lines).filter { !$0.isEmpty }.joined(separator: ": "))
            }
        }

        if let workout {
            day.title = workout.title
        }
        day.units = [warmUp, workout, coolDown.seriesNames.isEmpty && coolDown.details.isEmpty ? nil : coolDown].compactMap(\.self)
        day.notes = coachNotes.map { "• \($0)" }.joined(separator: "\n")
        return day
    }

    // MARK: Warm-up

    /// "Warm Up - GABBY/SARAH A. - 12:00PM MEN - 1:00PM WOMEN: 1:30PM", then
    /// "Band Series 1 + Warm Up Series A - BRING SPIKES".
    private static func warmUpUnit(from unit: PlanSheetReader.SheetUnit, groups: [EventGroup]) -> PlannedUnit {
        var planned = PlannedUnit(kind: .warmUp, title: "Warm Up")
        var startTimes: [GroupStartTime] = []
        var details: [String] = []

        let timeText = unit.heading.replacing(/(?i)warm[ -]?up/, with: "")
        var leftover = timeText
        for match in timeText.matches(of: /([A-Za-z][A-Za-z\/+.' ]*?)?\s*[-:]?\s*(\d{1,2}:\d{2}\s*[AaPp][Mm])/) {
            leftover = leftover.replacingOccurrences(of: String(match.0), with: " ")
            guard let time = GroupStartTime(parsing: String(match.2)) else { continue }
            let who = (match.1.map(String.init) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " -:"))
            switch who.lowercased() {
            case "": startTimes.append(time)
            case "men", "m": startTimes.append(GroupStartTime(groupID: TrainingGroup.men.id, hour: time.hour, minute: time.minute))
            case "women", "w": startTimes.append(GroupStartTime(groupID: TrainingGroup.women.id, hour: time.hour, minute: time.minute))
            default:
                // Athletes on their own schedule, e.g. "GABBY/SARAH A. - 12:00PM".
                details.append("\(who.capitalized): \(match.2)")
            }
        }
        let extra = leftover.trimmingCharacters(in: CharacterSet(charactersIn: " -:"))
        if !extra.isEmpty { details.append(extra) }

        for line in unit.lines {
            let (series, rest) = splitSeries(line)
            planned.seriesNames += series
            details += rest
        }
        planned.startTimes = startTimes
        planned.details = details.joined(separator: "\n")
        return planned
    }

    /// Splits "Band Series 1 + Warm Up Series A - BRING SPIKES" into routine names and notes.
    private static func splitSeries(_ line: String) -> (series: [String], notes: [String]) {
        var series: [String] = []
        var notes: [String] = []
        for part in line.components(separatedBy: " + ") {
            if let match = part.firstMatch(of: /([A-Za-z][A-Za-z ]*?Series\s+[A-Za-z0-9]+)/) {
                series.append(String(match.1).trimmingCharacters(in: .whitespaces))
                let after = part[match.range.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " -"))
                if !after.isEmpty { notes.append(after) }
            } else {
                let note = part.trimmingCharacters(in: .whitespaces)
                if !note.isEmpty { notes.append(note) }
            }
        }
        return (series, notes)
    }

    // MARK: Workout

    /// The unit that's the day's main work. Its heading becomes the day's name, and the lines
    /// under it are split into items by Apple Intelligence.
    private static func workoutUnit(from unit: PlanSheetReader.SheetUnit, groups: [EventGroup], parseWorkout: WorkoutParser) async -> PlannedUnit {
        let (title, headingNote) = splitTitle(unit.heading)
        let lowered = title.lowercased()
        let kind: UnitKind = lowered.contains("active rest") ? .activeRest
            : lowered.contains("mobility") ? .mobility
            : lowered.contains("plyo") ? .plyometrics
            : .running
        var planned = PlannedUnit(kind: kind, title: title)
        var details = headingNote.map { [$0] } ?? []

        // Read the coach's shorthand directly; only lines it doesn't recognize go to Apple Intelligence.
        var unknownLines: [String] = []
        for line in unit.lines {
            // "Hurdlers = Above + Drills" is a note for one group (one word before "="), not reps.
            if let match = line.wholeMatch(of: /([A-Za-z]+)\s*=\s*(.+)/) {
                planned.groupNotes.append(GroupNote(groupID: GroupMatcher.groupID(for: String(match.1), in: groups), text: String(match.2)))
            } else if let parsed = WorkoutShorthand.parse(line, groups: groups) {
                planned.sets += parsed.sets
                planned.exercises += parsed.exercises
                details += parsed.notes
            } else {
                unknownLines.append(line)
            }
        }

        if !unknownLines.isEmpty {
            if let parsed = await parseWorkout(unknownLines) {
                planned.sets += parsed.sets
                planned.exercises += parsed.exercises
            } else {
                details += unknownLines
            }
        }
        // "SPIKES" and "ALL SPIKES" say the same thing; keep the fuller one.
        let unique = details.filter { note in
            !details.contains { $0 != note && $0.localizedCaseInsensitiveContains(note) }
        }
        planned.details = unique.joined(separator: "\n")
        return planned
    }

    /// "Acceleration Development - SPIKES" → ("Acceleration Development", "SPIKES").
    /// "Technical Running = FLATS" → ("Technical Running", "FLATS"). Mixed-case endings stay in the title.
    private static func splitTitle(_ heading: String) -> (String, String?) {
        for separator in [" - ", " = "] {
            if let range = heading.range(of: separator) {
                let tail = String(heading[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                let letters = tail.filter(\.isLetter)
                if !letters.isEmpty, letters == letters.uppercased() {
                    return (tidy(String(heading[..<range.lowerBound])), tail)
                }
            }
        }
        return (tidy(heading), nil)
    }

    // MARK: Cool down and notes

    private static let coolDownWords = ["cool down", "cool-down", "walking drills", "hurdle mobility", "shin", "line walks"]
    private static let noteWords = ["lift", "stretch", "foam", "roll", "ice", "contrast", "nutrition", "sleep", "recovery"]

    private static func isCoolDown(_ heading: String) -> Bool {
        coolDownWords.contains { containsWords($0, in: heading) }
    }

    private static func isCoachNote(_ heading: String) -> Bool {
        noteWords.contains { containsWords($0, in: heading) }
    }

    /// Whether the heading has the keyword as whole words, so "ice" isn't found in "Practice".
    /// A plural or "-ing" still counts: "Lifting", "Ice Baths".
    private static func containsWords(_ keyword: String, in heading: String) -> Bool {
        let words: [String] = heading.split(whereSeparator: { !$0.isLetter }).map(String.init)
        let wanted: [String] = keyword.split(whereSeparator: { !$0.isLetter }).map(String.init)
        guard !wanted.isEmpty, words.count >= wanted.count else { return false }
        for start in 0...(words.count - wanted.count) {
            let matches = zip(words[start..<start + wanted.count], wanted).allSatisfy { pair in
                isForm(pair.0, of: pair.1)
            }
            if matches { return true }
        }
        return false
    }

    /// The keyword itself, its plural, or its "-ing" form ("roll" → "rolls", "stretching").
    private static func isForm(_ word: String, of key: String) -> Bool {
        if word == key || word == key + "s" || word == key + "es" || word == key + "ing" {
            return true
        }
        return key.hasSuffix("e") && word == String(key.dropLast()) + "ing"
    }

    /// `CD "Series C"` → "Cool Down Series C"; `WD "Series A"` → "Walking Drills Series A".
    private static func addCoolDown(_ unit: PlanSheetReader.SheetUnit, to coolDown: inout PlannedUnit) {
        let prefixes = ["CD": "Cool Down", "WD": "Walking Drills", "HM": "Hurdle Mobility"]
        var other: [String] = []
        for line in unit.lines {
            let cleaned = line.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "“", with: "").replacingOccurrences(of: "”", with: "")
            if let match = cleaned.firstMatch(of: /(?:([A-Z]{2})\s+)?Series\s+([A-Za-z0-9]+)/) {
                let prefix = match.1.flatMap { prefixes[String($0)] } ?? tidy(unit.heading)
                coolDown.seriesNames.append("\(prefix) Series \(match.2)")
            } else {
                other.append(line)
            }
        }
        if !other.isEmpty {
            let note = "\(tidy(unit.heading)): \(other.joined(separator: ", "))"
            coolDown.details = coolDown.details.isEmpty ? note : coolDown.details + "\n" + note
        }
    }

    /// "LIFT WEIGHTS" → "Lift Weights"; mixed-case text is left alone.
    private static func tidy(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let letters = trimmed.filter(\.isLetter)
        return !letters.isEmpty && letters == letters.uppercased() ? trimmed.capitalized : trimmed
    }
}

// MARK: - Workout shorthand

/// Reads a coach's workout shorthand, like "2 x Accels + 2 Wickets + 3 x 20M = BLOCKS R: 4",
/// "SS: 1x150 + 2x3x50 R: 8/2/5", or "LS: 1x60/80/110M R: 7", into separate items.
enum WorkoutShorthand {
    struct Parsed {
        var sets: [PlannedSet] = []
        var exercises: [UnitExercise] = []
        var notes: [String] = []
    }

    /// Words that name a kind of rep, so "Tempo: 6x200" is six 200s called Tempo.
    private static let sessionLabels: Set<String> = [
        "tempo", "flys", "fly", "accels", "accel", "accelerations", "blocks", "block", "starts", "start",
        "hills", "hill", "wickets", "strides", "drills", "plyos", "bounds", "relay", "relays", "speed",
        "endurance", "pace", "intervals", "ladder", "ladders", "runs", "reps", "buildups", "sleds",
    ]

    /// `nil` when the line doesn't look like shorthand this understands.
    static func parse(_ line: String, groups: [EventGroup]) -> Parsed? {
        var text = line.trimmingCharacters(in: .whitespaces)
        var result = Parsed()

        // "Hip Thrust Complex = 1 Set + 10 Reps (Complete Russian Hamstring w/ Partner)"
        if let match = text.wholeMatch(of: /(?i)(.+?)\s*=\s*(\d+)\s*sets?\s*\+\s*(\d+)\s*reps?\s*(?:\((.*)\))?/),
           let sets = Int(match.2), let reps = Int(match.3) {
            result.exercises.append(UnitExercise(name: String(match.1), sets: sets, reps: reps, notes: match.4.map(String.init) ?? ""))
            return result
        }

        // "SS:" or "LS:" at the start: these items are only for that group. "Macaria:" is for one
        // athlete. "Tempo:" is a name for the items, not a group. "R:" is rest, read below.
        var groupID: String?
        var prefixLabel = ""
        if let match = text.prefixMatch(of: /([A-Za-z]{1,12}):\s*/), match.1.lowercased() != "r" {
            let word = String(match.1)
            if let known = GroupMatcher.knownGroupID(for: word, in: groups) {
                groupID = known
            } else if sessionLabels.contains(word.lowercased()) {
                prefixLabel = tidy(word)
            } else {
                groupID = GroupMatcher.athleteID(for: word)
            }
            text = String(text[match.range.upperBound...])
        }

        // "R: 8/2/5 - ALL SPIKES": rest in minutes, and anything after it is a note.
        var rests: [Int] = []
        if let match = text.firstMatch(of: /(?i)\bR:\s*([\d.]+(?:\/[\d.]+)*)(.*)$/) {
            rests = match.1.split(separator: "/").compactMap { Double($0) }.map { Int(($0 * 60).rounded()) }
            let after = String(match.2).trimmingCharacters(in: CharacterSet(charactersIn: " -"))
            if !after.isEmpty { result.notes.append(after) }
            text = String(text[..<match.range.lowerBound])
        }

        for part in text.components(separatedBy: "+") {
            var item = part.trimmingCharacters(in: .whitespaces)
            guard !item.isEmpty else { continue }

            // "3 x 20M = BLOCKS": the label after "=".
            var label = prefixLabel
            if let equals = item.range(of: "=") {
                label = tidy(String(item[equals.upperBound...]))
                item = String(item[..<equals.lowerBound]).trimmingCharacters(in: .whitespaces)
            }

            // Counts are ASCII digits, a few long: anything else (other scripts' digits, a huge
            // number) falls through to a note rather than being read as reps.
            if let match = item.wholeMatch(of: /(?i)(\d{1,4})\s*x\s*(\d{1,4})\s*x\s*(\d{1,5})\s*m?/.asciiOnlyDigits()),
               let sets = Int(match.1), let reps = Int(match.2), let meters = Int(match.3) {
                // "2x3x50": 2 sets of 3 reps of 50m.
                result.sets.append(makeSet(label: label, sets: sets, reps: reps, meters: meters, groupID: groupID))
            } else if let match = item.wholeMatch(of: /(?i)(\d{1,4})\s*x\s*(\d{1,5}(?:\/\d{1,5})+)\s*m?/.asciiOnlyDigits()),
                      let reps = Int(match.1) {
                // "1x40/60/75M": one item per distance.
                for meters in match.2.split(separator: "/").compactMap({ Int($0) }) {
                    result.sets.append(makeSet(label: label, sets: 1, reps: reps, meters: meters, groupID: groupID))
                }
            } else if let match = item.wholeMatch(of: /(?i)(\d{1,4})\s*x\s*(\d{1,5})\s*m?/.asciiOnlyDigits()),
                      let reps = Int(match.1), let meters = Int(match.2) {
                // "3 x 20M" or "1x150".
                result.sets.append(makeSet(label: label, sets: 1, reps: reps, meters: meters, groupID: groupID))
            } else if let match = item.wholeMatch(of: /(?i)(\d{1,4})\s*(?:x\s*)?([A-Za-z][A-Za-z ]*)/.asciiOnlyDigits()),
                      let reps = Int(match.1) {
                // "2 x Accels" or "2 Wickets": reps with no distance.
                result.sets.append(makeSet(label: tidy(String(match.2)), sets: 1, reps: reps, meters: nil, groupID: groupID))
            } else {
                // Something like "Bounds" with no count: keep it as a note.
                result.notes.append(item)
            }
        }

        guard !result.sets.isEmpty || !result.exercises.isEmpty else { return nil }

        // One rest value applies to every item. With several ("8/2/5"), the first is after the
        // first item, then between reps, then between sets.
        if rests.count == 1 {
            for index in result.sets.indices { result.sets[index].restSeconds = rests[0] }
        } else if rests.count > 1 {
            for index in result.sets.indices {
                if index == 0 {
                    result.sets[index].restSeconds = rests[0]
                } else {
                    result.sets[index].restSeconds = rests[1]
                    if rests.count > 2, result.sets[index].setCount > 1 {
                        result.sets[index].setRestSeconds = rests[2]
                    }
                }
            }
        }
        return result
    }

    private static func makeSet(label: String, sets: Int, reps: Int, meters: Int?, groupID: String?) -> PlannedSet {
        var set = PlannedSet()
        set.label = label
        set.setCount = max(sets, 1)
        set.reps = max(reps, 1)
        set.distanceMeters = meters
        set.groupID = groupID
        return set
    }

    private static func tidy(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let letters = trimmed.filter(\.isLetter)
        return !letters.isEmpty && letters == letters.uppercased() ? trimmed.capitalized : trimmed
    }
}
