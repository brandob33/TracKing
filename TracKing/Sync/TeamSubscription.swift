import Foundation
import Observation
import StoreKit
import FirebaseCore
import FirebaseFunctions

/// The Team plan through the App Store (StoreKit 2). The head coach subscribes; the whole team
/// gets unlimited athletes, assistant coaches, and team chat. Apple's signed receipt goes to the
/// `verifyTeamSubscription` Cloud Function, which checks Apple's signature and sets the plan on
/// the team, so the team's phones (and the security rules) see it. Modeled on CommunicAI's
/// SubscriptionManager.
@MainActor
@Observable
final class TeamSubscription {
    /// Must match App Store Connect, TracKing.storekit, and TEAM_PRODUCT_IDS in functions/index.js.
    static let monthlyID = "BurnsDev.TracKing.team.monthly"
    static let yearlyID = "BurnsDev.TracKing.team.yearly"

    /// Yearly first, the better deal.
    private(set) var products: [Product] = []
    private(set) var didLoadProducts = false
    /// This Apple ID has an active Team subscription.
    private(set) var hasActiveSubscription = false
    private(set) var isPurchasing = false
    /// Why the last purchase or check didn't go through, to show the coach.
    var errorMessage: String?

    /// The team the head coach is buying for, set by the app once their team loads.
    @ObservationIgnored var teamID: String?
    @ObservationIgnored var isHeadCoach = false
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    private var functions: Functions { Functions.functions() }

    init() {
        updatesTask = Task.detached { [weak self] in
            // Renewals, and purchases finished on another device or after Ask to Buy.
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                    await self?.refresh()
                }
            }
        }
    }

    func loadProducts() async {
        guard !didLoadProducts || products.isEmpty else { return }
        do {
            products = try await Product.products(for: [Self.monthlyID, Self.yearlyID])
                .sorted { $0.id == Self.yearlyID && $1.id != Self.yearlyID }
        } catch {
            errorMessage = "Couldn't load the plans from the App Store. Check your connection."
        }
        didLoadProducts = true
    }

    func purchase(_ product: Product) async {
        errorMessage = nil
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                if case .verified(let transaction) = verification {
                    await transaction.finish()
                    await send(verification.jwsRepresentation)
                    hasActiveSubscription = true
                }
            case .pending:
                errorMessage = "The purchase is waiting for approval."
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Restore Purchases: on a new phone, or after reinstalling.
    func restore() async {
        errorMessage = nil
        try? await AppStore.sync()
        await refresh()
        if !hasActiveSubscription {
            errorMessage = "No Team subscription found for this Apple ID."
        }
    }

    /// Finds this Apple ID's current Team subscription and, for the head coach, re-sends it to
    /// the server so the team's plan stays current.
    func refresh() async {
        var latest: VerificationResult<Transaction>?
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productType == .autoRenewable,
               transaction.revocationDate == nil,
               [Self.monthlyID, Self.yearlyID].contains(transaction.productID) {
                latest = result
            }
        }
        hasActiveSubscription = latest != nil
        if let latest {
            await send(latest.jwsRepresentation)
        }
    }

    /// Asks the server to check Apple's signature and put the plan on the team.
    private func send(_ signedTransaction: String) async {
        guard isHeadCoach, let teamID, FirebaseApp.app() != nil else { return }
        do {
            _ = try await functions.httpsCallable("verifyTeamSubscription")
                .call(["signedTransaction": signedTransaction, "teamID": teamID])
        } catch let error as NSError where error.domain == FunctionsErrorDomain {
            switch FunctionsErrorCode(rawValue: error.code) {
            case .alreadyExists:
                errorMessage = "This Apple ID's subscription already pays for another team."
            case .failedPrecondition:
                // Xcode's StoreKit testing signs purchases on the Mac, which the server can't trust.
                errorMessage = "This purchase can't be checked. Use TestFlight or a sandbox account to test the Team plan."
            default:
                errorMessage = "Couldn't confirm the purchase with TracKing. Try Restore Purchases in a minute."
            }
        } catch {
            errorMessage = "Couldn't confirm the purchase with TracKing. Try Restore Purchases in a minute."
        }
    }
}
