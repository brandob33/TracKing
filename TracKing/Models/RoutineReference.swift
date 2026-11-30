import Foundation

/// A line in one routine that names another, e.g. "Dyn Flex A x10" inside a combo warm-up,
/// meaning "do Dynamic Flex series A, 10 times". Lets a warm-up show the drills it points to.
struct RoutineReference {
    let routine: RoutineSeries
    /// What the line adds, e.g. "x10" or "x20m". Empty if nothing.
    let amount: String

    /// The routine a drill line names, if any. Names match loosely, since coaches abbreviate:
    /// "Dyn Flex A" finds "Dynamic Flexibility Series A", and "Spr Drill C" finds "Sprint Drills C".
    static func resolve(_ line: String, in routines: [RoutineSeries], excluding current: RoutineSeries? = nil) -> RoutineReference? {
        let (name, amount) = splitAmount(line)
        let key = normalized(name)
        guard !key.isEmpty else { return nil }
        guard let match = routines.first(where: { $0 !== current && normalized($0.name) == key }) else { return nil }
        return RoutineReference(routine: match, amount: amount)
    }

    /// Splits "Dyn Flex A x10" into ("Dyn Flex A", "x10"), and "Spr Drill C x20m" into
    /// ("Spr Drill C", "x20m"). Lines without an amount come back whole.
    static func splitAmount(_ line: String) -> (name: String, amount: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = trimmed.range(of: #"\s*[xX×]\s*\d+\s*(m|M)?\s*$"#, options: .regularExpression) else {
            return (trimmed, "")
        }
        let amount = trimmed[range].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "").lowercased()
        return (String(trimmed[..<range.lowerBound]), amount)
    }

    /// Coaches' short and long words for the same thing, each mapped to one spelling.
    private static let synonyms: [String: String] = [
        "dynamic": "dyn", "flexibility": "flex",
        "sprint": "spr", "spr.": "spr", "sprints": "spr",
        "drills": "drill",
        "mobility": "mob", "circuit": "",
        "warmup": "wu", "cooldown": "cd",
        "series": "",
    ]

    /// A name reduced to compare loosely: lowercase, punctuation dropped, synonyms folded,
    /// "warm up" and "cool down" joined, and filler words like "series" removed.
    static func normalized(_ name: String) -> String {
        var text = name.lowercased()
            .replacingOccurrences(of: "warm up", with: "warmup")
            .replacingOccurrences(of: "warm-up", with: "warmup")
            .replacingOccurrences(of: "cool down", with: "cooldown")
            .replacingOccurrences(of: "cool-down", with: "cooldown")
        text = text.replacingOccurrences(of: #"\(.*?\)"#, with: " ", options: .regularExpression)
        let words = text
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .map { synonyms[$0] ?? $0 }
            .filter { !$0.isEmpty }
        return words.joined(separator: " ")
    }
}
