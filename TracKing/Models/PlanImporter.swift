import Foundation
import FoundationModels
import FirebaseCore
import FirebaseAILogic
import PDFKit
import UIKit

// MARK: - What the model fills in

// These mirror the Library's plan types, kept simple (no optionals) so they also fit the
// on-device model's 4K-token window alongside the document. Zero or empty means "not listed".

@Generable(description: "A week of a track and field practice plan")
struct ImportedWeek {
    @Guide(description: "The week's date as written, as month/day, e.g. 11/16 from Week of 11/16. Empty if not listed.")
    var weekOf: String
    @Guide(description: "Training phase, e.g. General Prep or Competition. Empty if not listed.")
    var phase: String
    @Guide(description: "The week's focus, e.g. Deload or Speed. Empty if not listed.")
    var focus: String
    @Guide(description: "Notes for the whole week, e.g. Meso 5 Micro 4, themes, or reminders")
    var notes: String
    @Guide(description: "Start times written once for the whole week, e.g. Practice 1:30 PM in the header. Empty if every day lists its own.")
    var startTimes: [ImportedStartTime]
    @Guide(description: "Every day in the plan, Monday through Sunday")
    var days: [ImportedWeekDay]
}

@Generable
struct ImportedWeekDay {
    @Guide(description: "Monday, Tuesday, Wednesday, Thursday, Friday, Saturday, or Sunday")
    var weekday: String
    var day: ImportedDay
}

@Generable(description: "One day of a track and field practice plan")
struct ImportedDay {
    @Guide(description: "Short title for the day, e.g. Speed Endurance. Empty if it's a rest day.")
    var title: String
    @Guide(description: "This day's practice start times, one per group if the coach lists several. Copy them for every practice day that shows one.")
    var startTimes: [ImportedStartTime]
    @Guide(description: "The units in order: warm-up first, then the workout, then cool down.")
    var units: [ImportedUnit]
    @Guide(description: "Everything else for the day in the coach's words: lifting, recovery, ice bath, rest, reminders")
    var notes: String
    @Guide(description: "Items that don't clearly belong in the warm-up, the workout, the cool-down, or the day's notes. Ask instead of guessing; leave these out of the units.")
    var questions: [ImportedQuestion]
}

@Generable(description: "Something in the plan that doesn't clearly fit a section, for the coach to place")
struct ImportedQuestion {
    @Guide(description: "The item exactly as the coach wrote it")
    var item: String
    @Guide(description: "A short name for it as its own section, e.g. Hurdle Mobility")
    var suggestedTitle: String
    @Guide(description: "The closest kind of section if it became its own")
    var suggestedKind: ImportedKind
}

@Generable
struct ImportedStartTime {
    @Guide(description: "Men, Women, an event group, or empty for everyone. Never an activity like Practice or Lift.")
    var who: String
    @Guide(description: "The start time with AM or PM, e.g. 1:30 PM. For a range like 1:30-3:30 PM, just the start.")
    var time: String
}

@Generable
struct ImportedUnit {
    var kind: ImportedKind
    var title: String
    @Guide(description: "Any other instructions for this unit, in the coach's words")
    var details: String
    @Guide(description: "Named routines, e.g. Warm Up Series A, CD Series C, Shin Circuit")
    var routines: [String]
    @Guide(description: "Timed running reps, e.g. 2x120 @ 85%")
    var sets: [ImportedSet]
    @Guide(description: "Lifting or strength exercises, e.g. Hip Thrust Complex 2 sets of 8")
    var exercises: [ImportedExercise]
    @Guide(description: "Notes for one group or athlete, e.g. Hurdlers = above + drills. In a warm-up or cool-down, a routine one group does instead is a note whose text is just the routine's name.")
    var groupNotes: [ImportedNote]
}

@Generable
enum ImportedKind {
    case warmUp, running, mobility, drills, plyometrics, strength, coolDown, rehab, recovery, lifestyle, activeRest
}

@Generable
struct ImportedSet {
    @Guide(description: "A name the coach gave these reps, e.g. Blocks or Flys, else empty. Groups go in onlyFor, not here.")
    var label: String
    @Guide(description: "Number of sets, usually 1")
    var sets: Int
    var reps: Int
    @Guide(description: "Distance in meters, 0 if none")
    var meters: Int
    @Guide(description: "Effort percent, 0 if none")
    var intensityPercent: Int
    @Guide(description: "Leave empty; mention the surface in the unit's details instead")
    var surface: String
    @Guide(description: "Rest between reps in minutes, 0 if none")
    var restMinutes: Double
    @Guide(description: "Rest between sets in minutes, 0 if none")
    var setRestMinutes: Double
    @Guide(description: "Group or athlete this set is only for, else empty")
    var onlyFor: String
    var goals: [ImportedGoal]
}

@Generable
struct ImportedGoal {
    @Guide(description: "Men, Women, or empty for everyone")
    var who: String
    @Guide(description: "Pace per 100m in seconds, the number in parentheses. 0 if none.")
    var pacePer100: Double
    @Guide(description: "Goal time in seconds")
    var seconds: Double
    @Guide(description: "Upper end of a range like 9-10, else 0")
    var upTo: Double
}

@Generable
struct ImportedExercise {
    var name: String
    var sets: Int
    var reps: Int
    var notes: String
}

@Generable
struct ImportedNote {
    @Guide(description: "The group or athlete, e.g. Hurdlers or Macaria")
    var who: String
    var text: String
}

@Generable(description: "A track workout split into separate items")
struct ImportedWorkout {
    @Guide(description: "Each separate running item, in order")
    var items: [ImportedSet]
    @Guide(description: "Strength or mobility exercises, if any")
    var exercises: [ImportedExercise]
}

@Generable(description: "Named warm-up, cool-down, or drill routines and their drills")
struct ImportedRoutines {
    var routines: [ImportedRoutine]
}

@Generable
struct ImportedRoutine {
    var name: String
    @Guide(description: "warmUp for warm-ups, coolDown for cool-downs, drills for drill series, mobility, and so on")
    var kind: ImportedKind
    @Guide(description: "Each drill in order, with reps or distance as written, e.g. A Skips 2x20m")
    var drills: [String]
    @Guide(description: "Notes for the whole routine in the coach's words, else empty")
    var notes: String
}

// MARK: - Importer

/// Reads a coach's PDF (usually an Excel sheet saved as PDF) and fills in Library plans. Gemini
/// reads it first, since coaches' layouts vary too much for fixed rules; Apple's on-device model
/// and the column reader are the fallback when Gemini can't be reached. Pages are sent as pictures
/// along with the text, since grid layouts come out jumbled as plain text. Nothing is saved:
/// results open in the editor for review.
enum PlanImporter {
    enum ImportError: LocalizedError {
        case unreadable
        case modelUnavailable(String)
        case geminiUnavailable
        case geminiFailed
        /// The Gemini account's prepaid credits ran out, so Google turns every request down.
        case geminiOutOfCredits
        /// Too many requests for the plan's limits; it works again after a short wait.
        case geminiBusy
        /// The Vertex AI API isn't turned on for the Firebase project yet.
        case geminiNotEnabled
        /// Gemini took longer than the app waits for one request.
        case geminiTimedOut

        var errorDescription: String? {
            switch self {
            case .unreadable: "This PDF couldn't be read. Try exporting it again."
            case .modelUnavailable(let reason): reason
            case .geminiUnavailable: "Online reading isn't set up."
            case .geminiFailed: "Couldn't read it online. Check your connection and try again."
            case .geminiOutOfCredits: "Online reading is paused: the Gemini account's billing needs attention. Check billing for the Firebase project, then try again."
            case .geminiBusy: "Online reading is busy right now. Wait a minute and try again."
            case .geminiTimedOut: "Reading took too long. Try again, or split the PDF into smaller files."
            case .geminiNotEnabled: "Online reading isn't turned on for this app's Firebase project yet. Enable the Vertex AI API (Firebase console > AI Logic), wait a few minutes, then try again."
            }
        }

        /// Sorts Gemini's error by what the coach (or the app's owner) can do about it.
        static func fromGemini(_ error: any Error) -> ImportError {
            let text = String(describing: error).lowercased()
            if text.contains("timed out") || (error as NSError).code == NSURLErrorTimedOut {
                return .geminiTimedOut
            }
            if text.contains("has not been used in project") || text.contains("it is disabled") || text.contains("service_disabled") {
                return .geminiNotEnabled
            }
            if text.contains("credits are depleted") || text.contains("billing") {
                return .geminiOutOfCredits
            }
            if text.contains("resource_exhausted") || text.contains("quota") || text.contains("rate limit") || text.contains("429") {
                return .geminiBusy
            }
            return .geminiFailed
        }
    }

    /// Why the on-device model can't be used, or `nil` if it's ready.
    static var unavailableReason: String? {
        #if targetEnvironment(simulator)
        // The model reports ready in the Simulator, but every request fails there.
        return "Apple Intelligence doesn't run in the Simulator. Use a real iPhone to read without Gemini."
        #else
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.deviceNotEligible):
            return "This iPhone doesn't support Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Turn on Apple Intelligence in Settings to read documents."
        case .unavailable(.modelNotReady):
            return "Apple Intelligence is still downloading. Try again in a few minutes."
        case .unavailable:
            return "Apple Intelligence isn't available right now."
        }
        #endif
    }

    /// The document's text and a picture of each page.
    struct Document {
        let text: String
        let pages: [CGImage]
        let fileName: String
        /// The week read straight from the grid, when the PDF is laid out with a column per day.
        let sheet: PlanSheetReader.SheetWeek?
        /// Each page's own text, so a long booklet can be read a few pages at a time.
        var pageTexts: [String] = []

        /// Pages `range` as their own document, for reading in batches.
        func pages(_ range: Range<Int>) -> Document {
            let range = range.clamped(to: pages.indices)
            let texts = pageTexts.indices.contains(range.lowerBound) ? pageTexts[range.clamped(to: pageTexts.indices)].joined(separator: "\n") : text
            return Document(text: texts, pages: Array(pages[range]), fileName: fileName, sheet: nil)
        }
    }

    /// Reads a PDF's text and a picture of up to `maxPages` pages. Plans are a page or two; a
    /// warm-up booklet can be many more.
    static func load(_ url: URL, maxPages: Int = 5) throws -> Document {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        guard let pdf = PDFDocument(url: url) else { throw ImportError.unreadable }

        var pages: [CGImage] = []
        for index in 0..<min(pdf.pageCount, maxPages) {
            guard let page = pdf.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            // Big enough to read small spreadsheet text; the framework scales it for the model.
            let scale = 2000 / max(bounds.width, bounds.height)
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            if let image = page.thumbnail(of: size, for: .mediaBox).cgImage {
                pages.append(image)
            }
        }
        let text = (pdf.string ?? "")
            .replacingOccurrences(of: "\n\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let pageTexts = (0..<pages.count).map { pdf.page(at: $0)?.string ?? "" }
        return Document(
            text: text,
            pages: pages,
            fileName: url.deletingPathExtension().lastPathComponent,
            sheet: PlanSheetReader.read(pdf),
            pageTexts: pageTexts
        )
    }

    private static let instructions = """
        You read track and field practice plans written by coaches, often spreadsheets saved as PDF. \
        Copy what the coach wrote; don't invent anything. Times like (13.5) 16.0 mean a pace per \
        100m of 13.5 and a goal of 16.0 seconds. M is men, W is women. R: 6 means 6 minutes rest.
        """

    private static let workoutInstructions = """
        Split a track coach's workout shorthand into separate items. Copy only what's written.
        "+" separates items. "2 x Accels" is 2 reps of Accels with no distance. \
        "3 x 20M = BLOCKS" is 3 reps of 20 meters labeled Blocks. "2x3x50" is 2 sets of 3 reps of 50 meters. \
        "1x40/60/75M" is three items: 40, 60, and 75 meters, 1 rep each. \
        "SS:" or "LS:" at the start means those items are only for SS or LS. \
        "R: 4" is 4 minutes rest between reps. "R: 8/2/5" means 8 minutes after the first item, \
        then 2 minutes between reps and 5 minutes between sets. \
        Only add goals when the coach wrote goal times. \
        "Hip Thrust Complex = 1 Set + 10 Reps" is an exercise, not a running item.
        """

    // MARK: Gemini

    /// The Gemini model that reads documents, through Firebase AI Logic on Vertex AI (Google
    /// Cloud's pay-as-you-go billing on the Blaze plan, like CommunicAI, and not used to train
    /// Google's models). One name to change when Google ships a newer model.
    static let geminiModelName = "gemini-4-hydrogen"

    private static let geminiInstructions = """
        You read track and field practice plans that coaches write. They're usually Excel or Google \
        Sheets saved as PDF, but any layout is possible: a column per day, a row per day, a list, or paragraphs.
        Copy what the coach wrote; never invent workouts, times, or rests. If something doesn't fit a \
        field, put it in a unit's details or the day's notes instead of dropping it.
        The app builds every day in three parts, in practice order:
        1. Warm-up (kind warmUp): named warm-up routines in routines, and anything else for the warm-up \
        (bands, activation, build-ups, drills before the workout) in details. When one group does a \
        different saved routine, add a group note for that group whose text is just the routine's name.
        2. Workout (kind running): only reps a coach would time, in order, in sets. Put everything else \
        about the workout (recovery between reps, accelerations or strides with no distance, \
        instructions, extra work for one group) in its details or group notes. Use one running unit per day.
        3. Cool-down (kind coolDown): like the warm-up, for what comes after the workout.
        Lifting, recovery, ice baths, and reminders go in the day's notes. Don't use other kinds of \
        units; drills, mobility, or plyometrics belong in the warm-up if they come before the workout and \
        the cool-down if after.
        Start times: fill in each practice day's start times. Check every day, not just the first. A time \
        written once for the whole week (a header or title row) goes in the week's start times.
        Shorthand coaches use: "2x3x50" is 2 sets of 3 reps of 50 meters. "3 x 20M = BLOCKS" is 3 reps \
        of 20 meters labeled Blocks. "1x40/60/75M" is three items: 40, 60, and 75 meters. \
        "(13.5) 16.0" is a pace per 100m of 13.5 and a goal of 16.0 seconds. A range like 17-18 is a goal \
        of 17 up to 18. M is men and W is women: give each their own goal when the coach lists both. \
        "@ 85%" is the effort percent; a rep with a percent and no time has no goal. "R: 4" is 4 minutes \
        rest between reps. "R: 8/2/5" is 8 minutes after the first item, then 2 between reps and 5 between \
        sets. "SS:" or "LS:" at the start of a line means those items are only for that group. \
        "Hip Thrust Complex = 1 Set + 10 Reps" is an exercise for the day's notes.
        Put each item in the part the coach wrote it under. Only when the sheet doesn't say, use what \
        coaches usually do. If an item still doesn't clearly belong anywhere, don't guess: add it to the \
        day's questions and leave it out of the units.
        When the plan names a saved routine, put its name in the unit's routines and don't copy its drills.
        The coach's reading guide, if given, describes their own sheets and always wins over these rules.
        """

    /// What Gemini should know about this team, so names come back the way the app spells them,
    /// plus the coach's reading guide and anything they noted for this one document.
    static func teamContext(groups: [EventGroup], routineNames: [String], guide: String = "", note: String = "") -> String {
        var lines: [String] = []
        let guide = guide.trimmingCharacters(in: .whitespacesAndNewlines)
        if !guide.isEmpty {
            lines.append("The coach's reading guide for their sheets:\n\(guide)")
        }
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty {
            lines.append("The coach's note about this document: \(note)")
        }
        if !groups.isEmpty {
            lines.append("The team's groups: \(groups.map(\.name).joined(separator: ", ")).")
        }
        if !routineNames.isEmpty {
            lines.append("""
                Routines saved in the coach's Library: \(routineNames.joined(separator: ", ")). When the plan \
                refers to one, even in shorthand like CD Series C, use the exact name from this list. If it \
                names a routine that isn't on the list, keep the name as written.
                """)
        }
        return lines.joined(separator: "\n")
    }

    /// Asks Gemini with every page as a picture plus the PDF's text. No 4K limit here, so a
    /// whole week fits in one request.
    private static func respondWithGemini<Content: Generable>(
        generating type: Content.Type,
        document: Document,
        context: String,
        task: String
    ) async throws -> Content {
        guard FirebaseApp.app() != nil else { throw ImportError.geminiUnavailable }
        // Reading with Gemini through Foundation Models needs iOS 27. On iOS 26 the caller
        // falls back to reading on the iPhone.
        guard #available(iOS 27, *) else { throw ImportError.geminiUnavailable }
        let gemini = FirebaseAI.firebaseAI(backend: .agentPlatform(), useLimitedUseAppCheckTokens: true).geminiLanguageModel(name: geminiModelName)
        let session = LanguageModelSession(model: gemini, instructions: geminiInstructions)
        do {
            return try await session.respond(generating: type) {
                task
                context
                "Document text (columns can come out jumbled; trust the page pictures for layout):"
                String(document.text.prefix(30_000))
                for page in document.pages {
                    Attachment(page)
                }
            }.content
        } catch {
            print("Gemini import failed: \(error)")
            throw ImportError.fromGemini(error)
        }
    }

    /// Reads a whole week with Gemini. `context` comes from `teamContext`.
    static func geminiWeek(in document: Document, context: String) async throws -> ImportedWeek {
        try await respondWithGemini(
            generating: ImportedWeek.self,
            document: document,
            context: context,
            task: "This document is a weekly practice plan. Fill in the week and every day in it. Rest days get an empty title and no units."
        )
    }

    /// Reads a document holding one practice with Gemini.
    static func geminiDay(in document: Document, context: String) async throws -> ImportedDay {
        try await respondWithGemini(
            generating: ImportedDay.self,
            document: document,
            context: context,
            task: "This document holds one practice. Fill in that day."
        )
    }

    /// Pages per request when reading a booklet. Each request has to finish within the SDK's
    /// time limit, and dense pages can hold dozens of routines, so batches stay small.
    static let booklet = (pagesPerBatch: 3, overlap: 1, atOnce: 4)

    /// The page ranges a booklet is read in. Each starts one page before the last ended, so a
    /// routine that runs across a page break is whole in at least one batch.
    static func batches(pageCount: Int) -> [Range<Int>] {
        guard pageCount > booklet.pagesPerBatch else { return [0..<pageCount] }
        let step = booklet.pagesPerBatch - booklet.overlap
        return stride(from: 0, to: pageCount - booklet.overlap, by: step).map { start in
            start..<min(start + booklet.pagesPerBatch, pageCount)
        }
    }

    /// Reads every named routine and its drills with Gemini, a few pages at a time and a few
    /// batches at once. `progress` hears each batch as it finishes, by index into `batches`.
    static func geminiRoutines(
        in document: Document,
        context: String,
        progress: @MainActor @escaping (Int, Result<Int, any Error>) -> Void = { _, _ in }
    ) async throws -> ImportedRoutines {
        let ranges = batches(pageCount: document.pages.count)
        var found: [Int: [ImportedRoutine]] = [:]
        var firstError: (any Error)?

        try await withThrowingTaskGroup(of: (Int, Result<[ImportedRoutine], any Error>).self) { group in
            var next = 0
            func addNext() {
                guard next < ranges.count else { return }
                let index = next, range = ranges[index]
                next += 1
                group.addTask {
                    do {
                        let part = try await respondWithGemini(
                            generating: ImportedRoutines.self,
                            document: document.pages(range),
                            context: context,
                            task: routinesTask(range: range, of: document.pages.count)
                        )
                        return (index, .success(part.routines))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            for _ in 0..<booklet.atOnce { addNext() }
            for try await (index, result) in group {
                switch result {
                case .success(let routines):
                    found[index] = routines
                    await progress(index, .success(routines.count))
                case .failure(let error):
                    firstError = firstError ?? error
                    await progress(index, .failure(error))
                }
                addNext()
            }
        }

        // Nothing read at all: report why. Otherwise keep what was read.
        if found.isEmpty, let firstError { throw firstError }
        return ImportedRoutines(routines: merge(ranges.indices.flatMap { found[$0] ?? [] }))
    }

    /// What to ask for each batch of a booklet. Kept general on purpose: every coach's booklet
    /// is laid out differently, and the coach's reading guide and note (in the context) are where
    /// their own layout and names are explained.
    private static func routinesTask(range: Range<Int>, of total: Int) -> String {
        let pages = total > range.count ? " These are pages \(range.lowerBound + 1)-\(range.upperBound) of \(total)." : ""
        return """
            This is a booklet of named routines: warm-ups, cool-downs, drill series, mobility circuits.\(pages) \
            List every routine on these pages, with its name as the coach wrote it, its kind, and its drills \
            in order. Keep reps, distances, and cues with each drill. A routine can be made of other routines \
            (each line names one); list those too, with each line as written. If several sections reuse the \
            same routine names, add the section's name so each routine's name is unique. Skip pages that \
            aren't routines.
            """
    }

    /// One of each routine, in booklet order. A routine read in two batches (the same name and
    /// some of the same drills) keeps the fuller read. Two different routines that came back
    /// with the same name are both kept, the second as "Name (2)", for the coach to rename.
    static func merge(_ routines: [ImportedRoutine]) -> [ImportedRoutine] {
        var order: [String] = []
        var best: [String: ImportedRoutine] = [:]
        for var routine in routines where !routine.name.trimmingCharacters(in: .whitespaces).isEmpty {
            var key = routine.name.lowercased().trimmingCharacters(in: .whitespaces)
            var copy = 2
            while let existing = best[key], !sharesDrills(existing, routine) {
                routine.name = "\(routine.name.trimmingCharacters(in: .whitespaces)) (\(copy))"
                key = routine.name.lowercased()
                copy += 1
            }
            if let existing = best[key] {
                // Keep the name as first written, with the fuller list of drills.
                if routine.drills.count > existing.drills.count {
                    best[key] = ImportedRoutine(name: existing.name, kind: routine.kind, drills: routine.drills, notes: routine.notes.isEmpty ? existing.notes : routine.notes)
                }
            } else {
                order.append(key)
                best[key] = routine
            }
        }
        return order.compactMap { best[$0] }
    }

    /// Whether two reads look like the same routine: at least one drill in common.
    private static func sharesDrills(_ a: ImportedRoutine, _ b: ImportedRoutine) -> Bool {
        let drills = Set(a.drills.map { $0.lowercased().trimmingCharacters(in: .whitespaces) })
        return b.drills.contains { drills.contains($0.lowercased().trimmingCharacters(in: .whitespaces)) }
    }

    // MARK: On this iPhone

    /// Splits one day's workout lines (already pulled from the right column) into items.
    /// Returns `nil` if Apple Intelligence isn't available, so the lines are kept as notes instead.
    static func workout(lines: [String], groups: [EventGroup]) async -> SheetDayBuilder.ParsedWorkout? {
        guard unavailableReason == nil else { return nil }
        do {
            let session = LanguageModelSession(instructions: workoutInstructions)
            let parsed = try await session.respond(generating: ImportedWorkout.self) {
                lines.joined(separator: "\n")
            }.content
            return SheetDayBuilder.ParsedWorkout(
                sets: parsed.items.filter { $0.reps > 0 }.map { $0.plannedSet(groups: groups) },
                exercises: parsed.exercises.filter { !$0.name.isEmpty }.map {
                    UnitExercise(name: $0.name, sets: max($0.sets, 1), reps: max($0.reps, 1), notes: $0.notes)
                }
            )
        } catch {
            print("Workout parsing failed: \(error)")
            return nil
        }
    }

    /// Reads one weekday's column from a weekly plan.
    static func day(_ weekday: String, in document: Document) async throws -> ImportedDay {
        try await respond(generating: ImportedDay.self, document: document) {
            """
            This weekly plan has one column per day. Read only the \(weekday) column, top to bottom, \
            and fill in that day. If \(weekday) is a rest day or empty, give an empty title and no units.
            """
        }
    }

    /// Reads a document that holds a single day's workout.
    static func singleDay(in document: Document) async throws -> ImportedDay {
        try await respond(generating: ImportedDay.self, document: document) {
            "This document holds one practice. Fill in that day."
        }
    }

    /// Reads every named routine (warm-ups, cool-downs, drill series) and its drills.
    static func routines(in document: Document) async throws -> ImportedRoutines {
        try await respond(generating: ImportedRoutines.self, document: document) {
            "List every named warm-up, cool-down, or drill routine in this document, with its drills in order."
        }
    }

    /// Asks with the page images and text, then with text alone if that doesn't fit the model.
    private static func respond<Content: Generable>(
        generating type: Content.Type,
        document: Document,
        task: () -> String
    ) async throws -> Content {
        if let reason = unavailableReason {
            throw ImportError.modelUnavailable(reason)
        }
        let request = task()
        let text = String(document.text.prefix(6000))

        // iOS 26's on-device model reads text only; page pictures need iOS 27.
        guard #available(iOS 27, *) else {
            let session = LanguageModelSession(instructions: instructions)
            return try await session.respond(generating: type) {
                request
                "Document text:"
                String(text.prefix(4000))
            }.content
        }
        do {
            let session = LanguageModelSession(instructions: instructions)
            return try await session.respond(generating: type) {
                request
                "Document text:"
                text
                for page in document.pages.prefix(1) {
                    Attachment(page)
                }
            }.content
        } catch LanguageModelError.contextSizeExceeded {
            // The page image plus text was too much for the on-device model; try the text alone.
            let session = LanguageModelSession(instructions: instructions)
            return try await session.respond(generating: type) {
                request
                "Document text:"
                String(text.prefix(4000))
            }.content
        }
    }
}

// MARK: - Into Library plans

extension ImportedWeek {
    /// The seven days in the Library's order, Monday first. Days the plan skips are rest days.
    func plannedDays(groups: [EventGroup]) -> [PlannedDay] {
        Calendar.weekdayNames.map { weekday in
            let match = days.first { $0.weekday.lowercased().hasPrefix(weekday.lowercased().prefix(3)) }
            guard let day = match?.day else { return PlannedDay() }
            // A practice day without its own time gets the week's, e.g. one from the header.
            let isPractice = !day.units.isEmpty
            let inherited = isPractice && day.startTimes.isEmpty ? startTimes : []
            return day.plannedDay(groups: groups, extraStartTimes: inherited)
        }
    }

    /// The Monday of "11/16", picking the year closest to today.
    var startDate: Date? {
        let parts = weekOf.split(separator: "/").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count >= 2 else { return nil }
        return PlanSheetReader.mondayNear(month: parts[0], day: parts[1])
    }
}

extension ImportedDay {
    /// Turns what the model read into a Library day, matching group names to the team's groups.
    /// Start times go on the warm-up, the way the day editor shows them.
    func plannedDay(groups: [EventGroup], extraStartTimes: [ImportedStartTime] = []) -> PlannedDay {
        var units = units.map { $0.plannedUnit(groups: groups) }
        var times: [GroupStartTime] = []
        for start in startTimes + extraStartTimes {
            guard var time = GroupStartTime(parsing: start.time) else { continue }
            switch start.who.lowercased().trimmingCharacters(in: .whitespaces) {
            case "men", "m", "boys": time.groupID = TrainingGroup.men.id
            case "women", "w", "girls": time.groupID = TrainingGroup.women.id
            // Only the team's own groups: a word like "Practice" isn't an athlete, and a time
            // for a group nobody's in would be hidden from everyone.
            default: time.groupID = GroupMatcher.knownGroupID(for: start.who, in: groups)
            }
            // One time per group.
            if !times.contains(where: { $0.groupID == time.groupID }) {
                times.append(time)
            }
        }
        if !times.isEmpty {
            if let warmUp = units.firstIndex(where: { $0.kind == .warmUp }) {
                units[warmUp].startTimes = (units[warmUp].startTimes ?? []) + times
            } else {
                units.insert(PlannedUnit(kind: .warmUp, title: "Warm Up", startTimes: times), at: 0)
            }
        }
        return PlannedDay(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            units: units
        )
    }
}

extension ImportedUnit {
    func plannedUnit(groups: [EventGroup]) -> PlannedUnit {
        let unitKind = kind.unitKind
        return PlannedUnit(
            kind: unitKind,
            title: title.isEmpty ? unitKind.title : title,
            details: details,
            seriesNames: routines.filter { !$0.isEmpty },
            groupNotes: groupNotes.filter { !$0.text.isEmpty }.map {
                GroupNote(groupID: GroupMatcher.groupID(for: $0.who, in: groups), text: $0.text)
            },
            exercises: exercises.filter { !$0.name.isEmpty }.map {
                UnitExercise(name: $0.name, sets: max($0.sets, 1), reps: max($0.reps, 1), notes: $0.notes)
            },
            sets: sets.filter { $0.reps > 0 }.map { $0.plannedSet(groups: groups) }
        )
    }
}

extension ImportedSet {
    func plannedSet(groups: [EventGroup]) -> PlannedSet {
        var plannedSet = PlannedSet()
        plannedSet.label = label
        plannedSet.setCount = max(sets, 1)
        plannedSet.reps = max(reps, 1)
        plannedSet.distanceMeters = meters > 0 ? meters : nil
        plannedSet.intensityPercent = intensityPercent > 0 ? intensityPercent : nil
        plannedSet.surface = surface
        plannedSet.restSeconds = Int((restMinutes * 60).rounded())
        plannedSet.setRestSeconds = plannedSet.setCount > 1 ? Int((setRestMinutes * 60).rounded()) : 0
        plannedSet.groupID = GroupMatcher.groupID(for: onlyFor, in: groups)
        plannedSet.targets = goals.filter { $0.seconds > 0 }.map { goal in
            GroupTarget(
                groupID: GroupMatcher.genderID(for: goal.who),
                pacePer100: goal.pacePer100 > 0 ? goal.pacePer100 : nil,
                goalSeconds: goal.seconds,
                goalMaxSeconds: goal.upTo > goal.seconds ? goal.upTo : nil
            )
        }
        return plannedSet
    }
}

extension ImportedKind {
    var unitKind: UnitKind {
        switch self {
        case .warmUp: .warmUp
        case .running: .running
        case .mobility: .mobility
        case .drills: .drills
        case .plyometrics: .plyometrics
        case .strength: .strength
        case .coolDown: .coolDown
        case .rehab: .rehab
        case .recovery: .recovery
        case .lifestyle: .lifestyle
        case .activeRest: .activeRest
        }
    }
}

extension GroupStartTime {
    /// Reads the first time in text like "1:30 PM", "1:30pm", "1:30 p.m.", "13:30", "2 PM", or
    /// a range like "1:30-3:30 PM". Without AM or PM, 1 to 5 o'clock is taken as afternoon,
    /// since that's when practices are.
    init?(parsing text: String) {
        let pattern = /(?i)(\d{1,2})(?:[:.](\d{2}))?\s*(a\.?\s?m\.?|p\.?\s?m\.?)?/
        // The first number that's clearly a time: it has minutes or AM/PM. Skips dates like 11/16.
        guard let match = text.matches(of: pattern).first(where: { $0.2 != nil || $0.3 != nil }),
              let first = Int(match.1), first < 24 else { return nil }
        let minute = match.2.flatMap { Int($0) }.map { min($0, 59) } ?? 0
        var meridiem = match.3.map { $0.lowercased().filter(\.isLetter) }
        if meridiem == nil {
            // "1:30-3:30 PM": the range's AM or PM covers its start too.
            let rest = text[match.range.upperBound...]
            if let later = rest.firstMatch(of: /(?i)^\s*[-–to ]+\s*\d{1,2}(?:[:.]\d{2})?\s*(a\.?\s?m\.?|p\.?\s?m\.?)/) {
                meridiem = later.1.lowercased().filter(\.isLetter)
            }
        }
        var hour = first
        switch meridiem {
        case "pm": if hour < 12 { hour += 12 }
        case "am": if hour == 12 { hour = 0 }
        default: if (1...5).contains(hour) { hour += 12 }
        }
        self.init(groupID: nil, hour: hour, minute: minute)
    }
}

/// Matches names the coach wrote ("Hurdlers", "SS", "Macaria") to the team's groups.
enum GroupMatcher {
    static func genderID(for who: String) -> String? {
        let lowered = who.lowercased().trimmingCharacters(in: .whitespaces)
        if lowered.hasPrefix("m") { return TrainingGroup.men.id }
        if lowered.hasPrefix("w") || lowered.hasPrefix("f") { return TrainingGroup.women.id }
        return nil
    }

    /// Coaches' shorthand for groups.
    private static let aliases = ["ss": "short sprint", "ls": "long sprint", "sh": "short hurdle", "lh": "long hurdle"]

    /// Words for the men's and women's groups.
    private static let genderWords: [String: String] = [
        "m": TrainingGroup.men.id, "men": TrainingGroup.men.id, "man": TrainingGroup.men.id,
        "boys": TrainingGroup.men.id, "guys": TrainingGroup.men.id,
        "w": TrainingGroup.women.id, "women": TrainingGroup.women.id, "woman": TrainingGroup.women.id,
        "girls": TrainingGroup.women.id, "ladies": TrainingGroup.women.id,
    ]

    /// A group, or an athlete named by first name. `nil` means everyone.
    static func groupID(for who: String, in groups: [EventGroup]) -> String? {
        knownGroupID(for: who, in: groups) ?? athleteID(for: who)
    }

    /// One of the team's groups: an event group (by name, alias, or word stem), or men or women.
    /// `nil` when it names none of them.
    static func knownGroupID(for who: String, in groups: [EventGroup]) -> String? {
        let lowered = who.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lowered.isEmpty, !["everyone", "all", "team"].contains(lowered) else { return nil }
        if let gender = genderWords[lowered] { return gender }
        let name = aliases[lowered] ?? lowered
        // "short hurdle" is "Short Hurdles".
        if let match = groups.first(where: {
            let groupName = $0.name.lowercased()
            return groupName == name || groupName == name + "s" || groupName.hasPrefix(name + " ")
        }) {
            return match.groupID
        }
        // "Hurdlers" matches "Short Hurdles"; take the first group with a shared word stem.
        guard name.count >= 5 else { return nil }
        let stem = String(name.prefix(5))
        return groups.first(where: { $0.name.lowercased().contains(stem) })?.groupID
    }

    /// An athlete's own group, from how a coach names them: "Macaria", or "Sarah A." with an
    /// initial. Athletes' profiles match on their first name.
    static func athleteID(for who: String) -> String? {
        let words = who.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        guard let first = words.first, first.allSatisfy(\.isLetter) else { return nil }
        switch words.count {
        case 1:
            return TrainingGroup.athlete(String(first)).id
        case 2 where words[1].filter(\.isLetter).count == 1 && words[1].count <= 2:
            return TrainingGroup.athlete(String(first)).id
        default:
            return nil
        }
    }
}
