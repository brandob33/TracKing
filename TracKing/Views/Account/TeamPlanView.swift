import SwiftUI
import StoreKit

/// The Free and Team plans side by side, what the team is on now, and, for the head coach,
/// buying or managing the Team plan. Athletes never pay.
struct TeamPlanView: View {
    @Environment(AuthModel.self) private var auth
    @Environment(TeamSubscription.self) private var subscription
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID = TeamSubscription.yearlyID
    @State private var isTrialEligible = true
    @State private var isManaging = false
    @State private var isRedeeming = false

    private var isHeadCoach: Bool { auth.access.isHeadCoach }
    private var isOnTeamPlan: Bool { auth.team?.isOnTeamPlan == true }
    /// The head coach can buy: they're on a team that's on Free.
    private var canUpgrade: Bool { isHeadCoach && auth.team != nil && !isOnTeamPlan }

    private var selectedProduct: Product? {
        subscription.products.first { $0.id == selectedID } ?? subscription.products.first
    }

    /// One row of the Free vs Team comparison.
    private struct Comparison: Identifiable {
        let systemImage: String
        let title: String
        let free: String?
        let team: String?
        var id: String { title }
    }

    private let comparisons: [Comparison] = [
        Comparison(systemImage: "person.3.fill", title: "Athletes", free: "\(Team.freeAthleteLimit)", team: "Unlimited"),
        Comparison(systemImage: "stopwatch.fill", title: "Track Board and Focus timing", free: "check", team: "check"),
        Comparison(systemImage: "list.bullet.clipboard.fill", title: "Workout log and results", free: "check", team: "check"),
        Comparison(systemImage: "calendar", title: "Weekly plans and Library", free: "check", team: "check"),
        Comparison(systemImage: "person.badge.key.fill", title: "Assistant coaches", free: nil, team: "check"),
        Comparison(systemImage: "bubble.left.and.bubble.right.fill", title: "Team chat", free: nil, team: "check"),
        Comparison(systemImage: "figure.and.child.holdinghands", title: "Parent accounts", free: nil, team: "check"),
        Comparison(systemImage: "chart.xyaxis.line", title: "Analytics for coaches and athletes", free: nil, team: "check"),
        Comparison(systemImage: "doc.text.magnifyingglass", title: "AI plan uploads", free: nil, team: "check"),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    statusCard
                    comparisonCard
                    if canUpgrade {
                        plans
                        upgradeLinks
                    } else if isOnTeamPlan, isHeadCoach, subscription.hasActiveSubscription {
                        manageCard
                    } else if auth.team != nil, !isOnTeamPlan {
                        Label("Your head coach can upgrade the team in Profile. Athletes and parents never pay.", systemImage: "info.circle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if let message = subscription.errorMessage {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if canUpgrade { legal }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .background(Theme.screen.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                if canUpgrade { callToAction }
            }
            .navigationTitle("Plans")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .manageSubscriptionsSheet(isPresented: $isManaging)
            // Founding-team prices and free codes for coaches are App Store offer codes. A
            // redeemed code arrives as a normal purchase (TeamSubscription's Transaction.updates).
            .offerCodeRedemption(isPresented: $isRedeeming) { _ in
                Task { await subscription.refresh() }
            }
            .task {
                await subscription.loadProducts()
                if let product = subscription.products.first(where: { $0.id == TeamSubscription.yearlyID }) ?? subscription.products.first {
                    isTrialEligible = await product.subscription?.isEligibleForIntroOffer ?? false
                }
            }
            .animation(.default, value: isOnTeamPlan)
        }
    }

    // MARK: Parts

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "crown.fill")
                    .foregroundStyle(Theme.gold)
                Text("TRACKING TEAM")
                    .font(.footnote.weight(.heavy))
                    .tracking(1.2)
                    .foregroundStyle(Theme.goldText)
            }
            if let team = auth.team {
                if team.isOnTeamPlan {
                    Label("Your team is on the Team plan", systemImage: "checkmark.seal.fill")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Theme.go)
                    if let end = team.planExpiresAt {
                        Text("Everything is unlocked through \(end.formatted(date: .abbreviated, time: .omitted)).")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    let athletes = team.athleteCount ?? 0
                    Text("Your team is on Free")
                        .font(.title3.weight(.bold))
                    ProgressView(value: Double(min(athletes, Team.freeAthleteLimit)), total: Double(Team.freeAthleteLimit))
                        .tint(athletes >= Team.freeAthleteLimit ? Theme.rest : Theme.blue)
                    Text("\(athletes) of \(Team.freeAthleteLimit) athletes. Upgrade for your whole roster, your staff, and everything below.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Join or create a team first.")
                    .font(.title3.weight(.bold))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius))
    }

    private var comparisonCard: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Compare plans")
                    .font(.headline)
                Spacer()
                Text("Free")
                    .frame(width: 64)
                Text("Team")
                    .frame(width: 72)
                    .foregroundStyle(Theme.blue)
            }
            .font(.footnote.weight(.bold))
            .padding(.vertical, 12)
            ForEach(comparisons) { row in
                Divider()
                HStack(spacing: 10) {
                    Image(systemName: row.systemImage)
                        .foregroundStyle(Theme.blue)
                        .frame(width: 24)
                    Text(row.title)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    mark(row.free, isTeam: false)
                        .frame(width: 64)
                    mark(row.team, isTeam: true)
                        .frame(width: 72)
                }
                .padding(.vertical, 10)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.title): Free, \(spoken(row.free)). Team, \(spoken(row.team)).")
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius))
    }

    @ViewBuilder
    private func mark(_ value: String?, isTeam: Bool) -> some View {
        switch value {
        case "check"?:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(isTeam ? Theme.blue : Color.secondary)
        case let text?:
            Text(text)
                .font(.footnote.weight(.bold))
                .foregroundStyle(isTeam ? Theme.blue : Color.secondary)
        case nil:
            Image(systemName: "minus")
                .foregroundStyle(.tertiary)
        }
    }

    private func spoken(_ value: String?) -> String {
        switch value {
        case "check"?: "included"
        case let text?: text
        case nil: "not included"
        }
    }

    @ViewBuilder
    private var plans: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose a plan")
                .font(.headline)
            if subscription.products.isEmpty {
                HStack {
                    Spacer()
                    if subscription.didLoadProducts {
                        Button("Try Again", systemImage: "arrow.clockwise") {
                            Task { await subscription.loadProducts() }
                        }
                    } else {
                        ProgressView()
                    }
                    Spacer()
                }
                .padding(.vertical, 12)
            } else {
                ForEach(subscription.products) { product in
                    PlanOptionCard(product: product, isSelected: product.id == selectedProduct?.id, savings: subscription.yearlySavings) {
                        selectedID = product.id
                    }
                }
            }
            Label("Subscribe in TracKing's first year and keep your price for as long as you stay subscribed.", systemImage: "lock.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var upgradeLinks: some View {
        HStack(spacing: 16) {
            Button("Restore Purchases") { Task { await subscription.restore() } }
            Button("Redeem Code") { isRedeeming = true }
        }
        .font(.footnote.weight(.semibold))
        .disabled(subscription.isPurchasing)
    }

    private var manageCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Manage Subscription", systemImage: "creditcard") { isManaging = true }
                .font(.headline)
            Text("Change plans or cancel in your Apple account. Canceling keeps the Team plan until the end of the period you paid for.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius))
    }

    private var callToAction: some View {
        let trial = TeamSubscription.trialLabel(for: selectedProduct, isEligible: isTrialEligible)
        return VStack(spacing: 8) {
            Button {
                guard let product = selectedProduct else { return }
                Task { await subscription.purchase(product) }
            } label: {
                Group {
                    if subscription.isPurchasing {
                        ProgressView().tint(.white)
                    } else {
                        Text(trial.map { "Start \($0) Free Trial" } ?? "Upgrade My Team")
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.blue)
            .buttonBorderShape(.roundedRectangle(radius: Theme.buttonRadius))
            .disabled(selectedProduct == nil || subscription.isPurchasing)

            Text(ctaFootnote(hasTrial: trial != nil))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(.bar)
    }

    private func ctaFootnote(hasTrial: Bool) -> String {
        guard let product = selectedProduct else { return "One subscription covers the whole team." }
        let price = product.id == TeamSubscription.yearlyID ? "\(product.displayPrice) a year" : "\(product.displayPrice) a month"
        if hasTrial { return "Free for the trial, then \(price). Cancel anytime before it ends and you won't be charged." }
        return "\(price) for the whole team. Cancel anytime."
    }

    private var legal: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Payment is charged to your Apple account. The subscription renews automatically at the same price unless you cancel at least 24 hours before the end of the period. Manage or cancel anytime in your Apple account settings. Athletes never pay.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Link("Terms of Use", destination: LegalLinks.termsOfUse)
                Link("Privacy Policy", destination: LegalLinks.privacyPolicy)
                Link("Apple EULA", destination: LegalLinks.appleEULA)
            }
            .font(.caption2)
        }
    }
}

/// One Team plan to pick, Yearly or Monthly, with its price and the yearly savings.
struct PlanOptionCard: View {
    let product: Product
    let isSelected: Bool
    let savings: Int?
    let action: () -> Void

    private var isYearly: Bool { product.id == TeamSubscription.yearlyID }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? Theme.blue : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isYearly ? "Yearly" : "Monthly")
                        .font(.headline)
                    Text(isYearly ? "Just \((product.price / 12).formatted(product.priceFormatStyle)) a month" : "Cancel anytime")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    if isYearly, let savings {
                        Text("Save \(savings)%")
                            .font(.caption.weight(.heavy))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Theme.gold, in: .capsule)
                            .foregroundStyle(Theme.midnight)
                    }
                    Text(isYearly ? "\(product.displayPrice)/yr" : "\(product.displayPrice)/mo")
                        .font(.headline.monospacedDigit())
                }
            }
            .padding(16)
            .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.cardRadius)
                    .strokeBorder(isSelected ? Theme.blue : Theme.hairline, lineWidth: isSelected ? 2 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
