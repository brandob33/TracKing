import SwiftUI
import StoreKit

/// The Free and Team plans, what the team is on now, and, for the head coach, buying or
/// managing the Team plan. Athletes never pay.
struct TeamPlanView: View {
    @Environment(AuthModel.self) private var auth
    @Environment(TeamSubscription.self) private var subscription
    @Environment(\.dismiss) private var dismiss
    @State private var isManaging = false
    @State private var isRedeeming = false
    @State private var isShowingPitch = false

    private var isHeadCoach: Bool { auth.access.isHeadCoach }

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("TracKing Team")
                            .font(.title2.weight(.bold))
                        Text(statusText)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                Section("Team plan adds") {
                    feature("person.3.fill", "Unlimited athletes", "Free teams have up to \(Team.freeAthleteLimit).")
                    feature("person.badge.key.fill", "Assistant coaches", "Invite coaches and choose what each can do.")
                    feature("bubble.left.and.bubble.right.fill", "Team chat", "Group chats, announcements, coach chats, photos, and videos, with youth safety built in.")
                    feature("figure.and.child.holdinghands", "Parent accounts", "Parents follow their athlete's workouts, times, and analytics. View only.")
                    feature("chart.xyaxis.line", "Analytics for you and your athletes", "Progress, on-pace rates, bests, and check-in flags for you. Every athlete gets their own analytics too.")
                    feature("doc.text.magnifyingglass", "AI plan uploads", "Upload the PDF you already write.")
                }

                Section("Every team gets") {
                    feature("stopwatch", "Track Board and Focus timing", nil)
                    feature("list.bullet.clipboard", "Workout log, results, and the athlete view", nil)
                    feature("calendar", "Weekly plans, Library, and Schedule Again", nil)
                }

                if auth.team?.isOnTeamPlan == true {
                    if isHeadCoach && subscription.hasActiveSubscription {
                        Section {
                            Button("Manage Subscription", systemImage: "creditcard") { isManaging = true }
                        } footer: {
                            Text("Change plans or cancel in your Apple account. Canceling keeps the Team plan until the end of the period you paid for.")
                        }
                    }
                } else if isHeadCoach {
                    Section {
                        Button("See Everything You Get", systemImage: "crown.fill") { isShowingPitch = true }
                            .fontWeight(.semibold)
                    }
                    purchaseSection
                } else {
                    Section {
                        Label("Your head coach can upgrade the team in Profile > TracKing Team. Athletes never pay.", systemImage: "info.circle")
                            .foregroundStyle(.secondary)
                    }
                }

                if let message = subscription.errorMessage {
                    Section {
                        Text(message).foregroundStyle(.red)
                    }
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Plans")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .manageSubscriptionsSheet(isPresented: $isManaging)
            .sheet(isPresented: $isShowingPitch) { TeamPlanPaywall() }
            // Founding-team prices and free codes for coaches are App Store offer codes. A
            // redeemed code arrives as a normal purchase (TeamSubscription's Transaction.updates).
            .offerCodeRedemption(isPresented: $isRedeeming) { _ in
                Task { await subscription.refresh() }
            }
            .task { await subscription.loadProducts() }
        }
    }

    private var statusText: String {
        guard let team = auth.team else { return "Join or create a team first." }
        if team.isOnTeamPlan, let end = team.planExpiresAt {
            return "Your team is on the Team plan, through \(end.formatted(date: .abbreviated, time: .omitted))."
        }
        let athletes = team.athleteCount ?? 0
        return "Your team is on Free: \(athletes) of \(Team.freeAthleteLimit) athletes."
    }

    @ViewBuilder
    private var purchaseSection: some View {
        Section {
            if subscription.products.isEmpty {
                if subscription.didLoadProducts {
                    Button("Try Again", systemImage: "arrow.clockwise") {
                        Task { await subscription.loadProducts() }
                    }
                } else {
                    ProgressView()
                }
            }
            ForEach(subscription.products) { product in
                Button {
                    Task { await subscription.purchase(product) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(product.id == TeamSubscription.yearlyID ? "Yearly" : "Monthly")
                                .font(.headline)
                            Text(product.id == TeamSubscription.yearlyID
                                 ? "\(product.displayPrice) a year"
                                 : "\(product.displayPrice) a month")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if product.id == TeamSubscription.yearlyID {
                            Text("Best value")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Theme.goldText.opacity(0.15), in: .capsule)
                                .foregroundStyle(Theme.goldText)
                        }
                    }
                }
                .disabled(subscription.isPurchasing)
            }
            Button("Restore Purchases") {
                Task { await subscription.restore() }
            }
            .disabled(subscription.isPurchasing)
            Button("Redeem Offer Code") { isRedeeming = true }
                .disabled(subscription.isPurchasing)
        } header: {
            Text("Upgrade")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("New teams get the first 30 days free. Teams that subscribe in TracKing's first year keep their price for as long as they stay subscribed.")
                Text("Payment is charged to your Apple account. The subscription renews automatically at the same price unless you cancel at least 24 hours before the end of the period. Manage or cancel anytime in your Apple account settings. Athletes never pay.")
                HStack(spacing: 12) {
                    Link("Terms of Use", destination: LegalLinks.termsOfUse)
                    Link("Privacy Policy", destination: LegalLinks.privacyPolicy)
                    Link("Apple EULA", destination: LegalLinks.appleEULA)
                }
            }
        }
    }

    private func feature(_ systemImage: String, _ title: String, _ detail: String?) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(Theme.blue)
        }
    }
}

/// A short "this is part of the Team plan" note with a button to see the plans.
struct TeamPlanPrompt: View {
    let message: String
    @Environment(AuthModel.self) private var auth
    @State private var isShowingPlans = false

    var body: some View {
        VStack(spacing: 12) {
            Label(message, systemImage: "star.circle.fill")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("See Plans") { isShowingPlans = true }
                .buttonStyle(.borderedProminent)
        }
        .padding()
        .sheet(isPresented: $isShowingPlans) {
            // A head coach on Free gets the full pitch; everyone else sees the plans.
            if auth.access.isHeadCoach && auth.team?.isOnTeamPlan != true {
                TeamPlanPaywall()
            } else {
                TeamPlanView()
            }
        }
    }
}

#Preview {
    TeamPlanView()
        .environment(AuthModel())
        .environment(TeamSubscription())
}
