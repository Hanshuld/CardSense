import Foundation
import SwiftData

/// A card the user owns. Never holds a full card number or CVV: only the product, a nickname and optional last 4.
@Model final class UserCard {
    var id: UUID
    var productID: String
    var nickname: String?
    var last4: String?
    var addedAt: Date
    /// "manual", "scan" or "plaid"
    var source: String
    var plaidAccountID: String?
    var activatedRotationIDs: [String]

    init(productID: String, nickname: String? = nil, last4: String? = nil, source: String, plaidAccountID: String? = nil) {
        self.id = UUID()
        self.productID = productID
        self.nickname = nickname
        self.last4 = last4
        self.addedAt = .now
        self.source = source
        self.plaidAccountID = plaidAccountID
        self.activatedRotationIDs = []
    }
}

/// Money used from a credit during one reset period.
@Model final class CreditUsage {
    var id: UUID
    var userCardID: UUID
    var creditID: String
    var periodStart: Date
    var amount: Double
    var date: Date
    /// Set when the usage was detected automatically from a transaction.
    var sourceTransactionID: String?

    init(userCardID: UUID, creditID: String, periodStart: Date, amount: Double, date: Date = .now, sourceTransactionID: String? = nil) {
        self.id = UUID()
        self.userCardID = userCardID
        self.creditID = creditID
        self.periodStart = periodStart
        self.amount = amount
        self.date = date
        self.sourceTransactionID = sourceTransactionID
    }
}

/// A card transaction from Plaid (or demo data), used for automatic credit tracking and rotating caps.
@Model final class TransactionRecord {
    @Attribute(.unique) var transactionID: String
    var userCardID: UUID
    var amount: Double
    var date: Date
    var merchant: String
    var categoryRaw: String?
    var isDemo: Bool

    init(transactionID: String, userCardID: UUID, amount: Double, date: Date, merchant: String, category: RewardCategory?, isDemo: Bool) {
        self.transactionID = transactionID
        self.userCardID = userCardID
        self.amount = amount
        self.date = date
        self.merchant = merchant
        self.categoryRaw = category?.rawValue
        self.isDemo = isDemo
    }

    var category: RewardCategory? { categoryRaw.flatMap(RewardCategory.init(rawValue:)) }
}

/// How a merchant is really categorized, learned from transactions. Beats the map's guess.
@Model final class LearnedMerchant {
    @Attribute(.unique) var key: String
    var categoryRaw: String
    var updatedAt: Date

    init(key: String, category: RewardCategory) {
        self.key = key
        self.categoryRaw = category.rawValue
        self.updatedAt = .now
    }
}

/// A setup step the user has checked off ("Enrolled in the dining credit", "Added to Apple Wallet").
@Model final class SetupCompletion {
    var userCardID: UUID
    var stepID: String
    var date: Date

    init(userCardID: UUID, stepID: String, date: Date = .now) {
        self.userCardID = userCardID
        self.stepID = stepID
        self.date = date
    }
}

/// A change detected when the benefits database refreshed.
@Model final class BenefitChange {
    var id: UUID
    var date: Date
    var cardID: String
    var summary: String

    init(cardID: String, summary: String, date: Date = .now) {
        self.id = UUID()
        self.date = date
        self.cardID = cardID
        self.summary = summary
    }
}
