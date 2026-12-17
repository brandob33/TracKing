import SwiftUI
import SwiftData

/// The coach's Team tab: athletes waiting to join, event groups (with plan permission), and
/// the roster (assigning groups needs roster permission).
struct CoachView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @Query(sort: \Athlete.name) private var athletes: [Athlete]
    @Environment(AuthModel.self) private var auth
    @Environment(\.teamAccess) private var access

    @State private var staff: StaffModel?
    @State private var requestError: String?
    @State private var isAddingGroup = false
    @State private var newGroupName = ""
    @State private var groupToDelete: EventGroup?
    @State private var isMovingAthletes = false

    var body: some View {
        NavigationStack {
            List {
                if access.can(.roster), let staff, !staff.pendingAthletes.isEmpty {
                    JoinRequestsSection(staff: staff, errorMessage: $requestError)
                }

                Section {
                    ForEach(groups) { group in
                        NavigationLink(value: group) {
                            EventGroupRow(group: group, athleteCount: athleteCount(in: group))
                        }
                    }
                    .onMove(perform: moveAction)
                    .onDelete(perform: deleteAction)

                    if access.can(.plan) {
                        Button("Add Event Group", systemImage: "plus") {
                            newGroupName = ""
                            isAddingGroup = true
                        }
                    }
                } header: {
                    Text("Event Groups")
                } footer: {
                    Text("Each group gets its own sets, goal times, start times, and notes. Athletes only see their own group's plan.")
                }

                Section {
                    if roster.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No athletes yet")
                                .fontWeight(.semibold)
                            Text(auth.team == nil
                                 ? "Create your team in Profile to get a join code for your athletes."
                                 : "Athletes join by downloading TracKing and entering your team code.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        if let team = auth.team {
                            ShareLink(
                                item: "Join \(team.name) on TracKing with the code \(team.joinCode).",
                                subject: Text("Join \(team.name) on TracKing")
                            ) {
                                Label("Share Code \(team.joinCode)", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                    ForEach(roster) { athlete in
                        rosterRow(athlete)
                    }
                } header: {
                    HStack {
                        Text("Roster")
                        Spacer()
                        if access.can(.roster), roster.count > 1 {
                            Button("Move Athletes") { isMovingAthletes = true }
                                .font(.subheadline.weight(.semibold))
                                .textCase(nil)
                        }
                    }
                }
            }
            .navigationTitle("Team")

            .navigationDestination(for: EventGroup.self) { group in
                EventGroupDetailView(group: group)
            }
            .sheet(isPresented: $isMovingAthletes) {
                BulkMoveSheet(athletes: roster, groups: groups)
            }
            .toolbar {
                if access.can(.plan) {
                    EditButton()
                }
            }
            .onAppear {
                // Watch for join requests, so they show up as athletes ask.
                guard staff == nil, let teamID = auth.account?.teamID, access.can(.roster) else { return }
                let model = StaffModel(teamID: teamID, access: access)
                model.start()
                staff = model
            }
            .alert("New Event Group", isPresented: $isAddingGroup) {
                TextField("Name", text: $newGroupName)
                Button("Add", action: addGroup)
                    .disabled(trimmedNewName.isEmpty)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("For example, \"Jumps\" or \"Mid Distance\".")
            }
            .confirmationDialog(
                "Delete \(groupToDelete?.name ?? "Group")?",
                isPresented: Binding(
                    get: { groupToDelete != nil },
                    set: { if !$0 { groupToDelete = nil } }
                ),
                titleVisibility: .visible,
                presenting: groupToDelete
            ) { group in
                Button("Delete Group", role: .destructive) {
                    EventGroup.delete(group, in: modelContext)
                    groupToDelete = nil
                }
            } message: { group in
                Text("This removes every set, start time, and note written for \(group.name). Athletes in the group will be unassigned.")
            }
        }
    }

    /// Reordering and deleting groups is for coaches who edit the plan.
    private var moveAction: ((IndexSet, Int) -> Void)? {
        guard access.can(.plan) else { return nil }
        return { moveGroups(from: $0, to: $1) }
    }

    private var deleteAction: ((IndexSet) -> Void)? {
        guard access.can(.plan) else { return nil }
        return { offsets in groupToDelete = offsets.first.map { groups[$0] } }
    }

    /// An athlete and their group. Roster coaches tap through to assign groups.
    @ViewBuilder
    private func rosterRow(_ athlete: Athlete) -> some View {
        let row = LabeledContent(
            athlete.name.isEmpty ? "Unnamed Athlete" : athlete.name,
            value: TrainingGroup.name(for: athlete.eventGroupID, eventGroupNames: groupNames)
        )
        if access.can(.roster) {
            NavigationLink {
                AthleteAssignmentView(athlete: athlete)
            } label: {
                row
            }
        } else {
            row
        }
    }

    private var trimmedNewName: String {
        newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var groupNames: [String: String] {
        Dictionary(groups.map { ($0.groupID, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// The team's athletes, not counting the person using this phone.
    private var roster: [Athlete] {
        athletes.filter { !$0.isDeviceUser }
    }

    private func athleteCount(in group: EventGroup) -> Int {
        athletes.count { $0.eventGroupID == group.groupID }
    }

    private func addGroup() {
        guard !trimmedNewName.isEmpty else { return }
        let nextOrder = (groups.map(\.order).max() ?? -1) + 1
        modelContext.insert(EventGroup(name: trimmedNewName, order: nextOrder))
    }

    private func moveGroups(from source: IndexSet, to destination: Int) {
        var reordered = groups
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, group) in reordered.enumerated() {
            group.order = index
        }
    }
}

private struct EventGroupRow: View {
    let group: EventGroup
    let athleteCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(group.name)
                .fontWeight(.medium)
            Text(athleteCount == 1 ? "1 athlete" : "\(athleteCount) athletes")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Where the coach assigns an athlete's event group and gender group.
struct AthleteAssignmentView: View {
    @Bindable var athlete: Athlete

    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @Environment(AuthModel.self) private var auth
    @Environment(\.teamAccess) private var access
    @State private var isInvitingParent = false

    var body: some View {
        Form {
            Section {
                Picker("Event Group", selection: $athlete.eventGroupID) {
                    Text("Unassigned").tag("")
                    ForEach(groups) { group in
                        Text(group.name).tag(group.groupID)
                    }
                }
                Picker("Men or Women", selection: $athlete.genderGroupID) {
                    ForEach(TrainingGroup.genderGroups) { group in
                        Text(group.name).tag(group.id)
                    }
                }
            } footer: {
                Text("The event group decides which sets the athlete sees. Men's and women's goal times are picked from the group.")
            }

            if auth.team != nil, access.can(.roster), !athlete.athleteID.isEmpty {
                Section {
                    Button("Invite a Parent", systemImage: "figure.and.child.holdinghands") { isInvitingParent = true }
                } footer: {
                    Text("Makes a one-time code for \(athlete.name.isEmpty ? "this athlete" : athlete.name)'s parent or guardian. Parents see the athlete's workouts, times, and announcements, and change nothing.")
                }
            }
        }
        .sheet(isPresented: $isInvitingParent) {
            InviteParentView(athleteID: athlete.athleteID, athleteName: athlete.name.isEmpty ? "your athlete" : athlete.name)
        }
        .navigationTitle(athlete.name.isEmpty ? "Athlete" : athlete.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    CoachView()
        .environment(AuthModel())
        .modelContainer(SampleData.previewContainer)
}

/// Athletes who used the join code while approval was on, for a roster coach to let in.
private struct JoinRequestsSection: View {
    let staff: StaffModel
    @Binding var errorMessage: String?

    var body: some View {
        Section {
            ForEach(staff.pendingAthletes) { athlete in
                HStack {
                    Text(athlete.name)
                    Spacer()
                    Button("Decline", role: .destructive) { run { try await staff.decline(athlete) } }
                        .buttonStyle(.bordered)
                    Button("Approve") { run { try await staff.approve(athlete) } }
                        .buttonStyle(.borderedProminent)
                }
                .controlSize(.small)
            }
        } header: {
            Text("Join Requests")
        } footer: {
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            } else {
                Text("They used your team code. Approve only athletes you know.")
            }
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        errorMessage = nil
        Task {
            do { try await action() } catch { errorMessage = error.localizedDescription }
        }
    }
}

/// Moves several athletes to another event group (or men's or women's) at once, e.g. at the
/// start of a season or when a few sprinters switch to hurdles.
private struct BulkMoveSheet: View {
    let athletes: [Athlete]
    let groups: [EventGroup]

    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<String> = []
    @State private var movedMessage: String?

    private struct RosterSection: Identifiable {
        let id: String
        let title: String
        let athletes: [Athlete]
    }

    private var sections: [RosterSection] {
        var result: [RosterSection] = []
        for group in groups {
            let members = athletes.filter { $0.eventGroupID == group.groupID }
            if !members.isEmpty { result.append(RosterSection(id: group.groupID, title: group.name, athletes: members)) }
        }
        let known = Set(groups.map(\.groupID))
        let unassigned = athletes.filter { !known.contains($0.eventGroupID) }
        if !unassigned.isEmpty { result.append(RosterSection(id: "", title: "Unassigned", athletes: unassigned)) }
        return result
    }

    private var selected: [Athlete] {
        athletes.filter { selection.contains($0.athleteID) }
    }

    var body: some View {
        NavigationStack {
            List(selection: $selection) {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.athletes) { athlete in
                            HStack {
                                Text(athlete.name.isEmpty ? "Unnamed Athlete" : athlete.name)
                                Spacer()
                                Text(TrainingGroup.name(for: athlete.genderGroupID))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .tag(athlete.athleteID)
                        }
                    } header: {
                        HStack {
                            Text(section.title)
                            Spacer()
                            Button(section.athletes.allSatisfy { selection.contains($0.athleteID) } ? "Deselect" : "Select All") {
                                let ids = Set(section.athletes.map(\.athleteID))
                                if ids.isSubset(of: selection) {
                                    selection.subtract(ids)
                                } else {
                                    selection.formUnion(ids)
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .textCase(nil)
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(selection.isEmpty ? "Move Athletes" : "\(selection.count) Selected")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let movedMessage {
                        Label(movedMessage, systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.go)
                            .transition(.opacity)
                    }
                    HStack(spacing: 10) {
                        Menu {
                            ForEach(groups) { group in
                                Button(group.name) { move(toEventGroup: group.groupID, name: group.name) }
                            }
                            Divider()
                            Button("Unassigned") { move(toEventGroup: "", name: "Unassigned") }
                        } label: {
                            Label("Move to Group", systemImage: "arrow.right.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        Menu {
                            ForEach(TrainingGroup.genderGroups) { group in
                                Button(group.name) { move(toGender: group.id, name: group.name) }
                            }
                        } label: {
                            Label("Men / Women", systemImage: "person.2")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .controlSize(.large)
                    .disabled(selection.isEmpty)
                }
                .padding()
                .background(.bar)
                .animation(.snappy, value: movedMessage)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func move(toEventGroup groupID: String, name: String) {
        let moving = selected
        for athlete in moving { athlete.eventGroupID = groupID }
        finish(count: moving.count, to: name)
    }

    private func move(toGender groupID: String, name: String) {
        let moving = selected
        for athlete in moving { athlete.genderGroupID = groupID }
        finish(count: moving.count, to: name)
    }

    private func finish(count: Int, to name: String) {
        Haptics.success()
        movedMessage = "Moved \(count == 1 ? "1 athlete" : "\(count) athletes") to \(name)"
        selection = []
    }
}
