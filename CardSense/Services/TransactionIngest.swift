import Foundation
import SwiftData

/// Stores incoming transactions and uses them to (1) mark credits as used automatically and
/// (2) learn how merchants are really categorized.
@MainActor enum TransactionIngest {
    struct Result { var added = 0; var creditsApplied = 0; var skipped = 0 }

    static func ingest(_ incoming: [PlaidTransaction], isDemo: Bool, context: ModelContext,
                       feed: BenefitsFeed, calendar: Calendar = .current) -> Result {
        var result = Result()
        let cards = (try? context.fetch(FetchDescriptor<UserCard>())) ?? []
        var knownIDs = Set(((try? context.fetch(FetchDescriptor<TransactionRecord>())) ?? []).map(\.transactionID))
        var usages = (try? context.fetch(FetchDescriptor<CreditUsage>())) ?? []

        for t in incoming {
            guard !knownIDs.contains(t.transactionID), t.amount > 0, let date = Day.parse(t.date) else { result.skipped += 1; continue }
            // Demo transactions carry the card's own id as their account id.
            guard let card = cards.first(where: { $0.plaidAccountID == t.accountID || $0.id.uuidString == t.accountID }) else {
                result.skipped += 1; continue
            }
            let merchant = t.merchantName ?? t.name
            let category = CategoryMapping.category(plaidPrimary: t.categoryPrimary, detailed: t.categoryDetailed)
            context.insert(TransactionRecord(transactionID: t.transactionID, userCardID: card.id, amount: t.amount,
                                             date: date, merchant: merchant, category: category, isDemo: isDemo))
            knownIDs.insert(t.transactionID)
            result.added += 1

            if let category { learn(merchant: merchant, category: category, context: context) }

            guard let product = feed.cards.first(where: { $0.id == card.productID }) else { continue }
            for credit in product.credits ?? [] where MerchantName.matches(merchant, any: credit.merchants) {
                let start = PeriodMath.currentPeriodStart(credit.resetPeriod, now: date, calendar: calendar)
                let used = usages.filter { $0.userCardID == card.id && $0.creditID == credit.id && $0.periodStart == start }
                    .reduce(0) { $0 + $1.amount }
                let apply = min(t.amount, credit.amount - used)
                guard apply > 0 else { continue }
                let usage = CreditUsage(userCardID: card.id, creditID: credit.id, periodStart: start, amount: apply,
                                        date: date, sourceTransactionID: t.transactionID)
                context.insert(usage)
                usages.append(usage)
                result.creditsApplied += 1
            }
        }
        try? context.save()
        return result
    }

    static func learn(merchant: String, category: RewardCategory, context: ModelContext) {
        let key = MerchantName.normalize(merchant)
        guard !key.isEmpty else { return }
        let existing = try? context.fetch(FetchDescriptor<LearnedMerchant>(predicate: #Predicate { $0.key == key })).first
        if let existing {
            existing.categoryRaw = category.rawValue
            existing.updatedAt = .now
        } else {
            context.insert(LearnedMerchant(key: key, category: category))
        }
    }

    /// Clearly labeled sample transactions so the app can be demoed without a Plaid server.
    static func demoTransactions(for cards: [UserCard], feed: BenefitsFeed, now: Date = .now) -> [PlaidTransaction] {
        let today = Day.string(now)
        var out: [PlaidTransaction] = []
        for (i, card) in cards.enumerated() {
            let acct = card.id.uuidString
            func add(_ merchant: String, _ amount: Double, _ primary: String, _ detailed: String) {
                out.append(PlaidTransaction(transactionID: "demo-\(acct)-\(out.count)", accountID: acct, amount: amount, date: today,
                                            merchantName: merchant, name: merchant, categoryPrimary: primary, categoryDetailed: detailed))
            }
            if let product = feed.cards.first(where: { $0.id == card.productID }),
               let credit = product.credits?.first(where: { $0.resetPeriod == .monthly }),
               let merchant = credit.merchants?.first {
                add(merchant, min(credit.amount, 6.50), "FOOD_AND_DRINK", "FOOD_AND_DRINK_RESTAURANT")
            }
            add(i % 2 == 0 ? "Whole Foods Market" : "Trader Joe's", 48.20, "FOOD_AND_DRINK", "FOOD_AND_DRINK_GROCERIES")
            add("Shell", 31.75, "TRANSPORTATION", "TRANSPORTATION_GAS")
        }
        return out
    }
}
