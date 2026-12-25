import SwiftUI
import SwiftData

/// The coach's check-ins page: each athlete's latest check-in from the past week, with anyone
/// outside the coach's range (feeling low or very sore) at the top. Tap an athlete for their
/// full history, or Message to talk to them directly.
struct CheckInFlagsView: View {
    let athletes: [Athlete]
    let checkIns: [WorkoutCheckIn]

    @AppStorage(CheckInRange.lowFeelKey) private var lowFeel = CheckInRange.standard.lowFeel
    @AppStorage(CheckInRange.highSorenessKey) private var highSoreness = CheckInRange.standard.highSoreness
    @State private var isEditingRange = false

    private var range: CheckInRange { CheckInRange(lowFeel: lowFeel, highSoreness: highSoreness) }

    var body: some View {
        if !(athletes.hasGone || checkIns.hasGone) { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
        let latest = CheckInRange.latest(checkIns)
        let checkedIn = athletes.compactMap { athlete in latest[athlete.athleteID].map { (athlete, $0) } }
        // Worst first: the lowest feel, then the highest soreness.
        let flagged = checkedIn.filter { range.isFlagged($0.1) }
            .sorted { ($0.1.feel, -$0.1.soreness) < ($1.1.feel, -$1.1.soreness) }
        let fine = checkedIn.filter { !range.isFlagged($0.1) }
        let missing = athletes.filter { latest[$0.athleteID] == nil }

        List { Group {
            Section {
                if flagged.isEmpty {
                    Label(checkedIn.isEmpty ? "No check-ins this week yet." : "Everyone's in range.", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                }
                ForEach(flagged, id: \.0.athleteID) { athlete, checkIn in
                    CheckInFlagRow(athlete: athlete, checkIn: checkIn, range: range)
                }
            } header: {
                Text("Outside Range (\(flagged.count))")
            } footer: {
                Text("\(range.summary). Each athlete's latest check-in from the past \(CheckInRange.recentDays) days.")
            }

            if !fine.isEmpty {
                Section("In Range (\(fine.count))") {
                    ForEach(fine, id: \.0.athleteID) { athlete, checkIn in
                        CheckInFlagRow(athlete: athlete, checkIn: checkIn, range: range)
                    }
                }
            }

            if !missing.isEmpty {
                Section("No Check-In This Week (\(missing.count))") {
                    ForEach(missing) { athlete in
                        NavigationLink(value: athlete) {
                            Text(athlete.name.isEmpty ? "Unnamed" : athlete.name)
                        }
                    }
                }
            }
        }
        .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle("Check-Ins")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Range", systemImage: "slider.horizontal.3") { isEditingRange = true }
            }
        }
        .sheet(isPresented: $isEditingRange) {
            CheckInRangeEditor(lowFeel: $lowFeel, highSoreness: $highSoreness)
        }
    }
}

/// One athlete's latest check-in, with out-of-range scores in red and a Message button.
private struct CheckInFlagRow: View {
    let athlete: Athlete
    let checkIn: WorkoutCheckIn
    let range: CheckInRange

    var body: some View {
        if !(athlete.isGone || checkIn.isGone) { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
        HStack(alignment: .top, spacing: 12) {
            NavigationLink(value: athlete) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(athlete.name.isEmpty ? "Unnamed" : athlete.name)
                            .font(.body.weight(.semibold))
                        Spacer()
                        Text(checkIn.day, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 14) {
                        score("Feel", checkIn.feel, systemImage: "face.smiling", isOut: range.isLowFeel(checkIn))
                        score("Soreness", checkIn.soreness, systemImage: "bandage", isOut: range.isHighSoreness(checkIn))
                    }
                    if !checkIn.note.isEmpty {
                        Text(checkIn.note)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            MessageAthleteButton(athlete: athlete, compact: true)
        }
    }

    private func score(_ title: String, _ value: Int, systemImage: String, isOut: Bool) -> some View {
        Label("\(title) \(value)/10", systemImage: isOut ? "exclamationmark.triangle.fill" : systemImage)
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(isOut ? Theme.rest : .primary)
            .accessibilityLabel("\(title) \(value) out of 10\(isOut ? ", outside range" : "")")
    }
}

/// Where the coach sets which scores get flagged.
private struct CheckInRangeEditor: View {
    @Binding var lowFeel: Int
    @Binding var highSoreness: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    Stepper("Feel \(lowFeel) or lower", value: $lowFeel, in: 1...9)
                } footer: {
                    Text("Feel is 1 (awful) to 10 (great).")
                }
                Section {
                    Stepper("Soreness \(highSoreness) or higher", value: $highSoreness, in: 2...10)
                } footer: {
                    Text("Soreness is 1 (not sore) to 10 (very sore).")
                }
                Section {
                    Button("Reset to Default") {
                        lowFeel = CheckInRange.standard.lowFeel
                        highSoreness = CheckInRange.standard.highSoreness
                    }
                    .disabled(lowFeel == CheckInRange.standard.lowFeel && highSoreness == CheckInRange.standard.highSoreness)
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Flag Check-Ins")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Opens (or starts) a direct message with an athlete, on the Chat tab.
struct MessageAthleteButton: View {
    let athlete: Athlete
    var compact = false
    @Environment(ChatStore.self) private var chats
    @Environment(AuthModel.self) private var auth
    @State private var isStarting = false

    var body: some View {
        if !athlete.isGone { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
        Button {
            isStarting = true
            Task {
                defer { isStarting = false }
                if let chatID = try? await chats.startDirectMessage(with: athlete.athleteID, name: athlete.name) {
                    NotificationRouter.shared.pendingChatID = chatID
                }
            }
        } label: {
            if compact {
                Image(systemName: "bubble.left.fill")
                    .accessibilityLabel("Message \(athlete.name)")
            } else {
                Label("Message", systemImage: "bubble.left")
            }
        }
        .buttonStyle(.borderless)
        // Direct messages are part of the Team plan.
        .disabled(!chats.isActive || !auth.isOnTeamPlan || isStarting)
    }
}

#Preview {
    CheckInFlagsPreview()
        .modelContainer(SampleData.previewContainer)
        .environment(ChatStore.preview())
        .environment(AuthModel())
}

private struct CheckInFlagsPreview: View {
    @Query(sort: \Athlete.name) private var athletes: [Athlete]
    @Query private var checkIns: [WorkoutCheckIn]

    var body: some View {
        NavigationStack {
            CheckInFlagsView(athletes: athletes.filter { !$0.isDeviceUser }, checkIns: checkIns)
        }
    }
}
