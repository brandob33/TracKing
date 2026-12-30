import SwiftUI

/// The coach's Profile tab: their account, the team and its join code, timing settings, and sign out.
struct CoachProfileView: View {
    @Environment(AuthModel.self) private var auth
    @Environment(TrackBoardModel.self) private var board
    @AppStorage(TimingSettings.restSoundsKey) private var restSounds = true
    @AppStorage(TimingSettings.volumeButtonsKey) private var volumeButtons = false

    @State private var name = ""
    @State private var isCreatingTeam = false
    @State private var isShowingPlans = false
    @State private var nameError: String?

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "Team plan" or "Free · 3 of 5 athletes".
    private var planSummary: String {
        guard let team = auth.team else { return "" }
        if auth.isOnTeamPlan { return "Team plan · everything unlocked" }
        return "Free · \(team.athleteCount ?? 0) of \(Team.freeAthleteLimit) athletes"
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    HStack(spacing: 16) {
                        Text(initials)
                            .font(.screenTitle)
                            .foregroundStyle(.white)
                            .frame(width: 64, height: 64)
                            .background(Theme.blue, in: .circle)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(auth.account?.name ?? "Coach")
                                .font(.title3.bold())
                            Text(auth.team.map { "\(auth.access.isHeadCoach ? "Head Coach" : "Coach") · \($0.name)" } ?? "Coach")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    TextField("Name", text: $name)
                        .textContentType(.name)
                        .onSubmit(saveName)
                    SignInDetailsRows()
                } header: {
                    Text("Account")
                } footer: {
                    if let nameError {
                        Text(nameError).foregroundStyle(.red)
                    }
                }

                Section {
                    if let team = auth.team {
                        LabeledContent("Team", value: team.name)
                        JoinCodeRow(title: "Join Code", code: team.joinCode)
                        ShareLink(
                            "Share Invite Link",
                            item: InviteLink.teamShareText(teamName: team.name, code: team.joinCode, expiresAt: team.joinCodeExpiresAt)
                        )
                        .disabled(team.isJoinCodeExpired)
                        NavigationLink {
                            CoachStaffView()
                        } label: {
                            Label("Coaches", systemImage: "person.2.badge.gearshape")
                        }
                        if auth.access.isHeadCoach {
                            NavigationLink {
                                AthleteJoiningView()
                            } label: {
                                Label("Team Level & Joining", systemImage: "person.badge.key")
                            }
                        }
                    } else {
                        Button("Create a Team", systemImage: "person.3.fill") {
                            isCreatingTeam = true
                        }
                    }
                } header: {
                    Text("Team")
                } footer: {
                    if let team = auth.team {
                        Text(team.isJoinCodeExpired
                            ? "This code has expired. Make a new one in Team Level & Joining."
                            : "Athletes enter this code when they set up their account.")
                    }
                }

                Section {
                    Toggle("Rest Beeps", systemImage: "speaker.wave.2", isOn: $restSounds)
                    Toggle("Volume Buttons Tap Finish", systemImage: "hand.tap", isOn: $volumeButtons)
                } header: {
                    Text("Timing")
                } footer: {
                    Text("Rest beeps play with 10 seconds left and when rest is over. Volume buttons are a test feature: they hold the phone's volume while the Workout tab is open.")
                }

                AppearanceSection()

                if auth.team != nil {
                    Section {
                        Button {
                            isShowingPlans = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "crown.fill")
                                    .font(.title3)
                                    .foregroundStyle(Theme.midnight)
                                    .frame(width: 40, height: 40)
                                    .background(Theme.gold, in: .rect(cornerRadius: 10))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("TracKing Team")
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(planSummary)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if !auth.isOnTeamPlan && auth.access.isHeadCoach {
                                    Text("Upgrade")
                                        .font(.caption.weight(.heavy))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Theme.blue, in: .capsule)
                                        .foregroundStyle(.white)
                                }
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4)
                        }
                    } header: {
                        Text(auth.isOnTeamPlan ? "Your Plan" : "Upgrade Your Team")
                    } footer: {
                        Text("Unlimited athletes, assistant coaches, team chat, analytics, and AI plan uploads. Athletes never pay.")
                    }
                }

                LegalSupportSection()

                Section {
                    Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        auth.signOut()
                    }
                    DeleteAccountButton()
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Profile")
            .sheet(isPresented: $isShowingPlans) {
                TeamPlanView()
            }
            .sheet(isPresented: $isCreatingTeam) {
                TeamSetupView { isCreatingTeam = false }
            }
            .onAppear { name = auth.account?.name ?? "" }
            .onChange(of: volumeButtons) { board.volumeButtonSettingChanged() }
        }
    }

    private var initials: String {
        let letters = (auth.account?.name ?? "")
            .split(separator: " ")
            .prefix(2)
            .compactMap(\.first)
            .map(String.init)
            .joined()
            .uppercased()
        return letters.isEmpty ? "C" : letters
    }

    private func saveName() {
        guard !trimmedName.isEmpty, trimmedName != auth.account?.name else { return }
        nameError = nil
        Task {
            do {
                try await auth.updateName(trimmedName)
            } catch {
                nameError = error.localizedDescription
            }
        }
    }
}

/// The team's join code. Tapping it copies the code, with a moment of "Copied" to confirm.
struct JoinCodeRow: View {
    let title: String
    let code: String

    @State private var didCopy = false

    var body: some View {
        Button {
            UIPasteboard.general.string = code
            Haptics.success()
            didCopy = true
        } label: {
            LabeledContent(title) {
                HStack(spacing: 8) {
                    Text(code)
                        .font(.system(.body, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.primary)
                    Label(didCopy ? "Copied" : "Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(didCopy ? Theme.go : Theme.blue)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
        }
        .tint(.primary)
        .accessibilityLabel("\(title), \(code.map(String.init).joined(separator: " "))")
        .accessibilityHint("Copies the code")
        .task(id: didCopy) {
            guard didCopy else { return }
            try? await Task.sleep(for: .seconds(2))
            didCopy = false
        }
    }
}

#Preview {
    CoachProfileView()
        .environment(AuthModel())
        .environment(TrackBoardModel())
}
