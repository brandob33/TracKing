import SwiftUI
import SwiftData

/// The team's coaches. The head coach invites assistants, sets what each can do, and can
/// hand the team to someone else; assistants see who's on staff and what they can do.
struct CoachStaffView: View {
    @Environment(AuthModel.self) private var auth
    @State private var staff: StaffModel?
    @State private var isInviting = false

    var body: some View {
        List { Group {
            if let staff {
                let access = auth.access
                if !access.isHeadCoach {
                    Section {
                        ForEach(CoachPermission.allCases) { permission in
                            Label {
                                Text(permission.title)
                            } icon: {
                                Image(systemName: access.can(permission) ? "checkmark.circle.fill" : "xmark.circle")
                                    .foregroundStyle(access.can(permission) ? Theme.go : .secondary)
                            }
                        }
                    } header: {
                        Text("What You Can Do")
                    } footer: {
                        Text("Your head coach sets these.")
                    }
                }

                Section("Coaches") {
                    ForEach(staff.coaches) { coach in
                        if access.isHeadCoach, !staff.isHeadCoach(coach, team: auth.team) {
                            NavigationLink(value: coach) {
                                CoachRow(coach: coach, isHead: false)
                            }
                        } else {
                            CoachRow(coach: coach, isHead: staff.isHeadCoach(coach, team: auth.team))
                        }
                    }
                }

                if access.isHeadCoach && !auth.isOnTeamPlan {
                    Section {
                        TeamPlanPrompt(message: "Assistant coaches are part of the Team plan.")
                            .frame(maxWidth: .infinity)
                    } header: {
                        Text("Invites")
                    }
                } else if access.isHeadCoach {
                    Section {
                        Button("Invite a Coach", systemImage: "person.badge.plus") { isInviting = true }
                        ForEach(staff.invites.filter(\.isOpen)) { invite in
                            InviteRow(invite: invite, teamName: auth.team?.name ?? "the team") {
                                Task { try? await staff.revoke(invite) }
                            }
                        }
                    } header: {
                        Text("Invites")
                    } footer: {
                        Text("Each invite works once, for one coach, for 7 days. Revoke it if it went to the wrong person.")
                    }
                }
            }
        }
        .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle("Coaches")
        .navigationDestination(for: StaffModel.Person.self) { coach in
            if let staff {
                CoachPermissionsView(coach: coach, staff: staff)
            }
        }
        .sheet(isPresented: $isInviting) {
            if let staff {
                InviteCoachView(staff: staff)
            }
        }
        .onAppear {
            guard staff == nil, let teamID = auth.account?.teamID else { return }
            let model = StaffModel(teamID: teamID, access: auth.access)
            model.start()
            staff = model
        }
        .onDisappear { staff?.stop() }
    }
}

private struct CoachRow: View {
    let coach: StaffModel.Person
    let isHead: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(coach.name)
            Text(isHead ? "Head Coach" : summary)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var summary: String {
        let titles = CoachPermission.allCases.filter(coach.permissions.contains).map(\.title)
        return titles.isEmpty ? "Assistant · No access yet" : "Assistant · " + titles.joined(separator: ", ")
    }
}

private struct InviteRow: View {
    let invite: StaffModel.Invite
    let teamName: String
    let onRevoke: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(invite.code)
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                    .textSelection(.enabled)
                Text("Expires \(invite.expiresAt, format: .dateTime.month(.abbreviated).day())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            ShareLink(item: InviteCoachView.shareText(code: invite.code, teamName: teamName)) {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Share invite \(invite.code)")
        }
        .swipeActions {
            Button("Revoke", role: .destructive, action: onRevoke)
        }
    }
}

// MARK: - Inviting

/// Picks what a new coach can do, then makes their single-use invite to share.
private struct InviteCoachView: View {
    let staff: StaffModel
    @Environment(AuthModel.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var permissions = CoachPermission.assistantPreset
    @State private var code: String?
    @State private var isWorking = false
    @State private var errorMessage: String?

    static func shareText(code: String, teamName: String) -> String {
        InviteLink.coachShareText(teamName: teamName, code: code)
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                if let code {
                    Section {
                        Text(code)
                            .font(.system(.largeTitle, design: .monospaced).weight(.bold))
                            .frame(maxWidth: .infinity)
                            .textSelection(.enabled)
                            .padding(.vertical, 8)
                        ShareLink("Share Invite", item: Self.shareText(code: code, teamName: auth.team?.name ?? "the team"))
                    } footer: {
                        Text("Send it only to the coach it's for. It works once and expires in 7 days.")
                    }
                } else {
                    PermissionToggles(permissions: $permissions)
                    if let errorMessage {
                        Section {
                            Text(errorMessage).foregroundStyle(.red)
                        }
                    }
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle(code == nil ? "Invite a Coach" : "Invite Ready")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if code == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", role: .cancel) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Create", action: create)
                            .disabled(isWorking)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
    }

    private func create() {
        guard let uid = auth.uid else { return }
        isWorking = true
        Task {
            do {
                code = try await staff.createInvite(permissions: permissions, createdBy: uid)
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}

// MARK: - One coach

/// What one assistant can do, set by the head coach, with removing them or making them head coach.
private struct CoachPermissionsView: View {
    let coach: StaffModel.Person
    let staff: StaffModel
    @Environment(AuthModel.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var permissions: Set<CoachPermission>
    @State private var isConfirmingRemove = false
    @State private var isConfirmingHandOff = false
    @State private var errorMessage: String?

    init(coach: StaffModel.Person, staff: StaffModel) {
        self.coach = coach
        self.staff = staff
        _permissions = State(initialValue: coach.permissions)
    }

    var body: some View {
        Form { Group {
            PermissionToggles(permissions: $permissions)

            Section {
                Button("Make Head Coach") { isConfirmingHandOff = true }
                Button("Remove from Team", role: .destructive) { isConfirmingRemove = true }
            } footer: {
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
        }
        .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle(coach.name)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: permissions) {
            let permissions = permissions
            Task {
                do { try await staff.setPermissions(permissions, for: coach) } catch { errorMessage = error.localizedDescription }
            }
        }
        .confirmationDialog("Remove \(coach.name)?", isPresented: $isConfirmingRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task {
                    do {
                        try await staff.remove(coach)
                        dismiss()
                    } catch { errorMessage = error.localizedDescription }
                }
            }
        } message: {
            Text("They lose access to the team right away. Times they logged stay.")
        }
        .confirmationDialog("Make \(coach.name) head coach?", isPresented: $isConfirmingHandOff, titleVisibility: .visible) {
            Button("Make Head Coach") {
                guard let uid = auth.uid else { return }
                Task {
                    do {
                        try await staff.makeHeadCoach(coach, replacing: uid)
                        dismiss()
                    } catch { errorMessage = error.localizedDescription }
                }
            }
        } message: {
            Text("They'll manage coaches and team settings, and only they can hand it back. You stay on as a coach with full access.")
        }
    }
}

/// A toggle for each permission, with what it allows.
private struct PermissionToggles: View {
    @Binding var permissions: Set<CoachPermission>

    var body: some View {
        Section {
            ForEach(CoachPermission.allCases) { permission in
                Toggle(isOn: Binding(
                    get: { permissions.contains(permission) },
                    set: { isOn in
                        if isOn { permissions.insert(permission) } else { permissions.remove(permission) }
                    }
                )) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(permission.title)
                            Text(permission.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: permission.systemImage)
                    }
                }
            }
        } header: {
            Text("What They Can Do")
        } footer: {
            Text("Every coach can read the plan and post in chats. You can change these any time.")
        }
    }
}

// MARK: - Athlete joining

/// The head coach's settings for the athletes' team code: whether it lets athletes straight
/// in, when it expires, and making a new one.
struct AthleteJoiningView: View {
    @Environment(AuthModel.self) private var auth
    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @State private var staff: StaffModel?

    private var liveGroups: [EventGroup] { groups.filter { !$0.isGone } }
    @State private var lifetime = CodeLifetime.never
    @State private var isConfirmingNewCode = false
    @State private var errorMessage: String?

    var body: some View {
        Form { Group {
            if let team = auth.team {
                Section {
                    LabeledContent("Team Code") {
                        Text(team.joinCode)
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .textSelection(.enabled)
                    }
                    if let expiresAt = team.joinCodeExpiresAt {
                        LabeledContent(team.isJoinCodeExpired ? "Expired" : "Expires", value: expiresAt.formatted(date: .abbreviated, time: .omitted))
                    }
                    ShareLink(
                        item: InviteLink.teamShareText(teamName: team.name, code: team.joinCode, expiresAt: team.joinCodeExpiresAt),
                        subject: Text("Join \(team.name) on TracKing")
                    ) {
                        Label("Share Invite Link", systemImage: "square.and.arrow.up")
                    }
                    .disabled(team.isJoinCodeExpired)
                    Button("Copy Link", systemImage: "link") {
                        UIPasteboard.general.url = InviteLink.url(.team, code: team.joinCode)
                    }
                    .disabled(team.isJoinCodeExpired)
                } footer: {
                    Text(team.isJoinCodeExpired
                        ? "This code has expired, so its link doesn't work either. Make a new code below."
                        : "The link opens TracKing with your code filled in. Without the app, it shows the code and where to get TracKing.")
                }

                Section {
                    Picker("Team Level", selection: Binding(
                        get: { team.teamLevel },
                        set: { level in
                            errorMessage = nil
                            Task {
                                do { try await auth.setTeamLevel(level) } catch { errorMessage = error.localizedDescription }
                            }
                        }
                    )) {
                        ForEach(TeamLevel.allCases) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text(team.teamLevel.detail)
                }

                Section {
                    Toggle("Let Athletes Join Automatically", isOn: Binding(
                        get: { team.acceptsAthletesAutomatically },
                        set: { isOn in run { try await $0.setAutoAccept(isOn, team: team) } }
                    ))
                } footer: {
                    Text(team.acceptsAthletesAutomatically
                        ? "Anyone with the code joins right away. Good when you've shared it with the whole team."
                        : "Athletes who use the code wait under Join Requests on the Team tab until a coach approves them.")
                }

                if !liveGroups.isEmpty {
                    Section {
                        Picker("New Athletes Start In", selection: Binding(
                            get: { team.newAthleteGroup(from: liveGroups.map(\.groupID)) },
                            set: { groupID in run { try await $0.setNewAthleteGroup(groupID) } }
                        )) {
                            ForEach(liveGroups) { Text($0.name).tag($0.groupID) }
                        }
                    } footer: {
                        Text("New athletes pick their own group when they join, starting with this one. Join requests start in the group they picked, and you can change anyone's group on the Team tab.")
                    }
                }

                Section {
                    Picker("Code Works For", selection: $lifetime) {
                        ForEach(CodeLifetime.allCases) { Text($0.title).tag($0) }
                    }
                    Button("Make a New Code", systemImage: "arrow.triangle.2.circlepath") { isConfirmingNewCode = true }
                } footer: {
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    } else {
                        Text("Changing how long it works starts the clock today. A new code stops the old one, and any message or link with it, from working. Athletes already on the team stay.")
                    }
                }
                .onChange(of: lifetime) {
                    let date = lifetime.expiry()
                    run { try await $0.setCodeExpiry(date, team: team) }
                }
            }
        }
        .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle("Team Level & Joining")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Make a new team code?", isPresented: $isConfirmingNewCode, titleVisibility: .visible) {
            Button("Make New Code") {
                guard let team = auth.team else { return }
                let date = lifetime.expiry()
                run { try await $0.regenerateCode(team: team, expiresAt: date) }
            }
        } message: {
            Text("The current code stops working right away.")
        }
        .onAppear {
            guard staff == nil, let teamID = auth.account?.teamID else { return }
            staff = StaffModel(teamID: teamID, access: auth.access)
        }
    }

    private func run(_ action: @escaping (StaffModel) async throws -> Void) {
        guard let staff else { return }
        errorMessage = nil
        Task {
            do { try await action(staff) } catch { errorMessage = error.localizedDescription }
        }
    }
}
