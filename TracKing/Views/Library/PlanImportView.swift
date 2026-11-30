import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Imports a coach's PDF into the Library: pick what's in it, choose the file, and Gemini fills
/// in the plan (or Apple Intelligence on this iPhone, if Gemini can't be reached). The result
/// opens in the normal editor so the coach can fix anything before saving.
struct PlanImportView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @Query private var routines: [RoutineSeries]

    @State private var kind = Kind.week
    @State private var document: PlanImporter.Document?
    @State private var isPickingFile = false
    @State private var isReading = false
    @State private var dayProgress: [DayProgress] = []
    @State private var message: String?
    @State private var result: ImportResult?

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

    var body: some View {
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
            Form {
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

                Section {
                    Button {
                        Task { await read() }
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
                    Text("The PDF is sent to Google's Gemini AI to read. It usually takes under a minute, and you'll check everything before it's saved.")
                }
            }
            .navigationTitle("Import from PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isReading)
                }
            }
            .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.pdf]) { picked in
                switch picked {
                case .success(let url):
                    do {
                        document = try PlanImporter.load(url)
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
        }
    }

    private var kindFooter: String {
        switch kind {
        case .week: "A weekly plan with a column for each day, like an Excel sheet saved as PDF."
        case .day: "One practice."
        case .routines: "Warm-ups, cool-downs, or drill series with their drills listed."
        }
    }

    private func read() async {
        guard let document else { return }
        isReading = true
        message = nil
        dayProgress = []
        defer { isReading = false }

        // Gemini first: it handles any coach's layout.
        if let read = await readWithGemini(document) {
            result = read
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
            message = "Couldn't reach Gemini to read it online. On this iPhone: \(error.localizedDescription)"
        }
    }

    /// Reads the document with Gemini. Returns `nil` if it couldn't, so the caller can fall back.
    private func readWithGemini(_ document: PlanImporter.Document) async -> ImportResult? {
        let routineNames = routines.map(\.name).sorted()
        do {
            switch kind {
            case .week:
                let week = try await PlanImporter.geminiWeek(in: document, groups: groups, routineNames: routineNames)
                let days = week.plannedDays(groups: groups)
                dayProgress = zip(Calendar.weekdayNames, days).map { weekday, day in
                    DayProgress(weekday: weekday, status: .done(day.isEmpty ? "Rest" : day.title))
                }
                return .week(WeekImport(
                    name: week.weekOf.isEmpty ? document.fileName : "Week of \(week.weekOf)",
                    startDate: week.startDate,
                    phase: week.phase,
                    focus: week.focus,
                    notes: week.notes,
                    days: days
                ))
            case .day:
                let day = try await PlanImporter.geminiDay(in: document, groups: groups, routineNames: routineNames)
                return .day(day.plannedDay(groups: groups))
            case .routines:
                let found = try await PlanImporter.geminiRoutines(in: document)
                return .routines(found.routines.filter { !$0.name.isEmpty })
            }
        } catch {
            return nil
        }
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
                dayProgress[index].status = .done(day.isEmpty ? "Rest" : day.title)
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

/// Found routines, each with a switch to add it to the Library. Names already in the Library are skipped.
private struct ImportedRoutinesReview: View {
    let routines: [ImportedRoutine]
    let existingNames: Set<String>

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String>

    init(routines: [ImportedRoutine], existingNames: Set<String>) {
        self.routines = routines
        self.existingNames = existingNames
        _selected = State(initialValue: Set(routines.map(\.name).filter { !existingNames.contains($0.lowercased()) }))
    }

    var body: some View {
        NavigationStack {
            List {
                if routines.isEmpty {
                    ContentUnavailableView("No Routines Found", systemImage: "doc.questionmark", description: Text("Try another document, or build the warm-up by hand."))
                }
                ForEach(routines, id: \.name) { routine in
                    let isTaken = existingNames.contains(routine.name.lowercased())
                    Toggle(isOn: binding(for: routine.name)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(routine.name).fontWeight(.medium)
                            Text(isTaken ? "Already in your Library" : routine.drills.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                    }
                    .disabled(isTaken)
                }
            }
            .navigationTitle("Review Warm-ups")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save \(selected.count)") {
                        for routine in routines where selected.contains(routine.name) {
                            modelContext.insert(RoutineSeries(name: routine.name, kind: .warmUp, drills: routine.drills))
                        }
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
            }
        }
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
        .modelContainer(SampleData.previewContainer)
}
