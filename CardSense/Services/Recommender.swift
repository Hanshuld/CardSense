import Foundation

/// A plain snapshot of one owned card plus its usage, so the recommender stays pure and testable.
struct WalletCardContext: Identifiable, Hashable {
    let userCardID: UUID
    let product: CardProduct
    let nickname: String?
    let last4: String?
    let activatedRotationIDs: Set<String>
    /// rotation id → amount spent during that rotation
    let rotatingSpend: [String: Double]
    /// credit id → amount used in the credit's current period
    let creditUsed: [String: Double]
    /// Credits that need enrolling (or linking) first and haven't been set up yet. They can't be used.
    var pendingSetupCreditIDs: Set<String> = []

    var id: UUID { userCardID }
    var displayName: String { nickname?.isEmpty == false ? nickname! : product.name }
}

struct PurchaseContext {
    let category: RewardCategory
    let merchantName: String?
    let date: Date
}

struct CreditOffer: Hashable {
    let credit: Credit
    let remaining: Double
    let resetsOn: Date?
}

struct Recommendation: Identifiable, Hashable {
    let card: WalletCardContext
    let multiplier: Double
    /// Estimated value back, in cents per dollar spent.
    let centsPerDollar: Double
    let credit: CreditOffer?
    let reasons: [String]
    /// Things the user could do to earn more with this card (e.g. activate a bonus).
    let hints: [String]

    var id: UUID { card.userCardID }
    var shortReason: String { reasons.first ?? "Best value here" }
}

enum Recommender {
    static func rank(cards: [WalletCardContext], purchase: PurchaseContext, calendar: Calendar = .current) -> [Recommendation] {
        cards.map { evaluate($0, purchase: purchase, calendar: calendar) }
            .sorted { a, b in
                // 1. An unused credit that applies here beats everything.
                let ac = a.credit?.remaining ?? 0, bc = b.credit?.remaining ?? 0
                if (ac > 0) != (bc > 0) { return ac > 0 }
                if ac > 0, bc > 0, ac != bc { return ac > bc }
                // 2. Then the highest value back per dollar.
                if a.centsPerDollar != b.centsPerDollar { return a.centsPerDollar > b.centsPerDollar }
                return a.card.displayName < b.card.displayName
            }
    }

    static func evaluate(_ card: WalletCardContext, purchase: PurchaseContext, calendar: Calendar = .current) -> Recommendation {
        let p = card.product
        var reasons: [String] = []
        var hints: [String] = []

        // Base category rate, falling back to the card's "everything else" rate.
        let categoryRate = p.earnRates.filter { $0.category == purchase.category }.max { $0.multiplier < $1.multiplier }
        let otherRate = p.earnRates.first { $0.category == .other }
        var multiplier = categoryRate?.multiplier ?? otherRate?.multiplier ?? 1
        var why = categoryRate.map { "\(fmt($0.multiplier))x on \(purchase.category.label.lowercased())" }
            ?? "\(fmt(multiplier))x on everything"

        // Merchant-specific rates (e.g. Costco, Apple Pay partners).
        for rate in p.merchantRates ?? [] where MerchantName.matches(purchase.merchantName, any: rate.merchants) {
            if rate.multiplier > multiplier {
                multiplier = rate.multiplier
                why = "\(fmt(rate.multiplier))x at \(purchase.merchantName ?? "this merchant")"
            }
        }

        // Rotating quarterly bonuses: must be in date range, activated, and under the cap.
        for bonus in p.rotating ?? [] where PeriodMath.isActive(bonus, on: purchase.date, calendar: calendar) {
            let applies = bonus.categories.contains(purchase.category) || MerchantName.matches(purchase.merchantName, any: bonus.merchants)
            guard applies, bonus.multiplier > multiplier else { continue }
            if bonus.activationRequired && !card.activatedRotationIDs.contains(bonus.id) {
                hints.append("Activate this quarter's bonus to earn \(fmt(bonus.multiplier))x here")
                continue
            }
            if let cap = bonus.capAmount, (card.rotatingSpend[bonus.id] ?? 0) >= cap {
                hints.append("This quarter's \(fmt(bonus.multiplier))x bonus cap is used up")
                continue
            }
            multiplier = bonus.multiplier
            why = "\(fmt(bonus.multiplier))x rotating bonus this quarter" + (bonus.verified == false ? " (unverified)" : "")
        }
        reasons.append(why)

        // Credits that apply to this merchant or category and still have money left this period.
        var best: CreditOffer?
        for credit in p.credits ?? [] {
            let applies: Bool
            if let merchants = credit.merchants, !merchants.isEmpty {
                applies = MerchantName.matches(purchase.merchantName, any: merchants)
            } else {
                applies = credit.categories?.contains(purchase.category) ?? false
            }
            guard applies else { continue }
            if card.pendingSetupCreditIDs.contains(credit.id) {
                hints.append("Set up the \(credit.description) first (see this card's checklist)")
                continue
            }
            let remaining = max(0, credit.amount - (card.creditUsed[credit.id] ?? 0))
            guard remaining > 0 else { continue }
            if remaining > (best?.remaining ?? 0) {
                best = CreditOffer(credit: credit, remaining: remaining,
                                   resetsOn: PeriodMath.nextReset(credit.resetPeriod, now: purchase.date, calendar: calendar))
            }
        }
        if let best {
            reasons.insert("\(money(best.remaining)) \(best.credit.description) left", at: 0)
        }

        return Recommendation(card: card, multiplier: multiplier, centsPerDollar: multiplier * p.pointValueCents,
                              credit: best, reasons: reasons, hints: hints)
    }

    static func fmt(_ x: Double) -> String {
        x.rounded() == x ? String(Int(x)) : String(format: "%.1f", x)
    }

    static func money(_ x: Double) -> String {
        x.rounded() == x ? "$\(Int(x))" : String(format: "$%.2f", x)
    }
}
