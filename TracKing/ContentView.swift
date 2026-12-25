import SwiftUI
import SwiftData

/// What kind of account someone has. It's picked when the account is created and decides
/// which tabs they get: the coach's (limited by their permissions on the team) or the athlete's.
enum AppRole: String, Codable {
    case coach
    case athlete
    /// A parent or guardian following one athlete: read-only.
    case parent
}

/// Debug builds only: lets a coach switch to the athlete's tabs to try them out, without a
/// second account. Release builds always show the tabs for the account type.
enum AthletePreview {
    static let key = "PreviewAsAthlete"
    /// The App Store demo's launch argument for the athlete tabs.
    static let appStoreKey = "AppStoreAthleteView"

    static var isAvailable: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }
}

/// The tabs, so the app can switch to one, e.g. Chat when a notification is tapped.
enum AppTab: Hashable {
    case workout, results, analytics, chat, library, team, profile, today, history
}

/// The app's root: sign in, set up the account the first time, then the tabs for that
/// account type.
struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var athletes: [Athlete]
    @Query private var eventGroups: [EventGroup]
    @State private var auth = AuthModel()
    /// Every group's clock and rest, kept here so timing carries on across tabs.
    @State private var board = TrackBoardModel()
    /// Automatic, light, or dark, from Profile.
    @AppStorage(AppAppearance.storageKey) private var appearance: AppAppearance = .automatic
    @State private var chats = ChatStore()
    @State private var subscription = TeamSubscription()
    @State private var isShowingSplash = true
    /// An invite link that was opened, waiting for its join screen.
    @AppStorage(InviteLink.pendingCodeKey) private var pendingInviteCode = ""
    @State private var isShowingInviteJoin = false
    @State private var isShowingAlreadyOnTeam = false
    /// The Team plan pitch pops up for a head coach on Free, at most once a week.
    @AppStorage(TeamPlanPaywall.lastShownKey) private var paywallLastShown: Double = 0
    @State private var isShowingPaywall = false
    /// For a parent following siblings: whose data this phone holds now.
    @State private var syncedParentAthleteID: String?
    @AppStorage(AthletePreview.key) private var isPreviewingAsAthlete = false
    /// The open tab, so a tapped chat notification can switch to Chat.
    @State private var selectedTab: AppTab = .workout

    /// Whether a coach is looking at the athlete tabs. In the App Store demo that's set only by
    /// the scheme's `-AppStoreAthleteView YES` argument, since the banner with Back to Coach is hidden.
    private var showsAthletePreview: Bool {
        if SampleData.isAppStoreDemo {
            return UserDefaults.standard.bool(forKey: AthletePreview.appStoreKey)
        }
        return isPreviewingAsAthlete
    }

    /// The athlete using this device, as opposed to teammates on the coach's roster.
    private var deviceAthlete: Athlete? {
        athletes.first { $0.isDeviceUser }
    }

    private enum InvitePrompt: Equatable {
        case none, join, alreadyOnTeam
    }

    /// What to do with an opened invite link right now.
    private var invitePrompt: InvitePrompt {
        guard !pendingInviteCode.isEmpty, auth.state == .ready, !auth.needsBirthDate, let account = auth.account else { return .none }
        if account.role == .parent {
            // A parent who hasn't followed anyone yet already sees the join screen. One who has
            // can add a sibling with another parent invite.
            return auth.linkedAthleteID == nil ? .none : .join
        }
        return account.teamID == nil ? .join : .alreadyOnTeam
    }

    /// Who the athlete screens are for. In demo mode that's Brandon from the sample roster,
    /// so the athlete view has practice history to show.
    private var shownAthlete: Athlete? {
        if SampleData.isDemo, let demoAthlete = athletes.first(where: { !$0.isDeviceUser && $0.name == SampleData.demoAthleteName }) {
            return demoAthlete
        }
        return deviceAthlete
    }

    /// Athlete screens show and log only this athlete's own sets and times.
    private var athleteProfile: AthleteProfile {
        guard let shownAthlete else { return .sample }
        // A coach trying the athlete view isn't in a group, so show them a sprinter's plan.
        if showsAthletePreview, auth.account?.role == .coach, shownAthlete.isDeviceUser, shownAthlete.eventGroupID.isEmpty {
            var profile = shownAthlete.profile
            profile.groupIDs = AthleteProfile.sample.groupIDs
            return profile
        }
        return shownAthlete.profile
    }

    var body: some View {
        Group {
            switch auth.state {
            case .loading:
                Color.screenBackground.ignoresSafeArea()
            case .signedOut:
                SignInView()
            case .needsAccount:
                AccountSetupView()
            case .failed(let message):
                ContentUnavailableView {
                    Label("Couldn't Load Your Account", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") { Task { await auth.loadAccount() } }
                        .buttonStyle(.borderedProminent)
                    Button("Sign Out", role: .destructive) { auth.signOut() }
                }
            case .ready where auth.needsBirthDate:
                BirthDatePromptView()
            case .ready:
                switch auth.account?.role {
                case .coach? where AthletePreview.isAvailable && showsAthletePreview:
                    athleteTabs
                        // The App Store demo hides the banner so athlete screenshots look real.
                        // Switch views there with the scheme's -AppStoreAthleteView argument.
                        .safeAreaInset(edge: .top, spacing: 0) {
                            if !SampleData.isAppStoreDemo { athletePreviewBanner }
                        }
                case .coach?: coachTabs
                case .athlete? where auth.isPendingApproval: PendingApprovalView()
                case .athlete?: athleteTabs
                case .parent? where auth.linkedAthleteID == nil:
                    // Signed up as a parent but hasn't used an invite yet.
                    TeamSetupView(onDone: {})
                case .parent?: parentTabs
                case nil: AccountSetupView()
                }
            }
        }
        .overlay {
            // Hold the logo until we know whether someone is signed in, so the sign-in
            // screen doesn't flash up first.
            if isShowingSplash || auth.state == .loading {
                SplashView()
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: auth.state)
        .tint(Theme.blue)
        .preferredColorScheme(appearance.colorScheme)
        .environment(auth)
        .environment(board)
        .environment(chats)
        .environment(subscription)
        .environment(\.teamAccess, auth.access)
        .environment(\.eventGroupNames, Dictionary(eventGroups.map { ($0.groupID, $0.name) }, uniquingKeysWith: { first, _ in first }))
        .onChange(of: auth.account) { linkDeviceAthlete() }
        .onChange(of: auth.linkedAthleteName) { linkDeviceAthlete() }
        .onChange(of: isPreviewingAsAthlete) { selectedTab = firstTab }
        .onChange(of: auth.deletedAccountCount) { clearLocalData(forgetDeviceAthlete: true) }
        .onChange(of: NotificationRouter.shared.pendingChatID) { _, chatID in
            if chatID != nil { selectedTab = .chat }
        }
        .onChange(of: NotificationRouter.shared.opensToday) { _, opens in
            guard opens else { return }
            if showsAthleteTabs { selectedTab = .today }
            NotificationRouter.shared.opensToday = false
        }
        .task { await followAccount() }
        // An invite link opens the join screen with its code filled in, once the person is
        // signed in and set up. Someone already on a team is told instead.
        .onChange(of: invitePrompt, initial: true) { _, prompt in
            switch prompt {
            case .join: isShowingInviteJoin = true
            case .alreadyOnTeam: isShowingAlreadyOnTeam = true
            case .none: break
            }
        }
        .sheet(isPresented: $isShowingInviteJoin, onDismiss: InviteLink.clearPending) {
            TeamSetupView { isShowingInviteJoin = false }
                .environment(auth)
        }
        .task(id: "\(auth.state == .ready)/\(auth.access.isHeadCoach)/\(auth.team?.isOnTeamPlan == true)/\(auth.team != nil)") {
            // Wait a moment so it doesn't cover the app the instant it opens.
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, auth.state == .ready, !isPreviewingAsAthlete, !isShowingInviteJoin,
                  TeamPlanPaywall.shouldShow(auth: auth, lastShown: paywallLastShown) else { return }
            paywallLastShown = Date.now.timeIntervalSince1970
            isShowingPaywall = true
        }
        .sheet(isPresented: $isShowingPaywall) {
            TeamPlanPaywall()
                .environment(auth)
                .environment(subscription)
        }
        .alert("You're Already on a Team", isPresented: $isShowingAlreadyOnTeam) {
            Button("OK") { InviteLink.clearPending() }
        } message: {
            Text("You're on \(auth.team?.name ?? "a team") already. To use this invite, leave your team in Profile first, then open the link again.")
        }
        // The head coach's App Store subscription keeps the team's plan current.
        .task(id: "\(auth.uid ?? "")/\(auth.account?.teamID ?? "")/\(auth.access.isHeadCoach)") {
            subscription.teamID = auth.account?.teamID
            subscription.isHeadCoach = auth.access.isHeadCoach
            if subscription.isHeadCoach { await subscription.refresh() }
        }
        .task {
            auth.start()
            SampleData.seedIfNeeded(modelContext)
            if deviceAthlete == nil {
                // Not in an event group until a coach assigns one.
                modelContext.insert(Athlete(eventGroupID: "", isDeviceUser: true))
            }
            // Bring back any clocks, rests, and un-named times from before the app was closed.
            let sets = (try? modelContext.fetch(FetchDescriptor<WorkoutSet>())) ?? []
            let everyone = (try? modelContext.fetch(FetchDescriptor<Athlete>())) ?? []
            board.restore(sets: sets, athletes: everyone)

            // The launch screen already showed the logo, so only hold it long enough for the
            // name to fade in, then reveal the app.
            try? await Task.sleep(for: .seconds(0.35))
            withAnimation(.easeOut(duration: 0.25)) {
                isShowingSplash = false
            }
        }
    }

    /// Who's signed in and their team, to notice leaving one.
    private struct TeamIdentity: Equatable {
        let state: AuthModel.State
        let uid: String?
        let teamID: String?
    }

    /// Keeps this phone's data, sync, and tabs in step with who's signed in.
    /// Not `onChange`: when signing in changes several things in one frame, SwiftUI can skip the
    /// last change, which left sync off and the screens empty. This always gets the latest.
    private func followAccount() async {
        var last: (identity: TeamIdentity, key: String)?
        let changes = Observations {
            (identity: TeamIdentity(state: auth.state, uid: auth.uid, teamID: auth.account?.teamID), key: syncKey)
        }
        for await next in changes {
            let isNewKey = last?.key != next.key
            guard isNewKey || last?.identity != next.identity else { continue }
            last = next
            clearOldTeamIfNeeded()
            guard isNewKey else { continue }
            selectedTab = firstTab
            startOrStopSync()
        }
    }

    /// Clears the old team's data from this phone when someone leaves or is removed from it, or
    /// signs out of a team account. Sync stops first, so none of these deletions reach the team.
    /// The owner is saved, so if the app closes first, the next launch does it.
    private func clearOldTeamIfNeeded() {
        guard let owner = LocalTeamData.owner else { return }
        switch auth.state {
        // Still finding out who's signed in.
        case .loading, .failed: return
        case .signedOut, .needsAccount, .ready: break
        }
        guard owner.teamID != auth.account?.teamID else { return }
        clearLocalData(forgetDeviceAthlete: owner.uid != auth.uid)
    }

    /// Switches this phone to an empty database, so none of the team's data is left in use.
    /// Nothing is deleted while a screen could still be showing it; see `LocalStore`.
    private func clearLocalData(forgetDeviceAthlete: Bool) {
        TeamSync.shared.stop()
        chats.stop()
        if forgetDeviceAthlete || auth.account?.teamID == nil { chats.forgetReadState() }
        board.clearAll()
        LocalStore.shared.startOver(forgetDeviceAthlete: forgetDeviceAthlete)
        LocalTeamData.owner = nil
        linkDeviceAthlete()
    }

    /// Ties this phone's athlete to the signed-in account, so times they log are saved under
    /// their account ID, ready to sync to Firestore.
    /// A parent's phone stands in for their athlete instead, read-only.
    private func linkDeviceAthlete() {
        guard let uid = auth.uid, let account = auth.account else { return }
        // Read from the database in use, since `athletes` can be a moment behind a switch.
        let everyone = (try? LocalStore.shared.context.fetch(FetchDescriptor<Athlete>())) ?? []
        guard let deviceAthlete = everyone.first(where: \.isDeviceUser) else { return }
        let athleteID = account.role == .parent ? (auth.linkedAthleteID ?? "") : uid
        let name = account.role == .parent ? (auth.linkedAthleteName ?? "") : account.name
        if deviceAthlete.athleteID != athleteID {
            deviceAthlete.athleteID = athleteID
        }
        // Coaches used to be put in Short Sprints when the app was installed.
        if account.role == .coach, !SampleData.isDemo, !deviceAthlete.eventGroupID.isEmpty {
            deviceAthlete.eventGroupID = ""
        }
        if !name.isEmpty, deviceAthlete.name != name {
            deviceAthlete.name = name
        }
    }

    /// Whether the athlete's tabs are showing: an athlete, or a coach trying the athlete view.
    private var showsAthleteTabs: Bool {
        auth.account?.role == .athlete || (AthletePreview.isAvailable && showsAthletePreview)
    }

    /// The first tab this person has: Today for athletes, and for coaches the first their
    /// permissions show.
    private var firstTab: AppTab {
        if showsAthleteTabs || auth.account?.role == .parent { return .today }
        let access = auth.access
        if access.can(.timing) || access.can(.plan) || access.can(.results) { return .workout }
        return .chat
    }

    /// What team sync depends on: who's signed in, their team, what they can do there, and
    /// whether they're still waiting to be approved.
    private var syncKey: String {
        let access = auth.access
        return [
            auth.uid, auth.account?.teamID, auth.account?.role.rawValue,
            access.isHeadCoach ? "head" : "", access.permissions.map(\.rawValue).sorted().joined(separator: ","),
            auth.isPendingApproval ? "pending" : "", auth.member == nil ? "loading" : "",
            auth.linkedAthleteID, auth.team?.teamLevel.rawValue,
        ].map { $0 ?? "" }.joined(separator: "|")
    }

    /// Syncs with the team once someone signed in is on one; stops when they sign out.
    private func startOrStopSync() {
        guard let uid = auth.uid, let account = auth.account, let teamID = account.teamID, !auth.isPendingApproval else {
            TeamSync.shared.stop()
            chats.stop()
            return
        }
        // Until the team loads, a head coach looks like an assistant, and an assistant's phone drops
        // plans the team doesn't have. Wait, or sessions saved only on this phone would be lost.
        // The sync key changes once it loads, which runs this again.
        // An athlete waiting for approval isn't known to be waiting until their member document
        // loads, and must not get the team's plan from the phone's offline copy.
        if auth.member == nil || (account.role == .coach && auth.team == nil) {
            TeamSync.shared.stop()
            chats.stop()
            return
        }
        // Another team's data has to go before this one's arrives.
        clearOldTeamIfNeeded()
        LocalTeamData.owner = LocalTeamData.Owner(teamID: teamID, uid: uid)
        linkDeviceAthlete()
        let level = auth.team?.teamLevel ?? .highSchool
        if account.role == .parent {
            // A parent syncs their athlete's plan and times, and sends nothing up.
            guard let athleteID = auth.linkedAthleteID else {
                TeamSync.shared.stop()
                chats.stop()
                return
            }
            if let previous = syncedParentAthleteID, previous != athleteID {
                // Switched to a sibling: clear the other athlete's plan and times first.
                clearLocalData(forgetDeviceAthlete: false)
                LocalTeamData.owner = LocalTeamData.Owner(teamID: teamID, uid: uid)
            }
            syncedParentAthleteID = athleteID
            TeamSync.shared.start(teamID: teamID, uid: athleteID, access: .parent, context: LocalStore.shared.context)
            chats.start(teamID: teamID, uid: uid, access: .parent, level: level, linkedAthleteID: athleteID)
            return
        }
        TeamSync.shared.start(teamID: teamID, uid: uid, access: auth.access, context: LocalStore.shared.context)
        chats.start(teamID: teamID, uid: uid, access: auth.access, level: level)
    }

    /// The coach's tabs, limited to what the head coach lets them do.
    private var coachTabs: some View {
        let access = auth.access
        return TabView(selection: $selectedTab) {
            if access.can(.timing) || access.can(.plan) || access.can(.results) {
                Tab("Today", systemImage: "stopwatch.fill", value: AppTab.workout) {
                    CoachWorkoutView()
                }
            }
            if access.can(.plan) {
                Tab("Library", systemImage: "books.vertical.fill", value: AppTab.library) {
                    LibraryView()
                }
            }
            if access.can(.roster) || access.can(.plan) || access.can(.results) {
                Tab("Team", systemImage: "person.3.fill", value: AppTab.team) {
                    CoachTeamView()
                }
            }
            Tab("Chat", systemImage: "bubble.left.and.bubble.right.fill", value: AppTab.chat) {
                if auth.isOnTeamPlan {
                    ChatListView()
                } else {
                    PlanLockedView(title: "Chat", systemImage: "bubble.left.and.bubble.right", description: "Group chats, announcements, direct messages, photos, and videos come with the Team plan.")
                }
            }
            .badge(chats.unreadCount)
            Tab("Profile", systemImage: "person.crop.circle.fill", value: AppTab.profile) {
                CoachProfileView()
            }
        }
    }

    /// Shown over the athlete tabs while a coach is trying them out.
    private var athletePreviewBanner: some View {
        HStack {
            Label("Athlete View", systemImage: "eye")
                .font(.footnote.weight(.semibold))
            Spacer()
            Button("Back to Coach") { isPreviewingAsAthlete = false }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(.bar)
    }

    /// A parent's tabs: their athlete's plan, history, and analytics, read-only, plus the
    /// team's announcements and any chat the athlete added them to.
    private var parentTabs: some View {
        TabView(selection: $selectedTab) {
            Tab("Today", systemImage: "figure.run", value: AppTab.today) {
                DashboardView()
            }
            Tab("History", systemImage: "clock.arrow.circlepath", value: AppTab.history) {
                PastWorkoutsView()
            }
            Tab("Analytics", systemImage: "chart.xyaxis.line", value: AppTab.analytics) {
                if auth.isOnTeamPlan {
                    AnalyticsView()
                } else {
                    PlanLockedView(title: "Analytics", systemImage: "chart.xyaxis.line", description: "Progress at every distance, on-pace rates, and training bests come with the team's Team plan.")
                }
            }
            Tab("Chat", systemImage: "bubble.left.and.bubble.right.fill", value: AppTab.chat) {
                if auth.isOnTeamPlan {
                    ChatListView()
                } else {
                    PlanLockedView(title: "Chat", systemImage: "bubble.left.and.bubble.right", description: "Team announcements come with the team's Team plan.")
                }
            }
            .badge(chats.unreadCount)
            Tab("Profile", systemImage: "person.crop.circle.fill", value: AppTab.profile) {
                ParentProfileView()
            }
        }
        .environment(\.athleteProfile, athleteProfile)
        .environment(\.isViewOnly, true)
    }

    private var athleteTabs: some View {
        TabView(selection: $selectedTab) {
            Tab("Today", systemImage: "figure.run", value: AppTab.today) {
                DashboardView()
            }
            Tab("History", systemImage: "clock.arrow.circlepath", value: AppTab.history) {
                PastWorkoutsView()
            }
            Tab("Analytics", systemImage: "chart.xyaxis.line", value: AppTab.analytics) {
                if auth.isOnTeamPlan {
                    AnalyticsView()
                } else {
                    PlanLockedView(title: "Analytics", systemImage: "chart.xyaxis.line", description: "Progress at every distance, on-pace rates, training bests, and check-ins come with the Team plan.")
                }
            }
            Tab("Chat", systemImage: "bubble.left.and.bubble.right.fill", value: AppTab.chat) {
                if auth.isOnTeamPlan {
                    ChatListView()
                } else {
                    PlanLockedView(title: "Chat", systemImage: "bubble.left.and.bubble.right", description: "Group chats, announcements, direct messages, photos, and videos come with the Team plan.")
                }
            }
            .badge(chats.unreadCount)
            Tab("Profile", systemImage: "person.crop.circle.fill", value: AppTab.profile) {
                if let shownAthlete {
                    ProfileView(athlete: shownAthlete)
                }
            }
        }
        .environment(\.athleteProfile, athleteProfile)
    }
}

/// The logo, shown for a moment while the app opens.
/// Picks up where the system launch screen (`UILaunchScreen` in Info.plist) leaves off: the
/// logo in the same spot and size, so there's no jump, with the app's name fading in below.
private struct SplashView: View {
    @State private var isShowingName = false

    var body: some View {
        // Matches LaunchLogo: a 384px image at 3x, centered in the safe area.
        LogoMark(size: 128)
            .overlay(alignment: .bottom) {
                Text("TracKing")
                    .font(.action(34))
                    .foregroundStyle(Theme.blue)
                    .fixedSize()
                    .offset(y: 56)
                    .opacity(isShowingName ? 1 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemBackground))
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(.easeOut(duration: 0.25)) { isShowingName = true }
            }
    }
}

#Preview {
    ContentView()
        .modelContainer(SampleData.previewContainer)
}

/// A tab whose feature is part of the Team plan, on a Free team.
private struct PlanLockedView: View {
    let title: String
    let systemImage: String
    let description: String

    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label(title, systemImage: systemImage)
            } description: {
                Text(description)
            } actions: {
                TeamPlanPrompt(message: "Athletes never pay. The head coach upgrades the whole team.")
            }
            .navigationTitle(title)
        }
    }
}
