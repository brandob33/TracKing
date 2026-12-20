import SwiftUI
import StoreKit

/// The pop-up that sells TracKing Team to a head coach on Free: what they'd get, the two plans,
/// and the free trial. It shows on its own now and then (see `TeamPlanPaywall.shouldShow`) and
/// from any "See Plans" button. Athletes never see it.
struct TeamPlanPaywall: View {
    @Environment(AuthModel.self) private var auth
    @Environment(TeamSubscription.self) private var subscription
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID = TeamSubscription.yearlyID
    @State private var isTrialEligible = true
    @State private var isRedeeming = false

    /// How often it pops up on its own for a head coach on Free.
    static let interval: TimeInterval = 7 * 24 * 60 * 60
    static let lastShownKey = "paywall.lastShown"

    /// Whether to pop it up now: a head coach whose team is on Free, at most once a week.
    @MainActor
    static func shouldShow(auth: AuthModel, lastShown: Double) -> Bool {
        guard !SampleData.isDemo, auth.access.isHeadCoach, let team = auth.team, !team.isOnTeamPlan else { return false }
        return Date.now.timeIntervalSince1970 - lastShown > interval
    }

    private struct SellingPoint: Identifiable {
        let systemImage: String
        let title: String
        let detail: String
        var id: String { title }
    }

    private let points: [SellingPoint] = [
        SellingPoint(systemImage: "person.3.fill", title: "Your whole roster", detail: "No 5-athlete cap. Time every sprinter, hurdler, and walk-on."),
        SellingPoint(systemImage: "person.badge.key.fill", title: "Your whole staff", detail: "Assistant coaches time their own groups on their own phones. Every time lands in one place."),
        SellingPoint(systemImage: "doc.text.magnifyingglass", title: "Upload the plan you already write", detail: "Drop in your PDF. TracKing builds the warm-ups, timed reps, and cool-downs for you."),
        SellingPoint(systemImage: "chart.xyaxis.line", title: "Analytics for you and your athletes", detail: "You see progress, on-pace rates, and bests for everyone, plus flags for who's sore or feeling off. Every athlete gets their own analytics too, so they see themselves getting faster."),
        SellingPoint(systemImage: "bubble.left.and.bubble.right.fill", title: "Team chat, built safe for minors", detail: "Announcements, group chats, photos, and video, with youth safety rules built in."),
        SellingPoint(systemImage: "figure.and.child.holdinghands", title: "Parents in the loop", detail: "View-only parent accounts see workouts and times, so you field fewer \"how was practice?\" texts."),
    ]

    private var selectedProduct: Product? {
        subscription.products.first { $0.id == selectedID } ?? subscription.products.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    hero
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(points) { point in
                            pointRow(point)
                        }
                    }
                    priceLock
                    plans
                    if let message = subscription.errorMessage {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    legal
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .background(Theme.screen.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { callToAction }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not Now") { dismiss() }
                }
            }
            .offerCodeRedemption(isPresented: $isRedeeming) { _ in
                Task { await subscription.refresh() }
            }
            .task {
                await subscription.loadProducts()
                if let product = subscription.products.first(where: { $0.id == TeamSubscription.yearlyID }) ?? subscription.products.first {
                    isTrialEligible = await product.subscription?.isEligibleForIntroOffer ?? false
                }
            }
            .onChange(of: auth.team?.isOnTeamPlan) { _, isOn in
                if isOn == true { dismiss() }
            }
        }
    }

    // MARK: Parts

    private var hero: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "crown.fill")
                    .foregroundStyle(Theme.gold)
                Text("TRACKING TEAM")
                    .font(.footnote.weight(.heavy))
                    .tracking(1.2)
                    .foregroundStyle(Theme.goldText)
            }
            Text("Run your whole program from one app.")
                .font(.largeTitle.weight(.heavy))
                .fixedSize(horizontal: false, vertical: true)
            Text("The stopwatch is free. TracKing Team is everything around it, for one price for your whole team. Athletes and parents never pay.")
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 8)
    }

    private func pointRow(_ point: SellingPoint) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: point.systemImage)
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Theme.blue.gradient, in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(point.title)
                    .font(.headline)
                Text(point.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var priceLock: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.fill")
                .foregroundStyle(Theme.goldText)
            VStack(alignment: .leading, spacing: 3) {
                Text("Founding price, locked in")
                    .font(.headline)
                Text("Subscribe in TracKing's first year and keep this price for as long as you stay subscribed, even when it goes up.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.gold.opacity(0.14), in: .rect(cornerRadius: Theme.cardRadius))
    }

    @ViewBuilder
    private var plans: some View {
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
            VStack(spacing: 10) {
                ForEach(subscription.products) { product in
                    planCard(product)
                }
            }
        }
    }

    private func planCard(_ product: Product) -> some View {
        let isYearly = product.id == TeamSubscription.yearlyID
        let isSelected = product.id == selectedProduct?.id
        return Button {
            selectedID = product.id
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? Theme.blue : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isYearly ? "Yearly" : "Monthly")
                        .font(.headline)
                    Text(isYearly ? perMonthText(product) : "Cancel anytime")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    if isYearly, let savings = yearlySavings {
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

    private var callToAction: some View {
        VStack(spacing: 8) {
            Button {
                guard let product = selectedProduct else { return }
                Task { await subscription.purchase(product) }
            } label: {
                Group {
                    if subscription.isPurchasing {
                        ProgressView().tint(.white)
                    } else {
                        Text(ctaTitle)
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.blue)
            .buttonBorderShape(.roundedRectangle(radius: Theme.buttonRadius))
            .disabled(selectedProduct == nil || subscription.isPurchasing)

            Text(ctaFootnote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(.bar)
    }

    private var legal: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Button("Restore Purchases") { Task { await subscription.restore() } }
                Button("Redeem Code") { isRedeeming = true }
            }
            .font(.footnote.weight(.semibold))
            .disabled(subscription.isPurchasing)
            Text("Payment is charged to your Apple account. The subscription renews automatically at the same price unless you cancel at least 24 hours before the end of the period. Manage or cancel anytime in your Apple account settings.")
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

    // MARK: Prices

    private var trialText: String? {
        guard isTrialEligible, let offer = selectedProduct?.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        let period = offer.period
        switch period.unit {
        case .day: return "\(period.value)-Day"
        case .week: return "\(period.value * 7)-Day"
        case .month: return period.value == 1 ? "1-Month" : "\(period.value)-Month"
        case .year: return "1-Year"
        @unknown default: return nil
        }
    }

    private var ctaTitle: String {
        if let trialText { return "Start \(trialText) Free Trial" }
        return "Subscribe"
    }

    private var ctaFootnote: String {
        guard let product = selectedProduct else { return "One subscription covers the whole team." }
        let price = product.id == TeamSubscription.yearlyID ? "\(product.displayPrice) a year" : "\(product.displayPrice) a month"
        if trialText != nil { return "Free for the trial, then \(price). Cancel anytime before it ends and you won't be charged." }
        return "\(price) for the whole team. Cancel anytime."
    }

    private func perMonthText(_ product: Product) -> String {
        let perMonth = product.price / 12
        return "Just \(perMonth.formatted(product.priceFormatStyle)) a month"
    }

    /// How much cheaper a year is than 12 months, e.g. 31.
    private var yearlySavings: Int? {
        guard let yearly = subscription.products.first(where: { $0.id == TeamSubscription.yearlyID }),
              let monthly = subscription.products.first(where: { $0.id == TeamSubscription.monthlyID }) else { return nil }
        let full = monthly.price * 12
        guard full > 0 else { return nil }
        let saved = NSDecimalNumber(decimal: (full - yearly.price) / full * 100).doubleValue
        return saved >= 5 ? Int(saved.rounded()) : nil
    }
}

#Preview {
    TeamPlanPaywall()
        .environment(AuthModel())
        .environment(TeamSubscription())
}
