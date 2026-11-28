import Foundation

/// Turns stored cards, credit usage and transactions into the plain snapshots the recommender works on.
enum WalletContextBuilder {
    static func build(userCards: [UserCard], feed: BenefitsFeed, usages: [CreditUsage],
                      transactions: [TransactionRecord], setupDone: [SetupCompletion] = [],
                      now: Date = .now, calendar: Calendar = .current) -> [WalletCardContext] {
        userCards.compactMap { card in
            guard let product = feed.cards.first(where: { $0.id == card.productID }) else { return nil }

            var creditUsed: [String: Double] = [:]
            for credit in product.credits ?? [] {
                let start = PeriodMath.currentPeriodStart(credit.resetPeriod, now: now, calendar: calendar)
                creditUsed[credit.id] = usages
                    .filter { $0.userCardID == card.id && $0.creditID == credit.id && $0.periodStart == start }
                    .reduce(0) { $0 + $1.amount }
            }

            var rotatingSpend: [String: Double] = [:]
            for bonus in product.rotating ?? [] {
                guard let s = Day.parse(bonus.start), let e = Day.parse(bonus.end),
                      let endEx = calendar.date(byAdding: .day, value: 1, to: e) else { continue }
                rotatingSpend[bonus.id] = transactions
                    .filter { t in
                        t.userCardID == card.id && t.date >= s && t.date < endEx &&
                        ((t.category.map(bonus.categories.contains) ?? false) || MerchantName.matches(t.merchant, any: bonus.merchants))
                    }
                    .reduce(0) { $0 + $1.amount }
            }

            return WalletCardContext(userCardID: card.id, product: product, nickname: card.nickname, last4: card.last4,
                                     activatedRotationIDs: Set(card.activatedRotationIDs),
                                     rotatingSpend: rotatingSpend, creditUsed: creditUsed,
                                     pendingSetupCreditIDs: SetupChecklist.pendingCreditIDs(for: product, cardID: card.id, completed: setupDone))
        }
    }
}
