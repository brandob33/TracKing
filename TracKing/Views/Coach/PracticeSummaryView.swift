import SwiftUI
import SwiftData

/// What happened at practice, worked out from the day's logged times: one block per group,
/// each set's times per athlete with their average, and who was out.
struct PracticeSummary: Identifiable {
    /// A fresh one each time it's opened, so the sheet always shows the latest times.
    let id = UUID()

    struct Time: Identifiable {
        let id: Int
        let seconds: Double
        let comparison: GoalComparison?
    }

    struct Line: Identifiable {
        let id: String
        let name: String
        let times: [Time]

        var average: Double? {
            times.isEmpty ? nil : times.map(\.seconds).reduce(0, +) / Double(times.count)
        }

        var best: Double? {
            times.map(\.seconds).min()
        }
    }

    struct SetBlock: Identifiable {
        let id: String
        let title: String
        let goal: String?
        let lines: [Line]
    }

    struct GroupBlock: Identifiable {
        let id: String
        let title: String
        let colorIndex: Int
        let timed: Int
        let expected: Int
        let sets: [SetBlock]
    }

    let title: String
    let date: Date
    let groups: [GroupBlock]
    let absentNames: [String]
    let hereCount: Int
    /// Reps with a goal, and how many landed in the window.
    let goalReps: Int
    let inWindow: Int
    /// The weather on the first timed rep, if it was saved.
    let conditions: RepConditions?

    var timed: Int { groups.reduce(0) { $0 + $1.timed } }
    var expected: Int { groups.reduce(0) { $0 + $1.expected } }

    init(workout: Workout, sessions: [GroupSession], athletes: [Athlete], eventGroupNames: [String: String]) {
        title = workout.title.isEmpty ? "Practice" : workout.title
        date = workout.date
        let roster = athletes.filter { !$0.isDeviceUser }
        let absent = Set(workout.absentAthleteIDs)
        absentNames = roster.filter { absent.contains($0.athleteID) }.map { $0.name.isEmpty ? "Unnamed" : $0.name }
        hereCount = roster.count - absentNames.count

        var goalReps = 0
        var inWindow = 0
        var conditions: (Date, RepConditions)?
        var groups: [GroupBlock] = []
        for session in sessions where !session.repSequence.isEmpty {
            var blocks: [SetBlock] = []
            for workoutSet in session.sets {
                let runners = session.athletes(for: workoutSet)
                guard !runners.isEmpty else { continue }
                let lines = runners.compactMap { athlete -> Line? in
                    let goal = workoutSet.goal(for: athlete.profile)
                    let results = workoutSet.results(forAthlete: athlete.athleteID).sorted { $0.repNumber < $1.repNumber }
                    guard !results.isEmpty else { return nil }
                    for result in results {
                        if let stamped = result.conditions, conditions.map({ result.loggedAt < $0.0 }) ?? true {
                            conditions = (result.loggedAt, stamped)
                        }
                    }
                    let times = results.map { result in
                        Time(id: result.repNumber, seconds: result.seconds, comparison: goal?.compare(result.seconds))
                    }
                    for time in times {
                        guard let comparison = time.comparison else { continue }
                        goalReps += 1
                        if comparison == .onTarget { inWindow += 1 }
                    }
                    return Line(id: athlete.athleteID, name: athlete.name.isEmpty ? "Unnamed" : athlete.name, times: times)
                }
                guard !lines.isEmpty else { continue }
                blocks.append(SetBlock(id: workoutSet.syncID, title: workoutSet.summary, goal: session.goalText(for: workoutSet), lines: lines))
            }
            groups.append(GroupBlock(
                id: session.id,
                title: session.title(eventGroupNames: eventGroupNames),
                colorIndex: session.colorIndex,
                timed: session.loggedRepCount,
                expected: session.expectedRepCount,
                sets: blocks
            ))
        }
        self.groups = groups
        self.goalReps = goalReps
        self.inWindow = inWindow
        self.conditions = conditions?.1
    }

    /// The summary as plain text, for a chat message or a text to the team.
    var text: String {
        var lines = ["\(title) · \(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))"]
        var stats = ["\(timed) reps timed"]
        if goalReps > 0 {
            stats.append("\(inWindow) of \(goalReps) in the goal window")
        }
        if let conditions {
            stats.append("\(conditions.temperatureText), wind \(conditions.windText)")
        }
        lines.append(stats.joined(separator: " · "))
        for group in groups where !group.sets.isEmpty {
            lines.append("")
            lines.append(group.title.uppercased())
            for block in group.sets {
                lines.append(block.goal.map { "\(block.title) · goal \($0)" } ?? block.title)
                for line in block.lines {
                    let times = line.times.map { TimeFormatting.entry($0.seconds) }.joined(separator: ", ")
                    let average = line.times.count > 1 ? line.average.map { " (avg \(TimeFormatting.entry(($0 * 100).rounded() / 100)))" } ?? "" : ""
                    lines.append("\(line.name): \(times)\(average)")
                }
            }
        }
        if !absentNames.isEmpty {
            lines.append("")
            lines.append("Out: \(absentNames.joined(separator: ", "))")
        }
        return lines.joined(separator: "\n")
    }
}

/// The practice summary sheet: stats on top, then each group's sets. Share it as an image or
/// text, or post it to a team chat.
struct PracticeSummaryView: View {
    let summary: PracticeSummary
    let workout: Workout

    @Environment(\.dismiss) private var dismiss
    @Environment(ChatStore.self) private var chatStore
    @Environment(\.displayScale) private var displayScale
    @State private var image: Image?
    @State private var posted: String?
    @State private var postError: String?

    /// Group and team chats the coach can post in right now.
    private var postableChats: [Chat] {
        chatStore.chats.filter { chat in
            !chat.isArchived && chat.directCoachID == nil && chat.coachesAthleteID == nil
                && chatStore.canPost(in: chat) && chatStore.postingBlock(in: chat) == nil
        }
    }

    var body: some View {
        if workout.isGone {
            RemovedView()
        } else {
            liveBody
        }
    }

    @ViewBuilder
    private var liveBody: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let posted {
                        Label("Posted to \(posted)", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.go)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    PracticeSummaryCard(summary: summary)
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
                .animation(.snappy, value: posted)
            }
            .background(Color.screenBackground)
            .navigationTitle("Practice Summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    if let image {
                        ShareLink(item: image, preview: SharePreview(summary.title, image: image)) {
                            Label("Share Image", systemImage: "photo")
                        }
                    }
                    ShareLink(item: summary.text) {
                        Label("Share Text", systemImage: "text.alignleft")
                    }
                    if !postableChats.isEmpty {
                        Menu {
                            ForEach(postableChats) { chat in
                                Button(chat.name) { post(to: chat) }
                            }
                        } label: {
                            Label("Post to Chat", systemImage: "bubble.left.and.bubble.right")
                        }
                    }
                }
            }
            .alert("Couldn't Post", isPresented: Binding(get: { postError != nil }, set: { if !$0 { postError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(postError ?? "")
            }
        }
        .task { renderImage() }
    }

    /// Draws the summary card as a picture, for texts and social posts.
    private func renderImage() {
        let card = PracticeSummaryCard(summary: summary, forImage: true)
            .frame(width: 390)
            .padding(16)
            .background(Theme.screen)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: card)
        renderer.scale = max(displayScale, 2)
        if let uiImage = renderer.uiImage {
            image = Image(uiImage: uiImage)
        }
    }

    private func post(to chat: Chat) {
        let model = ChatThreadModel(chatID: chat.id, store: chatStore)
        var text = summary.text
        if text.count > ChatThreadModel.maxLength {
            text = String(text.prefix(ChatThreadModel.maxLength - 1)) + "…"
        }
        Task {
            do {
                try await model.send(text, attachment: nil, workout: WorkoutReference(workout: workout))
                Haptics.success()
                posted = chat.name
            } catch {
                postError = error.localizedDescription
            }
        }
    }
}

/// The summary itself. Also drawn as an image, so it uses only plain stacks (no scroll views).
struct PracticeSummaryCard: View {
    let summary: PracticeSummary
    var forImage = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            ForEach(summary.groups.filter { !$0.sets.isEmpty }) { group in
                groupCard(group)
            }
            if summary.groups.allSatisfy({ $0.sets.isEmpty }) {
                Text("No times logged yet.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .cardSurface()
            }
            if !summary.absentNames.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Out today").capsLabel()
                    Text(summary.absentNames.joined(separator: ", "))
                        .font(.subheadline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .cardSurface()
            }
            if forImage {
                HStack(spacing: 6) {
                    LogoMark(size: 16)
                    Text("Timed with TracKing")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.date, format: .dateTime.weekday(.wide).month(.wide).day())
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.blue)
                Text(summary.title)
                    .font(.screenTitle)
            }
            HStack(spacing: 10) {
                stat("\(summary.timed)", "Reps timed")
                if summary.goalReps > 0 {
                    stat(WeatherText.percent(Double(summary.inWindow) / Double(summary.goalReps)), "In window")
                }
                stat("\(summary.hereCount)", "Here")
            }
            if let conditions = summary.conditions {
                Label(conditions.noteText ?? "\(conditions.temperatureText) · wind \(conditions.windText)",
                      systemImage: conditions.isNotable ? (conditions.isWindy ? "wind" : "thermometer.snowflake") : "thermometer.medium")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(conditions.isNotable ? Theme.goldText : .secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .cardSurface()
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.metric)
            Text(label)
                .capsLabel()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func groupCard(_ group: PracticeSummary.GroupBlock) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(group.title)
                    .font(.cardTitle)
                Spacer()
                Text("\(group.timed) of \(group.expected)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(group.timed >= group.expected ? Theme.go : .secondary)
            }
            ForEach(group.sets) { block in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(block.title)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        if let goal = block.goal {
                            Text(goal)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(block.lines) { line in
                        lineRow(line)
                    }
                }
            }
        }
        .padding(14)
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: Theme.cardRadius, bottomLeadingRadius: Theme.cardRadius)
                .fill(LaneColor.color(group.colorIndex))
                .frame(width: Theme.stripeWidth)
        }
        .cardSurface()
    }

    private func lineRow(_ line: PracticeSummary.Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(line.name)
                .font(.subheadline)
                .lineLimit(1)
                .frame(width: 96, alignment: .leading)
            HStack(spacing: 6) {
                ForEach(line.times) { time in
                    Text(TimeFormatting.entry(time.seconds))
                        .foregroundStyle(time.comparison?.color ?? .primary)
                        .fontWeight(time.seconds == line.best && line.times.count > 1 ? .bold : .regular)
                }
            }
            .font(.subheadline)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            if line.times.count > 1, let average = line.average {
                Text(TimeFormatting.entry((average * 100).rounded() / 100))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Average \(TimeFormatting.entry((average * 100).rounded() / 100))")
            }
        }
        .accessibilityElement(children: .combine)
    }
}
