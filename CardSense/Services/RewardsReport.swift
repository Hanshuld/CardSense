import Foundation

/// "Earned vs. missed": for each recent purchase, what the card you used earned compared with
/// the best card you own for that store. Pure, so it's unit tested.
struct RewardsReport {
    struct Line: Identifiable, Hashable {
        let id: String
        let merchant: String
        let date: Date
        let amount: Double
        let category: RewardCategory
        let usedCard: String
        /// Rewards from the card actually used, in dollars.
        let earned: Double
        let bestCard: String
        let bestEarned: Double
        /// Credit applied to this purchase, in dollars (counted separately from rewards).
        let creditApplied: Double

        var missed: Double { max(0, bestEarned - earned) }
        var usedBestCard: Bool { missed < 0.005 }
    }

    /// A habit worth changing, e.g. "Use Gold Card for groceries".
    struct Tip: Hashable {
        let card: String
        let category: RewardCategory
        let missed: Double
    }

    let lines: [Line]
    let days: Int
    let isDemo: Bool

    var earned: Double { lines.reduce(0) { $0 + $1.earned } }
    var missed: Double { lines.reduce(0) { $0 + $1.missed } }
    var creditsUsed: Double { lines.reduce(0) { $0 + $1.creditApplied } }
    var spent: Double { lines.reduce(0) { $0 + $1.amount } }

    /// The single change that would have earned the most, grouped by store type and best card.
    var topTip: Tip? {
        let groups = Dictionary(grouping: lines.filter { !$0.usedBestCard }) { "\($0.bestCard)|\($0.category.rawValue)" }
        return groups.values
            .map { Tip(card: $0[0].bestCard, category: $0[0].category, missed: $0.reduce(0) { $0 + $1.missed }) }
            .max { $0.missed < $1.missed }
    }

    static func build(transactions: [TransactionRecord], cards: [WalletCardContext], credits: [CreditUsage],
                      now: Date = .now, days: Int = 30, calendar: Calendar = .current) -> RewardsReport {
        let since = calendar.date(byAdding: .day, value: -days, to: now) ?? now
        let recent = transactions.filter { $0.date >= since && $0.date <= now && $0.amount > 0 }
        let byID = Dictionary(cards.map { ($0.userCardID, $0) }, uniquingKeysWith: { a, _ in a })

        let lines: [Line] = recent.compactMap { t in
            guard let used = byID[t.userCardID] else { return nil } // card was removed
            let purchase = PurchaseContext(category: t.category ?? .other, merchantName: t.merchant, date: t.date)
            func rewards(_ c: WalletCardContext) -> Double {
                t.amount * Recommender.evaluate(c, purchase: purchase, calendar: calendar).centsPerDollar / 100
            }
            let earned = rewards(used)
            let best = cards.map { ($0, rewards($0)) }.max { $0.1 < $1.1 } ?? (used, earned)
            // Ties go to the card actually used, so "missed" is never reported for an equally good card.
            let isBetter = best.1 > earned + 0.005
            let credit = credits.filter { $0.sourceTransactionID == t.transactionID }.reduce(0) { $0 + $1.amount }
            return Line(id: t.transactionID, merchant: t.merchant, date: t.date, amount: t.amount,
                        category: t.category ?? .other, usedCard: used.displayName, earned: earned,
                        bestCard: (isBetter ? best.0 : used).displayName, bestEarned: isBetter ? best.1 : earned,
                        creditApplied: credit)
        }
        .sorted { ($0.missed, $0.date) > ($1.missed, $1.date) }

        return RewardsReport(lines: lines, days: days, isDemo: !recent.isEmpty && recent.allSatisfy(\.isDemo))
    }
}
