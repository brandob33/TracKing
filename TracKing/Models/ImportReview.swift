import Foundation

/// What the coach still has to decide after a document is read: items the AI couldn't place,
/// and routine names it found that aren't in the Library. Answers are applied to the plan before
/// it opens in the editor, and any marked "Remember" become lines in the reading guide.
struct ImportReview {
    struct Question: Identifiable {
        let id = UUID()
        /// Which day it's from, by index into the imported days.
        let dayIndex: Int
        /// e.g. "Tuesday", or empty for a single workout.
        let dayName: String
        let item: String
        let suggestedTitle: String
        let suggestedKind: UnitKind
        var choice = Choice.newSection
        var remember = false
    }

    enum Choice: String, CaseIterable, Identifiable {
        case newSection, warmUp, notes, skip
        var id: Self { self }

        var title: String {
            switch self {
            case .newSection: "Its Own Section"
            case .warmUp: "Warm-up"
            case .notes: "Day Notes"
            case .skip: "Skip"
            }
        }
    }

    /// A routine the plan names that isn't in the Library, e.g. "WU-B".
    struct UnknownRoutine: Identifiable {
        let name: String
        /// The saved routine it means, or `nil` to keep the name as written.
        var linkTo: String?
        var remember = true
        var id: String { name }
    }

    var questions: [Question] = []
    var unknownRoutines: [UnknownRoutine] = []

    var isEmpty: Bool { questions.isEmpty && unknownRoutines.isEmpty }

    init() {}

    /// Collects the questions from each day the AI read, and routine names not in the Library.
    /// `days` pairs each imported day with its name, matching `planned` by index.
    init(days: [(name: String, day: ImportedDay)], planned: [PlannedDay], routineNames: [String]) {
        questions = days.enumerated().flatMap { index, entry in
            entry.day.questions
                .filter { !$0.item.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .map { question in
                    Question(
                        dayIndex: index,
                        dayName: entry.name,
                        item: question.item.trimmingCharacters(in: .whitespacesAndNewlines),
                        suggestedTitle: question.suggestedTitle.isEmpty ? "New Section" : question.suggestedTitle,
                        suggestedKind: question.suggestedKind.unitKind
                    )
                }
        }

        let saved = Set(routineNames.map { $0.lowercased() })
        var seen = Set<String>()
        for name in planned.flatMap({ $0.units.flatMap(\.seriesNames) }) {
            let key = name.lowercased()
            guard !saved.contains(key), seen.insert(key).inserted else { continue }
            unknownRoutines.append(UnknownRoutine(name: name, linkTo: Self.closest(to: name, in: routineNames)))
        }
    }

    /// A saved routine that's probably what the coach meant, e.g. "WU-B" for "Warm Up Series B":
    /// same last letter or number, and sharing the first letter.
    static func closest(to name: String, in routineNames: [String]) -> String? {
        let words = name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard let last = words.last, let first = name.lowercased().first else { return nil }
        return routineNames.first { routine in
            let routineWords = routine.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            return routineWords.last == last && routine.lowercased().first == first
        }
    }

    /// Puts each answer into the plan.
    func apply(to days: inout [PlannedDay]) {
        for question in questions where days.indices.contains(question.dayIndex) {
            var day = days[question.dayIndex]
            switch question.choice {
            case .newSection:
                let unit = PlannedUnit(kind: question.suggestedKind, title: question.suggestedTitle, details: question.item)
                // Before the cool-down, so it lands with the rest of the practice.
                let index = day.units.firstIndex { $0.kind == .coolDown } ?? day.units.endIndex
                day.units.insert(unit, at: index)
            case .warmUp:
                if let index = day.units.firstIndex(where: { $0.kind == .warmUp }) {
                    day.units[index].details = Self.appending(question.item, to: day.units[index].details)
                } else {
                    day.units.insert(PlannedUnit(kind: .warmUp, title: "Warm Up", details: question.item), at: 0)
                }
            case .notes:
                day.notes = Self.appending(question.item, to: day.notes)
            case .skip:
                break
            }
            days[question.dayIndex] = day
        }

        let links = Dictionary(unknownRoutines.compactMap { routine in routine.linkTo.map { (routine.name, $0) } }, uniquingKeysWith: { first, _ in first })
        guard !links.isEmpty else { return }
        for dayIndex in days.indices {
            for unitIndex in days[dayIndex].units.indices {
                days[dayIndex].units[unitIndex].seriesNames = days[dayIndex].units[unitIndex].seriesNames.map { links[$0] ?? $0 }
            }
        }
    }

    /// Lines for the reading guide, from the answers marked Remember.
    var guideLines: [String] {
        let fromQuestions = questions.filter(\.remember).map { question in
            switch question.choice {
            case .newSection: "\"\(question.item)\" is its own section, called \(question.suggestedTitle)."
            case .warmUp: "\"\(question.item)\" goes in the warm-up."
            case .notes: "\"\(question.item)\" goes in the day's notes."
            case .skip: "Ignore \"\(question.item)\"."
            }
        }
        let fromRoutines = unknownRoutines.filter(\.remember).compactMap { routine in
            routine.linkTo.map { "\(routine.name) means \($0)." }
        }
        return fromQuestions + fromRoutines
    }

    private static func appending(_ line: String, to text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? line : text + "\n" + line
    }
}
