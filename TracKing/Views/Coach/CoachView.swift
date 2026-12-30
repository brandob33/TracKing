import SwiftUI
import SwiftData
import FirebaseFirestore

/// The coach's Team tab: the roster, and the team's Analytics a tap away.
struct CoachTeamView: View {
    enum TeamSection: String, CaseIterable {
        case roster = "Roster"
        case analytics = "Analytics"
    }

    @Environment(\.teamAccess) private var access
    @Environment(AuthModel.self) private var auth
    @State private var section = TeamSection.roster

    private var sections: [TeamSection] {
        TeamSection.allCases.filter { section in
            switch section {
            case .roster: access.can(.roster) || access.can(.plan)
            case .analytics: access.can(.results)
            }
        }
    }

    private var shown: TeamSection {
        sections.contains(section) ? section : (sections.first ?? .roster)
    }

    private var picker: AnyView? {
        guard sections.count > 1 else { return nil }
        return AnyView(
            Picker("Section", selection: Binding(get: { shown }, set: { section = $0 })) {
                ForEach(sections, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 220)
        )
    }

    var body: some View {
        switch shown {
        case .roster:
            CoachView(sectionPicker: picker)
        case .analytics:
            if auth.isOnTeamPlan {
                CoachAnalyticsView(sectionPicker: picker)
            } else {
                NavigationStack {
                    ContentUnavailableView(
                        "Analytics",
                        systemImage: "chart.xyaxis.line",
                        description: Text("Progress at every distance, on-pace rates, training bests, and check-ins come with the Team plan. Start it in Profile.")
                    )
                    .toolbar {
                        if let picker {
                            ToolbarItem(placement: .principal) { picker }
                        }
                    }
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
    }
}

/// The coach's roster list: athletes waiting to join, event groups (with plan permission), and
/// the roster (assigning groups needs roster permission).
struct CoachView: View {
    /// The Roster/Analytics switch when shown inside the Team tab.
    var sectionPicker: AnyView? = nil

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
    @State private var isAddingAthletes = false

    var body: some View {
        NavigationStack {
            List { Group {
                if access.can(.roster), let staff, !staff.pendingAthletes.isEmpty {
                    JoinRequestsSection(staff: staff, groups: groups, openNames: roster.filter(\.isRosterOnly), errorMessage: $requestError)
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
                                 : "Add your athletes by name to start timing today. When they download TracKing and join with your code, they claim their name and keep their times.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        if let team = auth.team {
                            ShareLink(
                                item: InviteLink.teamShareText(teamName: team.name, code: team.joinCode, expiresAt: team.joinCodeExpiresAt),
                                subject: Text("Join \(team.name) on TracKing")
                            ) {
                                Label("Share Invite Link", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                    if access.can(.roster) {
                        Button("Add Athletes by Name", systemImage: "person.badge.plus") {
                            isAddingAthletes = true
                        }
                    }
                    ForEach(roster) { athlete in
                        rosterRow(athlete)
                            .swipeActions {
                                if athlete.isRosterOnly, access.can(.roster) {
                                    Button("Remove", role: .destructive) { removeRosterName(athlete) }
                                }
                            }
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
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Team")
            .navigationBarTitleDisplayMode(sectionPicker == nil ? .automatic : .inline)

            .navigationDestination(for: EventGroup.self) { group in
                EventGroupDetailView(group: group)
            }
            .sheet(isPresented: $isMovingAthletes) {
                BulkMoveSheet(athletes: roster, groups: groups)
            }
            .sheet(isPresented: $isAddingAthletes) {
                AddAthletesSheet(groups: groups)
            }
            .toolbar {
                if let sectionPicker {
                    ToolbarItem(placement: .principal) { sectionPicker }
                }
                if access.can(.plan) {
                    ToolbarItem(placement: .primaryAction) { EditButton() }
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
                "Delete \(groupToDelete.flatMap { $0.isGone ? nil : $0.name } ?? "Group")?",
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
                Text("This removes every set, start time, and note written for \(group.isGone ? "it" : group.name). Athletes in the group will be unassigned.")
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
        let row = LabeledContent {
            Text(TrainingGroup.name(for: athlete.eventGroupID, eventGroupNames: groupNames))
        } label: {
            HStack(spacing: 6) {
                Text(athlete.name.isEmpty ? "Unnamed Athlete" : athlete.name)
                if athlete.isRosterOnly {
                    Text("Not joined")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.quietFill, in: .capsule)
                        .accessibilityLabel("hasn't joined yet")
                } else if access.can(.roster), athlete.linkedRosterName.isEmpty,
                          RosterLink.suggestion(for: athlete.name, in: roster.filter(\.isRosterOnly)) != nil {
                    // Joined, and a name the coach added matches: tap through to link it.
                    Label("Link name", systemImage: "link")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.blue)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.blue.opacity(0.12), in: .capsule)
                }
            }
        }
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

    /// Takes a name the coach added off the roster. Times already logged for it stay in the
    /// coach's history.
    private func removeRosterName(_ athlete: Athlete) {
        if let teamID = auth.account?.teamID, !SampleData.isDemo {
            Firestore.firestore().collection("teams").document(teamID).collection("roster").document(athlete.athleteID).delete()
        } else {
            modelContext.delete(athlete)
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
        roster.count { $0.eventGroupID == group.groupID }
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
        if !group.isGone { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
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
    @Query(sort: \Athlete.name) private var athletes: [Athlete]
    @Environment(AuthModel.self) private var auth
    @Environment(\.teamAccess) private var access
    @State private var isInvitingParent = false
    @State private var linking: Athlete?
    @State private var isConfirmingUnlink = false
    @State private var isWorking = false
    @State private var linkError: String?

    /// Names the coach added that nobody has claimed, best match first.
    private var openNames: [Athlete] {
        let names = athletes.filter { $0.isRosterOnly && !$0.isGone }
        guard let match = RosterLink.suggestion(for: athlete.name, in: names)?.name else { return names }
        return [match] + names.filter { $0.athleteID != match.athleteID }
    }

    private var canLink: Bool {
        auth.account?.teamID != nil && access.can(.roster) && !athlete.isRosterOnly && !athlete.athleteID.isEmpty && !SampleData.isDemo
    }

    var body: some View {
        if athlete.isGone {
            RemovedView()
        } else {
            liveBody
        }
    }

    @ViewBuilder
    private var liveBody: some View {
        Form { Group {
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

            if athlete.isRosterOnly {
                Section {
                    TextField("Name", text: $athlete.name)
                        .textInputAutocapitalization(.words)
                } header: {
                    Text("Name")
                } footer: {
                    Text("\(athlete.name.isEmpty ? "This athlete" : athlete.name) hasn't joined yet. When they join with your team code, they tap this name and keep every time you've logged.")
                }
            } else if auth.team != nil, access.can(.roster), !athlete.athleteID.isEmpty {
                Section {
                    Button("Invite a Parent", systemImage: "figure.and.child.holdinghands") { isInvitingParent = true }
                } footer: {
                    Text("Makes a one-time code for \(athlete.name.isEmpty ? "this athlete" : athlete.name)'s parent or guardian. Parents see the athlete's workouts, times, and announcements, and change nothing.")
                }
            }

            if canLink {
                rosterNameSection
            }
        }
        .listRowBackground(Theme.card)
        }
        .themedList()
        .disabled(isWorking)
        .sheet(isPresented: $isInvitingParent) {
            InviteParentView(athleteID: athlete.athleteID, athleteName: athlete.name.isEmpty ? "your athlete" : athlete.name)
        }
        .confirmationDialog(
            "Link to \(linking?.name ?? "")?",
            isPresented: Binding(get: { linking != nil }, set: { if !$0 { linking = nil } }),
            titleVisibility: .visible,
            presenting: linking
        ) { name in
            Button("Link") { link(name) }
        } message: { name in
            Text("Times and attendance you logged for \(name.name) move to \(athlete.name.isEmpty ? "this athlete" : athlete.name), and they join \(name.name)'s group. You can unlink it later.")
        }
        .confirmationDialog("Unlink \(athlete.linkedRosterName)?", isPresented: $isConfirmingUnlink, titleVisibility: .visible) {
            Button("Unlink", role: .destructive, action: unlink)
        } message: {
            Text("\(athlete.linkedRosterName) goes back on the roster with the times logged for it before it was linked. Times logged since stay with \(athlete.name.isEmpty ? "this athlete" : athlete.name).")
        }
        .alert("Couldn't Change the Roster Name", isPresented: Binding(get: { linkError != nil }, set: { if !$0 { linkError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(linkError ?? "")
        }
        .navigationTitle(athlete.name.isEmpty ? "Athlete" : athlete.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Which name the coach added, if any, this athlete's account is linked to.
    @ViewBuilder
    private var rosterNameSection: some View {
        if !athlete.linkedRosterName.isEmpty {
            Section {
                LabeledContent("Linked To", value: athlete.linkedRosterName)
                Button("Unlink Roster Name", systemImage: "xmark.circle", role: .destructive) { isConfirmingUnlink = true }
            } header: {
                Text("Roster Name")
            } footer: {
                Text("Linked the wrong name? Unlink it to put the name back on the roster with its times.")
            }
        } else if !openNames.isEmpty {
            Section {
                Menu {
                    ForEach(openNames) { name in
                        Button(name.name) { linking = name }
                    }
                } label: {
                    Label(isWorking ? "Linking…" : "Link to a Roster Name", systemImage: "link")
                }
                if let match = RosterLink.suggestion(for: athlete.name, in: openNames) {
                    Button("Link to \(match.name.name)", systemImage: "person.crop.circle.badge.checkmark") { linking = match.name }
                        .fontWeight(.semibold)
                }
            } header: {
                Text("Roster Name")
            } footer: {
                if let match = RosterLink.suggestion(for: athlete.name, in: openNames), !match.isExact {
                    Text("\(match.name.name) is a possible match. Check it's the same person before linking.")
                } else {
                    Text("Did you add \(athlete.name.isEmpty ? "this athlete" : athlete.name) by name before they joined? Link it to move those times to their account.")
                }
            }
        }
    }

    private func link(_ name: Athlete) {
        guard let teamID = auth.account?.teamID else { return }
        let rosterID = name.athleteID
        isWorking = true
        Task {
            do {
                try await RosterLink.link(rosterID: rosterID, to: athlete.athleteID, teamID: teamID)
                Haptics.success()
            } catch {
                linkError = "That name may already be linked to someone else. Check the roster and try again."
            }
            isWorking = false
        }
    }

    private func unlink() {
        guard let teamID = auth.account?.teamID else { return }
        isWorking = true
        Task {
            do {
                try await RosterLink.unlink(athleteID: athlete.athleteID, teamID: teamID)
                Haptics.success()
            } catch {
                linkError = "Couldn't unlink right now. Check your connection and try again."
            }
            isWorking = false
        }
    }
}

#Preview {
    CoachView()
        .environment(AuthModel())
        .modelContainer(SampleData.previewContainer)
}

/// Athletes who used the join code while approval was on, for a roster coach to let in. Each
/// starts in the group they picked (or the team's group for new athletes), linked to the
/// matching name the coach added, so Approve is usually one tap.
private struct JoinRequestsSection: View {
    let staff: StaffModel
    let groups: [EventGroup]
    /// Names the coach added that nobody has claimed yet.
    let openNames: [Athlete]
    @Binding var errorMessage: String?

    @Environment(AuthModel.self) private var auth
    /// The coach's changes to each athlete's group, by athlete ID.
    @State private var pickedGroups: [String: String] = [:]
    /// The coach's changes to each athlete's roster name, by athlete ID: a roster ID, or "" for none.
    @State private var pickedNames: [String: String] = [:]

    private var groupIDs: [String] { groups.filter { !$0.isGone }.map(\.groupID) }

    private func groupID(for athlete: StaffModel.Person) -> String {
        if let picked = pickedGroups[athlete.id] { return picked }
        if groupIDs.contains(athlete.member.eventGroupID) { return athlete.member.eventGroupID }
        return auth.team?.newAthleteGroup(from: groupIDs) ?? groupIDs.first ?? ""
    }

    /// The name shown for an athlete: the coach's pick, or a suggested match.
    private func rosterName(for athlete: StaffModel.Person) -> (name: Athlete, isSuggestion: Bool, isExact: Bool)? {
        if let picked = pickedNames[athlete.id] {
            return openNames.first { $0.athleteID == picked }.map { ($0, false, true) }
        }
        return RosterLink.suggestion(for: athlete.member.name, in: openNames).map { ($0.name, true, $0.isExact) }
    }

    /// Every waiting athlete with what's picked for them. A name goes to one athlete only.
    /// With `exactOnly`, a partial match ("Brandon" for "Brandon Burns") isn't linked, so
    /// Approve All never links a name the coach hasn't looked at.
    private func choices(exactOnly: Bool = false) -> [(StaffModel.Person, eventGroupID: String, rosterID: String?)] {
        var used = Set<String>()
        return staff.pendingAthletes.map { athlete in
            let shown = rosterName(for: athlete)
            var rosterID = shown?.name.athleteID
            if exactOnly, shown?.isExact == false { rosterID = nil }
            if let id = rosterID, !used.insert(id).inserted { rosterID = nil }
            return (athlete, groupID(for: athlete), rosterID)
        }
    }

    var body: some View {
        Section {
            if staff.pendingAthletes.count > 1 {
                Button("Approve All \(staff.pendingAthletes.count)", systemImage: "checkmark.circle.fill") {
                    let choices = choices(exactOnly: true)
                    run { try await staff.approveAll(choices) }
                }
                .fontWeight(.semibold)
            }
            ForEach(choices(), id: \.0.id) { athlete, eventGroupID, rosterID in
                requestRow(athlete, eventGroupID: eventGroupID, rosterID: rosterID)
            }
        } header: {
            Text("Join Requests")
        } footer: {
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            } else {
                Text("They used your team code or invite link. Approve only athletes you know. Linking a name you added moves the times you logged for it to their account. Approve All links exact name matches only.")
            }
        }
    }

    private func requestRow(_ athlete: StaffModel.Person, eventGroupID: String, rosterID: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(athlete.name)
                    .fontWeight(.semibold)
                Spacer()
                Button("Decline", role: .destructive) { run { try await staff.decline(athlete) } }
                    .buttonStyle(.bordered)
                Button("Approve") { run { try await staff.approve(athlete, eventGroupID: eventGroupID, rosterID: rosterID) } }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.small)

            HStack(spacing: 8) {
                Menu {
                    Picker("Event Group", selection: Binding(get: { eventGroupID }, set: { pickedGroups[athlete.id] = $0 })) {
                        Text("Unassigned").tag("")
                        ForEach(groups.filter { !$0.isGone }) { group in
                            Text(group.name).tag(group.groupID)
                        }
                    }
                } label: {
                    chip(groups.first { $0.groupID == eventGroupID }?.name ?? "Unassigned", systemImage: "person.3")
                }
                if !openNames.isEmpty {
                    Menu {
                        Picker("Roster Name", selection: Binding(get: { rosterID ?? "" }, set: { pickedNames[athlete.id] = $0 })) {
                            Text("Don't Link").tag("")
                            ForEach(openNames) { name in
                                Text(name.name).tag(name.athleteID)
                            }
                        }
                    } label: {
                        chip(openNames.first { $0.athleteID == rosterID }.map { "Link to \($0.name)" } ?? "No Roster Name", systemImage: "link")
                    }
                }
            }
            if let shown = rosterName(for: athlete), shown.isSuggestion, !shown.isExact, rosterID == shown.name.athleteID {
                Label("Possible match. Check it's the same person before approving.", systemImage: "questionmark.circle")
                    .font(.caption)
                    .foregroundStyle(Theme.rest)
            }
            if athlete.member.choseOwnGroup == true, pickedGroups[athlete.id] == nil, eventGroupID == athlete.member.eventGroupID {
                Text("They picked this group.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func chip(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 4) {
            Label(title, systemImage: systemImage)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2)
        }
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Theme.quietFill, in: .capsule)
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
            List(selection: $selection) { Group {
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
            .listRowBackground(Theme.card)
            }
            .themedList()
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
                        // A group everyone picked is already in is grayed out.
                        Menu {
                            ForEach(groups) { group in
                                Button(group.name) { move(toEventGroup: group.groupID, name: group.name) }
                                    .disabled(selected.allSatisfy { $0.eventGroupID == group.groupID })
                            }
                            Divider()
                            Button("Unassigned") { move(toEventGroup: "", name: "Unassigned") }
                                .disabled(selected.allSatisfy { !knownGroupIDs.contains($0.eventGroupID) })
                        } label: {
                            Label("Move to Group", systemImage: "arrow.right.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        Menu {
                            ForEach(TrainingGroup.genderGroups) { group in
                                Button(group.name) { move(toGender: group.id, name: group.name) }
                                    .disabled(selected.allSatisfy { $0.genderGroupID == group.id })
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

    private var knownGroupIDs: Set<String> { Set(groups.map(\.groupID)) }

    /// Moves only those not already there, so the count is how many actually moved.
    private func move(toEventGroup groupID: String, name: String) {
        let moving = selected.filter { groupID.isEmpty ? knownGroupIDs.contains($0.eventGroupID) : $0.eventGroupID != groupID }
        for athlete in moving { athlete.eventGroupID = groupID }
        finish(count: moving.count, to: name)
    }

    private func move(toGender groupID: String, name: String) {
        let moving = selected.filter { $0.genderGroupID != groupID }
        for athlete in moving { athlete.genderGroupID = groupID }
        finish(count: moving.count, to: name)
    }

    private func finish(count: Int, to name: String) {
        Haptics.success()
        movedMessage = "Moved \(count == 1 ? "1 athlete" : "\(count) athletes") to \(name)"
        selection = []
    }
}

/// Adds athletes by name, one per line, so the coach can time them before they have the app.
/// When an athlete joins with the team code, they pick their name and keep their times.
private struct AddAthletesSheet: View {
    let groups: [EventGroup]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AuthModel.self) private var auth
    @State private var text = ""
    @State private var eventGroupID = ""
    @State private var genderGroupID = TrainingGroup.men.id
    @FocusState private var isTyping: Bool

    private var names: [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { String($0.prefix(80)) }
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    // Not a TextField: there, Return closes the keyboard instead of starting a new line.
                    TextEditor(text: $text)
                        .frame(minHeight: 150)
                        .scrollContentBackground(.hidden)
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text("One name per line")
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 8)
                                    .padding(.leading, 5)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                        .accessibilityLabel("Names, one per line")
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .focused($isTyping)
                } header: {
                    Text("Names")
                } footer: {
                    Text("Paste a list or type one name per line. You can time them right away. When they join with your team code, they tap their name and their times come with them.")
                }

                Section("Put them in") {
                    Picker("Event Group", selection: $eventGroupID) {
                        Text("Unassigned").tag("")
                        ForEach(groups) { group in
                            Text(group.name).tag(group.groupID)
                        }
                    }
                    Picker("Men or Women", selection: $genderGroupID) {
                        ForEach(TrainingGroup.genderGroups) { group in
                            Text(group.name).tag(group.id)
                        }
                    }
                }

            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Add Athletes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(names.count > 1 ? "Add \(names.count)" : "Add") { add() }
                        .disabled(names.isEmpty)
                }
            }
            .onAppear {
                isTyping = true
                if eventGroupID.isEmpty, let first = groups.first { eventGroupID = first.groupID }
            }
        }
    }

    private func add() {
        let names = self.names
        guard !names.isEmpty else { return }
        guard let teamID = auth.account?.teamID, let uid = auth.uid, !SampleData.isDemo else {
            // No team yet (or demo data): keep them on this phone.
            for name in names {
                let athlete = Athlete(name: name, genderGroupID: genderGroupID, eventGroupID: eventGroupID)
                athlete.isRosterOnly = true
                modelContext.insert(athlete)
            }
            Haptics.success()
            dismiss()
            return
        }
        let roster = Firestore.firestore().collection("teams").document(teamID).collection("roster")
        let batch = Firestore.firestore().batch()
        for name in names {
            batch.setData([
                "name": name,
                "eventGroupID": eventGroupID,
                "genderGroupID": genderGroupID,
                "createdBy": uid,
                "createdAt": FieldValue.serverTimestamp(),
                "claimedBy": NSNull(),
            ], forDocument: roster.document())
        }
        // The roster listener adds them as soon as the write lands, offline too.
        batch.commit()
        Haptics.success()
        dismiss()
    }
}
