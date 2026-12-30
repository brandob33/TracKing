import SwiftUI

/// Shown once, right after someone first signs in: their name and whether they're a coach
/// or an athlete, verifying their email if they signed up with one, then creating or joining a
/// team. The account type sets which tabs they get.
struct AccountSetupView: View {
    @Environment(AuthModel.self) private var auth

    @State private var name = ""
    @State private var role: AppRole?
    @State private var birthday: Date?
    @State private var isShowingProtections = false
    @State private var isWorking = false
    @State private var message: String?
    @State private var isUnavailable = false

    /// Athletes can pick any birthday, so the question doesn't hint at an age cutoff (the FTC's
    /// "neutral age screen"); under 13 is turned away after Continue. Coaches and parents must be
    /// 18, so later days are grayed out for them.
    private var latestBirthday: Date {
        role == .athlete ? Calendar.current.startOfDay(for: .now) : BirthDate.latest(forAge: BirthDate.adultAge)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        Group {
            if isUnavailable {
                NotAvailableView { isUnavailable = false }
            } else if auth.account == nil {
                accountStep
            } else if auth.isAskingToVerifyEmail {
                VerifyEmailView(onDone: auth.finishAskingToVerifyEmail)
            } else {
                // Account saved: create or join a team, or skip for now.
                TeamSetupView(onDone: auth.finishSetup)
            }
        }
        .background(Color.screenBackground)
        .onAppear {
            if name.isEmpty { name = auth.suggestedName }
        }
    }

    private var accountStep: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 8) {
                    LogoMark(size: 72)
                    Text("Set Up Your Account")
                        .font(.system(size: 28, weight: .bold))
                    Text("This can't be changed later, so pick the one that fits.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 40)

                TextField("Your name", text: $name)
                    .textContentType(.name)
                    .font(.title3)
                    .padding(14)
                    .background(.background, in: .rect(cornerRadius: 12))

                VStack(spacing: 12) {
                    RoleChoice(
                        title: "I'm a coach",
                        detail: "Create a team, write workouts, and time every group.",
                        systemImage: "stopwatch.fill",
                        isSelected: role == .coach
                    ) { role = .coach }
                    RoleChoice(
                        title: "I'm an athlete",
                        detail: "Join your team, see your workouts, and log your times.",
                        systemImage: "figure.run",
                        isSelected: role == .athlete
                    ) { role = .athlete }
                    RoleChoice(
                        title: "I'm a parent",
                        detail: "Follow your athlete's workouts, times, and team announcements.",
                        systemImage: "figure.and.child.holdinghands",
                        isSelected: role == .parent
                    ) { role = .parent }
                }

                if role != nil {
                    BirthDateField(date: $birthday, latest: latestBirthday)
                }

                if role == .athlete, let birthday, BirthDate(birthday).isMinor, !BirthDate(birthday).isTooYoung {
                    YouthNotice { isShowingProtections = true }
                }

                Button {
                    save()
                } label: {
                    Group {
                        if isWorking { ProgressView() } else { Text("Continue") }
                    }
                    .font(.cardTitle)
                    .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.blue)
                .disabled(trimmedName.isEmpty || role == nil || birthday == nil || isWorking)

                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                Button("Sign Out", role: .destructive) { auth.signOut() }
                    .font(.subheadline)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
        }
        .sheet(isPresented: $isShowingProtections) {
            YouthProtectionsView()
        }
        .onChange(of: role) {
            // Switching to coach or parent grays out more days; clear one that's now too late.
            if let birthday, birthday > latestBirthday { self.birthday = nil }
        }
    }

    private func save() {
        guard let role, let birthday else { return }
        // Under 13: nothing is saved. They can go back and change the date.
        if BirthDate(birthday).isTooYoung {
            isUnavailable = true
            return
        }
        isWorking = true
        message = nil
        Task {
            do {
                try await auth.createAccount(name: trimmedName, role: role, birthDate: BirthDate(birthday))
            } catch {
                message = error.localizedDescription
            }
            isWorking = false
        }
    }
}

/// Create a team or join one as an assistant with an invite (coaches), or join with the team
/// code (athletes). Used during setup, and later from the Team or Profile tab for anyone who
/// skipped it.
struct TeamSetupView: View {
    let onDone: () -> Void

    @Environment(AuthModel.self) private var auth
    @State private var coachChoice = CoachChoice.create
    @State private var level = TeamLevel.highSchool
    @State private var text = ""
    @State private var isWorking = false
    @State private var message: String?
    /// An invite link that was opened, waiting to be used here.
    @AppStorage(InviteLink.pendingCodeKey) private var pendingCode = ""
    @AppStorage(InviteLink.pendingKindKey) private var pendingKind = ""

    enum CoachChoice: String, CaseIterable {
        case create = "Create a Team"
        case join = "Join as Coach"
    }

    private var isCoach: Bool { auth.account?.role == .coach }
    private var isParent: Bool { auth.account?.role == .parent }
    private var isCreating: Bool { isCoach && coachChoice == .create }
    /// Athletes' team codes are 6 characters; coach and parent invites are 8.
    private var codeLength: Int { isCoach || isParent ? 8 : 6 }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var title: String {
        if isParent { return "Follow Your Athlete" }
        if !isCoach { return "Join Your Team" }
        return isCreating ? "Create Your Team" : "Join Your Team"
    }

    private var subtitle: String {
        if isParent { return "Enter the 8-character parent invite. Your athlete makes one in Profile > Invite a Parent, or their coach can." }
        if !isCoach { return "Ask your coach for the team's 6-character code." }
        return isCreating
            ? "You'll be the head coach, with a code to share with your athletes."
            : "Enter the 8-character coach invite from your head coach. Don't have one? Ask them to make one in Profile > Coaches > Invite a Coach."
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 8) {
                    Image(systemName: isCreating ? "person.3.fill" : "person.badge.plus")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.blue)
                    Text(title)
                        .font(.system(size: 28, weight: .bold))
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 40)

                if isCoach {
                    Picker("Team", selection: $coachChoice) {
                        ForEach(CoachChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: coachChoice) {
                        // Keep a code filled in from an invite link.
                        if text != pendingCode || pendingCode.isEmpty { text = "" }
                        message = nil
                    }
                }

                if isCreating {
                    TeamLevelPicker(level: $level)
                }

                TextField(isCreating ? "Team name, e.g. UCI Sprints & Hurdles" : (isCoach ? "Coach invite" : isParent ? "Parent invite" : "Team code"), text: $text)
                    .font(isCreating ? .title3 : .system(.title2, design: .monospaced).weight(.semibold))
                    .multilineTextAlignment(isCreating ? .leading : .center)
                    .textInputAutocapitalization(isCreating ? .words : .characters)
                    .autocorrectionDisabled(!isCreating)
                    .padding(14)
                    .background(.background, in: .rect(cornerRadius: 12))
                    .onChange(of: text) { _, newValue in
                        // Keep codes to their length while typing.
                        if !isCreating, newValue.count > codeLength { text = String(newValue.prefix(codeLength)) }
                    }

                Button {
                    submit()
                } label: {
                    Group {
                        if isWorking { ProgressView() } else { Text(isCreating ? "Create Team" : isParent ? "Follow Athlete" : "Join Team") }
                    }
                    .font(.cardTitle)
                    .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.blue)
                .disabled(isWorking || (isCreating ? trimmed.isEmpty : trimmed.count != codeLength))

                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                Button("Not Now", action: onDone)
                    .font(.subheadline)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
        }
        .background(Color.screenBackground)
        .onAppear(perform: useInviteLink)
        .onChange(of: pendingCode) { useInviteLink() }
    }

    /// Fills in the code from an invite link, if it's the right kind for this account.
    private func useInviteLink() {
        guard !pendingCode.isEmpty, let kind = InviteLink.Kind(rawValue: pendingKind), let role = auth.account?.role else { return }
        guard kind.role == role else {
            message = switch kind {
            case .team: "That invite link is for athletes. Ask your coach for the right kind of invite."
            case .coach: "That invite link is for coaches."
            case .parent: "That invite link is for parents."
            }
            InviteLink.clearPending()
            return
        }
        if kind == .coach { coachChoice = .join }
        text = pendingCode
        message = nil
    }

    private func submit() {
        isWorking = true
        message = nil
        Task {
            do {
                if isCreating {
                    try await auth.createTeam(named: trimmed, level: level)
                } else if isParent {
                    try await auth.joinTeamAsParent(code: trimmed)
                } else if isCoach {
                    try await auth.joinTeamAsCoach(code: trimmed)
                } else {
                    try await auth.joinTeam(code: trimmed)
                }
                InviteLink.clearPending()
                onDone()
            } catch {
                message = error.localizedDescription
            }
            isWorking = false
        }
    }
}

/// What an athlete sees after asking to join a team that approves new athletes.
struct PendingApprovalView: View {
    @Environment(AuthModel.self) private var auth
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                ContentUnavailableView {
                    Label("Waiting for Your Coach", systemImage: "hourglass")
                } description: {
                    Text("You asked to join \(auth.team?.name ?? "the team"). You'll see the team's plan as soon as a coach approves you.")
                    if let message {
                        Text(message).foregroundStyle(.red)
                    }
                } actions: {
                    Button("Cancel Request", role: .destructive) {
                        Task {
                            do { try await auth.cancelJoinRequest() } catch { message = error.localizedDescription }
                        }
                    }
                    Button("Sign Out") { auth.signOut() }
                }
                GroupPickCard()
                    .padding(.horizontal)
            }
            .padding(.top, 40)
        }
        .background(Color.screenBackground)
    }
}

/// High school, college, or personal training, picked when a coach makes a team.
struct TeamLevelPicker: View {
    @Binding var level: TeamLevel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Team Level")
                .font(.subheadline.weight(.semibold))
            Picker("Team Level", selection: $level) {
                ForEach(TeamLevel.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(level.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The birthday, asked of everyone at sign-up. Days after `latest` are grayed out (only coaches
/// and parents get a cutoff; athletes can pick any past day).
struct BirthDateField: View {
    @Binding var date: Date?
    let latest: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Birthday")
                    .font(.title3)
                Spacer()
                if date == nil {
                    Button("Choose") { date = latest }
                }
            }
            if let date {
                DatePicker(
                    "Birthday",
                    selection: Binding(get: { date }, set: { self.date = $0 }),
                    in: BirthDate.earliest...latest,
                    displayedComponents: .date
                )
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.background, in: .rect(cornerRadius: 12))
    }
}

/// "Some features work differently for athletes under 18", with an info button.
struct YouthNotice: View {
    let onInfo: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "shield.lefthalf.filled")
                .foregroundStyle(Theme.blue)
            Text("Some features work differently for athletes under 18, to keep everyone safe.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("What's different", systemImage: "info.circle", action: onInfo)
                .labelStyle(.iconOnly)
                .font(.title3)
        }
        .padding(12)
        .background(Theme.blue.opacity(0.08), in: .rect(cornerRadius: 12))
    }
}

/// What works differently for athletes under 18.
struct YouthProtectionsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    ForEach(YouthProtections.items, id: \.title) { item in
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.headline)
                                Text(item.detail)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: item.systemImage)
                                .foregroundStyle(Theme.blue)
                        }
                        .padding(.vertical, 2)
                    }
                } footer: {
                    Text("High school teams use these for every athlete. They follow U.S. Center for SafeSport and high school federation guidance for coaches.")
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("For Athletes Under 18")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// Asks once for the birthday of an account made before sign-up asked for it. An athlete
/// birthday under 13 shows NotAvailableView, so an account under 13 can't go past this screen.
struct BirthDatePromptView: View {
    @Environment(AuthModel.self) private var auth
    @State private var birthday: Date?
    @State private var isShowingProtections = false
    @State private var isWorking = false
    @State private var message: String?

    @State private var isUnavailable = false

    private var latestBirthday: Date {
        auth.account?.role == .athlete ? Calendar.current.startOfDay(for: .now) : BirthDate.latest(forAge: BirthDate.adultAge)
    }

    var body: some View {
        if isUnavailable {
            NotAvailableView { isUnavailable = false }
        } else {
            prompt
        }
    }

    private var prompt: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 8) {
                    LogoMark(size: 72)
                    Text("One More Thing")
                        .font(.system(size: 28, weight: .bold))
                    Text("TracKing now asks for your birthday, so athletes under 18 get the right protections. It can't be changed later.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 40)

                BirthDateField(date: $birthday, latest: latestBirthday)

                if auth.account?.role == .athlete, let birthday, BirthDate(birthday).isMinor, !BirthDate(birthday).isTooYoung {
                    YouthNotice { isShowingProtections = true }
                }

                Button {
                    save()
                } label: {
                    Group {
                        if isWorking { ProgressView() } else { Text("Continue") }
                    }
                    .font(.cardTitle)
                    .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.blue)
                .disabled(birthday == nil || isWorking)

                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                Button("Sign Out", role: .destructive) { auth.signOut() }
                    .font(.subheadline)
            }
            .padding(.horizontal, 24)
        }
        .background(Color.screenBackground)
        .sheet(isPresented: $isShowingProtections) {
            YouthProtectionsView()
        }
    }

    private func save() {
        guard let birthday else { return }
        if BirthDate(birthday).isTooYoung {
            isUnavailable = true
            return
        }
        isWorking = true
        message = nil
        Task {
            do {
                try await auth.setBirthDate(BirthDate(birthday))
            } catch {
                message = error.localizedDescription
            }
            isWorking = false
        }
    }
}

/// Shown instead of signing up when the birthday is under 13. It doesn't say why, so it doesn't
/// tell anyone which date to pick. Nothing has been saved.
struct NotAvailableView: View {
    @Environment(AuthModel.self) private var auth
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            LogoMark(size: 72)
            Text("TracKing Isn't Available")
                .font(.system(size: 26, weight: .bold))
            Text("Sorry, you can't make a TracKing account right now.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            Button("Go Back", action: onBack)
                .buttonStyle(.bordered)
            Button("Sign Out", role: .destructive) { auth.signOutAfterAgeCheck() }
                .font(.subheadline)
                .padding(.bottom, 32)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .background(Color.screenBackground)
    }
}

/// A big tappable card for picking coach, athlete, or parent.
private struct RoleChoice: View {
    let title: String
    let detail: String
    let systemImage: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(Theme.blue))
                    .frame(width: 48, height: 48)
                    .background(isSelected ? AnyShapeStyle(Theme.blue) : AnyShapeStyle(Theme.blue.opacity(0.12)), in: .rect(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.cardTitle)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? AnyShapeStyle(Theme.blue) : AnyShapeStyle(.tertiary))
            }
            .padding(14)
            .cardSurface()
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(isSelected ? Theme.blue : .clear, lineWidth: 2)
            }
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#Preview {
    AccountSetupView()
        .environment(AuthModel())
}
