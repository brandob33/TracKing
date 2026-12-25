import SwiftUI
import SwiftData

/// The strip above the Track Board: who's here today, and the practice summary.
struct BoardTopBar: View {
    let workout: Workout
    let athletes: [Athlete]
    let canShowSummary: Bool
    let onAttendance: () -> Void
    let onSummary: () -> Void

    var body: some View {
        if !(workout.isGone || athletes.hasGone) { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
        let roster = athletes.filter { !$0.isDeviceUser }
        let absent = roster.filter { workout.absentAthleteIDs.contains($0.athleteID) }.count

        HStack(spacing: 8) {
            if !roster.isEmpty {
                Button(action: onAttendance) {
                    Label {
                        Text(absent == 0 ? "All \(roster.count) here" : "\(roster.count - absent) here · \(absent) out")
                    } icon: {
                        Image(systemName: absent == 0 ? "person.3.fill" : "person.crop.circle.badge.xmark")
                    }
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                }
                .buttonStyle(QuietButtonStyle(tint: absent == 0 ? Theme.blue : Theme.rest))
                .accessibilityHint("Mark who's missing practice")
            }
            Spacer(minLength: 0)
            if canShowSummary {
                Button(action: onSummary) {
                    Label("Summary", systemImage: "list.bullet.rectangle.portrait")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(QuietButtonStyle())
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .animation(.snappy, value: canShowSummary)
    }
}

/// One tap per athlete to mark them out for the day. Everyone starts here; absent athletes
/// drop off the Track Board, so there are no empty rows to skip.
struct AttendanceSheet: View {
    let workout: Workout

    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @Query(sort: \Athlete.name) private var athletes: [Athlete]
    @Environment(\.dismiss) private var dismiss

    private var roster: [Athlete] {
        athletes.filter { !$0.isDeviceUser }
    }

    private struct RosterSection: Identifiable {
        let id: String
        let title: String
        let athletes: [Athlete]
    }

    /// The roster by event group, in the coach's order, with anyone in no group at the end.
    private var sections: [RosterSection] {
        var result: [RosterSection] = []
        var placed = Set<String>()
        for group in groups {
            let members = roster.filter { $0.eventGroupID == group.groupID }
            guard !members.isEmpty else { continue }
            result.append(RosterSection(id: group.groupID, title: group.name, athletes: members))
            placed.formUnion(members.map(\.athleteID))
        }
        let others = roster.filter { !placed.contains($0.athleteID) }
        if !others.isEmpty {
            result.append(RosterSection(id: "", title: "No Group", athletes: others))
        }
        return result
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
        let absent = Set(workout.absentAthleteIDs)

        NavigationStack {
            List {
                Section {
                    HStack(spacing: 16) {
                        stat("\(roster.count - roster.filter { absent.contains($0.athleteID) }.count)", "Here", Theme.go)
                        stat("\(roster.filter { absent.contains($0.athleteID) }.count)", "Out", Theme.rest)
                    }
                    .listRowBackground(Color.clear)
                } footer: {
                    Text("Tap anyone who isn't at practice. They come off the Track Board for \(workout.date.formatted(.dateTime.weekday(.wide))) only, and the practice summary lists them.")
                }

                ForEach(sections) { section in
                    Section(section.title) {
                        ForEach(section.athletes) { athlete in
                            row(athlete, isAbsent: absent.contains(athlete.athleteID))
                        }
                    }
                }
            }
            .themedList()
            .navigationTitle("Attendance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("All Here") {
                        withAnimation(.snappy) { workout.absentAthleteIDs = [] }
                        Haptics.selection()
                    }
                    .disabled(absent.isEmpty)
                }
            }
        }
    }

    private func row(_ athlete: Athlete, isAbsent: Bool) -> some View {
        Button {
            withAnimation(.snappy) {
                if isAbsent {
                    workout.absentAthleteIDs.removeAll { $0 == athlete.athleteID }
                } else {
                    workout.absentAthleteIDs.append(athlete.athleteID)
                }
            }
            Haptics.selection()
        } label: {
            HStack {
                Text(athlete.name.isEmpty ? "Unnamed" : athlete.name)
                    .foregroundStyle(isAbsent ? .secondary : .primary)
                    .strikethrough(isAbsent, color: .secondary)
                Spacer()
                Text(isAbsent ? "Out" : "Here")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isAbsent ? Theme.rest : Theme.go)
                Image(systemName: isAbsent ? "xmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(isAbsent ? Theme.rest : Theme.go)
                    .contentTransition(.symbolEffect(.replace))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(isAbsent ? "Out" : "Here")
        .accessibilityHint(isAbsent ? "Marks them here" : "Marks them out")
    }

    private func stat(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.metric)
                .foregroundStyle(color)
                .contentTransition(.numericText())
            Text(label)
                .capsLabel()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .cardSurface()
    }
}
