import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Imports a coach's PDF into the Library: pick what's in it, choose the file, and Gemini fills
/// in the plan (or Apple Intelligence on this iPhone, if Gemini can't be reached). Gemini reads
/// the coach's reading guide first. Anything it couldn't place comes back as a question, then the
/// result opens in the normal editor so the coach can fix anything before saving.
struct PlanImportView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthModel.self) private var auth
    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @Query private var routines: [RoutineSeries]

    @State private var guide: ImportGuide?
    /// Anything the coach wants the AI to know about this one document.
    @State private var note = ""
    /// Questions to answer before the plan opens in the editor.
    @State private var review = ImportReview()
    @State private var pending: ImportResult?

    @State private var kind = Kind.week
    @State private var document: PlanImporter.Document?
    @State private var isPickingFile = false
    @State private var isReading = false
    @State private var dayProgress: [DayProgress] = []
    @State private var message: String?
    @State private var result: ImportResult?
    @AppStorage(AIImportConsent.storageKey) private var consent = AIImportConsent.undecided
    @State private var isAskingConsent = false

    enum Kind: String, CaseIterable {
        case week = "Week Plan"
        case day = "Workout"
        case routines = "Warm-ups"
    }

    struct DayProgress: Identifiable {
        let weekday: String
        var status: Status
        var id: String { weekday }

        enum Status: Equatable {
            case waiting, reading, done(String), failed(String)
        }
    }

    enum ImportResult {
        case week(WeekImport)
        case day(PlannedDay)
        case routines([ImportedRoutine])
    }

    /// Warm-up booklets can be long; plans are a page or two.
    private var maxPages: Int { kind == .routines ? 40 : 5 }

    var body: some View {
        if pending != nil {
            ImportQuestionsView(
                review: $review,
                routineNames: routines.map(\.name).sorted(),
                onContinue: finishReview,
                onCancel: {
                    pending = nil
                    review = ImportReview()
                }
            )
        } else {
            resultOrForm
        }
    }

    @ViewBuilder
    private var resultOrForm: some View {
        switch result {
        case .week(let week):
            // Review and fix in the normal editor; Save puts it in the Library.
            WeekPlanEditor(template: nil, imported: week)
        case .day(let day):
            WorkoutPlanEditor(template: nil, imported: day)
        case .routines(let found):
            ImportedRoutinesReview(routines: found, existingNames: Set(routines.map { $0.name.lowercased() }))
        case nil:
            importForm
        }
    }

    private var importForm: some View {
        NavigationStack {
            Form { Group {
                Section {
                    Picker("What's in it", selection: $kind) {
                        ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(kindFooter)
                }

                Section {
                    Button {
                        isPickingFile = true
                    } label: {
                        Label(document?.fileName ?? "Choose PDF", systemImage: document == nil ? "doc.badge.plus" : "doc.fill")
                    }
                    if let page = document?.pages.first {
                        Image(decorative: page, scale: 1)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 220)
                            .clipShape(.rect(cornerRadius: 8))
                    }
                }

                Section {
                    if let guide {
                        NavigationLink {
                            ImportGuideEditor(guide: guide)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Reading Guide")
                                Text(guide.text.isEmpty ? "Tell the AI how your sheets work" : guide.text)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    TextField("Note for this document (optional)", text: $note, axis: .vertical)
                        .lineLimit(1...4)
                } footer: {
                    Text("For example: \"Meet week, Thursday is travel\" or \"Pages 1-3 are warm-ups.\"")
                }

                if !dayProgress.isEmpty {
                    Section("Reading") {
                        ForEach(dayProgress) { day in
                            LabeledContent(day.weekday) {
                                switch day.status {
                                case .waiting: Text("Waiting").foregroundStyle(.tertiary)
                                case .reading: ProgressView()
                                case .done(let summary): Text(summary).foregroundStyle(.secondary)
                                case .failed(let reason): Text(reason).foregroundStyle(.red).lineLimit(2)
                                }
                            }
                        }
                    }
                }

                if let message {
                    Section {
                        Text(message).foregroundStyle(.red)
                    }
                }

                if consent != .undecided {
                    Section {
                        Toggle("Read with Google's Gemini", isOn: Binding(
                            get: { consent == .allowed },
                            set: { consent = $0 ? .allowed : .declined }
                        ))
                    } footer: {
                        Text(consent == .allowed
                            ? "PDFs are sent to Google's Gemini AI to read. Turn off to read on this iPhone only."
                            : "PDFs are read on this iPhone only, which works best with simple sheets.")
                    }
                }

                Section {
                    Button {
                        if consent == .undecided {
                            isAskingConsent = true
                        } else {
                            Task { await read() }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if isReading {
                                ProgressView()
                            } else {
                                Label("Read Document", systemImage: "sparkles")
                                    .font(.cardTitle)
                            }
                            Spacer()
                        }
                    }
                    .disabled(document == nil || isReading)
                } footer: {
                    Text("It usually takes under a minute, and you'll check everything before it's saved.")
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Import from PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isReading)
                }
            }
            .onAppear {
                if guide == nil {
                    let guide = ImportGuide(teamID: auth.account?.teamID)
                    self.guide = guide
                    Task { await guide.load() }
                }
            }
            .onChange(of: kind) { old, new in
                // Booklets are read with more pages, so switching to or from them needs the file again.
                if document != nil, (old == .routines) != (new == .routines) {
                    document = nil
                    message = "Choose the file again for this kind of document."
                }
            }
            .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.pdf]) { picked in
                switch picked {
                case .success(let url):
                    do {
                        document = try PlanImporter.load(url, maxPages: maxPages)
                        message = nil
                        dayProgress = []
                    } catch {
                        message = error.localizedDescription
                    }
                case .failure(let error):
                    message = error.localizedDescription
                }
            }
            .interactiveDismissDisabled(isReading)
            .sheet(isPresented: $isAskingConsent) {
                AIConsentSheet(
                    onAllow: { decide(.allowed) },
                    onDecline: { decide(.declined) }
                )
            }
        }
    }

    /// Saves the coach's answer, then reads the document they were about to read.
    private func decide(_ answer: AIImportConsent) {
        consent = answer
        isAskingConsent = false
        Task { await read() }
    }

    private var kindFooter: String {
        switch kind {
        case .week: "A weekly plan with a column for each day, like an Excel sheet saved as PDF."
        case .day: "One practice."
        case .routines: "A warm-up booklet, or any warm-ups, cool-downs, or drill series with their drills listed. Up to 40 pages. Import it first, and plans that name its warm-ups link to them."
        }
    }

    private func read() async {
        guard let document else { return }
        isReading = true
        message = nil
        dayProgress = []
        defer { isReading = false }

        // Gemini first, if the coach allowed it: it handles any coach's layout.
        var geminiError: (any Error)?
        if consent == .allowed, let (read, questions) = await readWithGemini(document, error: &geminiError) {
            if questions.isEmpty {
                result = read
            } else {
                review = questions
                pending = read
            }
            return
        }

        // Gemini couldn't be reached, so read on this iPhone.
        do {
            switch kind {
            case .week:
                if document.sheet == nil, let reason = PlanImporter.unavailableReason {
                    throw PlanImporter.ImportError.modelUnavailable(reason)
                }
                result = .week(await readWeekOnDevice(document))
            case .day:
                let day = try await PlanImporter.singleDay(in: document)
                result = .day(day.plannedDay(groups: groups))
            case .routines:
                let found = try await PlanImporter.routines(in: document)
                result = .routines(found.routines.filter { !$0.name.isEmpty })
            }
        } catch {
            if consent == .allowed {
                // Say why Gemini failed first: that's usually the thing to fix.
                let online = geminiError?.localizedDescription ?? "Couldn't read it online."
                message = "\(online)\n\nReading on this iPhone didn't work either: \(error.localizedDescription)"
            } else {
                message = "Couldn't read it on this iPhone: \(error.localizedDescription)\n\nTurn on Read with Google's Gemini to read it online."
            }
        }
    }

    /// Reads the document with Gemini, with anything it needs the coach to decide. Returns `nil`
    /// if it couldn't, so the caller can fall back.
    private func readWithGemini(_ document: PlanImporter.Document, error failure: inout (any Error)?) async -> (ImportResult, ImportReview)? {
        let routineNames = routines.map(\.name).sorted()
        let context = PlanImporter.teamContext(groups: groups, routineNames: routineNames, guide: guide?.text ?? "", note: note)
        do {
            switch kind {
            case .week:
                let week = try await PlanImporter.geminiWeek(in: document, context: context)
                let days = week.plannedDays(groups: groups)
                dayProgress = zip(Calendar.weekdayNames, days).map { weekday, day in
                    DayProgress(weekday: weekday, status: .done(day.isEmpty ? "Rest" : (day.title.isEmpty ? "Notes" : day.title)))
                }
                // Each question belongs to the day it came from, in the Monday-first order of `days`.
                let readDays: [(name: String, day: ImportedDay)] = Calendar.weekdayNames.map { weekday in
                    let match = week.days.first { $0.weekday.lowercased().hasPrefix(weekday.lowercased().prefix(3)) }
                    return (weekday, match?.day ?? ImportedDay(title: "", startTimes: [], units: [], notes: "", questions: []))
                }
                let review = ImportReview(days: readDays, planned: days, routineNames: routineNames)
                return (.week(WeekImport(
                    name: week.weekOf.isEmpty ? document.fileName : "Week of \(week.weekOf)",
                    startDate: week.startDate,
                    phase: week.phase,
                    focus: week.focus,
                    notes: week.notes,
                    days: days
                )), review)
            case .day:
                let day = try await PlanImporter.geminiDay(in: document, context: context)
                let planned = day.plannedDay(groups: groups)
                return (.day(planned), ImportReview(days: [("", day)], planned: [planned], routineNames: routineNames))
            case .routines:
                // Long booklets are read a few pages at a time; show each batch as it goes.
                let ranges = PlanImporter.batches(pageCount: document.pages.count)
                if ranges.count > 1 {
                    dayProgress = ranges.map { DayProgress(weekday: "Pages \($0.lowerBound + 1)–\($0.upperBound)", status: .reading) }
                }
                let found = try await PlanImporter.geminiRoutines(in: document, context: context) { index, result in
                    guard dayProgress.indices.contains(index) else { return }
                    switch result {
                    case .success(let count): dayProgress[index].status = .done(count == 1 ? "1 routine" : "\(count) routines")
                    case .failure(let error): dayProgress[index].status = .failed(PlanImporter.ImportError.fromGemini(error).localizedDescription)
                    }
                }
                return (.routines(found.routines.filter { !$0.name.isEmpty }), ImportReview())
            }
        } catch {
            failure = error
            return nil
        }
    }

    /// Applies the coach's answers to the plan, saves any marked Remember to the reading guide,
    /// and opens the plan in the editor.
    private func finishReview() {
        guard let pending else { return }
        switch pending {
        case .week(var week):
            review.apply(to: &week.days)
            result = .week(week)
        case .day(let day):
            var days = [day]
            review.apply(to: &days)
            result = .day(days[0])
        case .routines:
            result = pending
        }
        let lines = review.guideLines
        if let guide, !lines.isEmpty {
            Task {
                for line in lines { try? await guide.remember(line) }
            }
        }
        self.pending = nil
    }

    /// Reads the week on this iPhone. A sheet with a column per day is read by position, and only
    /// each day's workout lines go to Apple Intelligence. Other layouts are read one day at a time.
    private func readWeekOnDevice(_ document: PlanImporter.Document) async -> WeekImport {
        dayProgress = Calendar.weekdayNames.map { DayProgress(weekday: $0, status: .waiting) }
        if let sheet = document.sheet {
            var days = Array(repeating: PlannedDay(), count: 7)
            for index in Calendar.weekdayNames.indices {
                guard let column = sheet.days.first(where: { $0.weekdayIndex == index }) else {
                    dayProgress[index].status = .done("Rest")
                    continue
                }
                dayProgress[index].status = .reading
                let day = await SheetDayBuilder.plannedDay(from: column, groups: groups) { lines in
                    await PlanImporter.workout(lines: lines, groups: groups)
                }
                days[index] = day
                dayProgress[index].status = .done(day.isEmpty ? "Rest" : (day.title.isEmpty ? "Notes" : day.title))
            }
            return WeekImport(
                name: sheet.name.isEmpty ? document.fileName : sheet.name,
                startDate: sheet.startDate,
                phase: sheet.phase,
                focus: sheet.focus,
                notes: sheet.notes,
                days: days
            )
        }

        var days: [PlannedDay] = []
        for (index, weekday) in Calendar.weekdayNames.enumerated() {
            dayProgress[index].status = .reading
            do {
                let day = try await PlanImporter.day(weekday, in: document).plannedDay(groups: groups)
                days.append(day)
                dayProgress[index].status = .done(day.isEmpty ? "Rest" : (day.title.isEmpty ? "\(day.units.count) units" : day.title))
            } catch {
                // Keep going: a day that fails is left empty for the coach to fill in.
                days.append(PlannedDay())
                dayProgress[index].status = .failed(error.localizedDescription)
            }
        }
        return WeekImport(name: document.fileName, phase: "", focus: "", notes: "", days: days)
    }
}

/// Found routines grouped by kind, each with a switch to save it. New ones start on. Ones
/// already in the Library start off, and saving them replaces the saved version (drills, kind,
/// and notes), so re-importing a booklet fixes routines filed under the wrong kind.
private struct ImportedRoutinesReview: View {
    let routines: [ImportedRoutine]
    let existingNames: Set<String>

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var saved: [RoutineSeries]
    @State private var selected: Set<String>

    init(routines: [ImportedRoutine], existingNames: Set<String>) {
        self.routines = routines
        self.existingNames = existingNames
        _selected = State(initialValue: Set(routines.map(\.name).filter { !existingNames.contains($0.lowercased()) }))
    }

    private var groups: [(kind: UnitKind, routines: [ImportedRoutine])] {
        let byKind = Dictionary(grouping: routines) { $0.kind.unitKind }
        let order = UnitKind.routineKinds + UnitKind.allCases.filter { !UnitKind.routineKinds.contains($0) }
        return order.compactMap { kind in byKind[kind].map { (kind, $0) } }
    }

    private var replacedCount: Int {
        routines.filter { selected.contains($0.name) && existingNames.contains($0.name.lowercased()) }.count
    }

    var body: some View {
        NavigationStack {
            List { Group {
                if routines.isEmpty {
                    ContentUnavailableView("No Routines Found", systemImage: "doc.questionmark", description: Text("Try another document, or build the routines by hand."))
                } else {
                    Section {
                        Button(selected.count == routines.count ? "Deselect All" : "Select All") {
                            selected = selected.count == routines.count ? [] : Set(routines.map(\.name))
                        }
                    } footer: {
                        if replacedCount > 0 {
                            Text("\(replacedCount) already in your Library will be replaced with what was just read.")
                        }
                    }
                }
                ForEach(groups, id: \.kind) { group in
                    Section {
                        ForEach(group.routines, id: \.name) { routine in
                            let isSaved = existingNames.contains(routine.name.lowercased())
                            Toggle(isOn: binding(for: routine.name)) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(routine.name).fontWeight(.medium)
                                    if isSaved {
                                        Text("In your Library. On replaces it.")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Theme.goldText)
                                    }
                                    Text(routine.drills.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(3)
                                }
                            }
                        }
                    } header: {
                        Label(group.kind.pluralTitle, systemImage: group.kind.systemImage)
                    }
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Review Routines")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save \(selected.count)", action: save)
                        .disabled(selected.isEmpty)
                }
            }
        }
    }

    private func save() {
        for routine in routines where selected.contains(routine.name) {
            if let existing = saved.first(where: { $0.name.lowercased() == routine.name.lowercased() }) {
                existing.kind = routine.kind.unitKind
                existing.drills = routine.drills
                existing.notes = routine.notes
            } else {
                modelContext.insert(RoutineSeries(name: routine.name, kind: routine.kind.unitKind, drills: routine.drills, notes: routine.notes))
            }
        }
        dismiss()
    }

    private func binding(for name: String) -> Binding<Bool> {
        Binding {
            selected.contains(name)
        } set: { isOn in
            if isOn { selected.insert(name) } else { selected.remove(name) }
        }
    }
}

#Preview {
    PlanImportView()
        .environment(AuthModel())
        .modelContainer(SampleData.previewContainer)
}
