import Foundation

/// Spending categories that card benefits are written in terms of.
enum RewardCategory: String, Codable, CaseIterable, Identifiable, Hashable {
    case dining, groceries, gas, travel, transit, rideshare, streaming, drugstore, entertainment, phone, other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .dining: "Dining"
        case .groceries: "Groceries"
        case .gas: "Gas & EV charging"
        case .travel: "Travel"
        case .transit: "Transit"
        case .rideshare: "Rideshare"
        case .streaming: "Streaming"
        case .drugstore: "Drugstores"
        case .entertainment: "Entertainment"
        case .phone: "Phone plans"
        case .other: "Everything else"
        }
    }

    var symbol: String {
        switch self {
        case .dining: "fork.knife"
        case .groceries: "cart.fill"
        case .gas: "fuelpump.fill"
        case .travel: "airplane"
        case .transit: "tram.fill"
        case .rideshare: "car.fill"
        case .streaming: "play.tv.fill"
        case .drugstore: "cross.case.fill"
        case .entertainment: "ticket.fill"
        case .phone: "iphone"
        case .other: "creditcard.fill"
        }
    }
}

/// How often a credit resets.
enum ResetPeriod: String, Codable, CaseIterable, Hashable {
    case weekly, monthly, quarterly, semiannual, annual, none

    var label: String {
        switch self {
        case .weekly: "Weekly"
        case .monthly: "Monthly"
        case .quarterly: "Quarterly"
        case .semiannual: "Every 6 months"
        case .annual: "Yearly"
        case .none: "One-time"
        }
    }
}

/// The whole benefits database. This is CardSense's own database: card companies don't publish one.
struct BenefitsFeed: Codable, Equatable {
    var version: String
    var cards: [CardProduct]
}

struct CardProduct: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var issuer: String
    var name: String
    var network: String
    var colorHex: String
    /// Rough value of one reward unit (one point, mile or 1% cash back) in cents.
    var pointValueCents: Double
    var rewardUnit: String
    var sourceURL: String
    /// Date (yyyy-MM-dd) a person last confirmed this entry against the issuer's site. nil = never verified.
    var lastVerified: String?
    var aliases: [String]?
    var earnRates: [EarnRate]
    var merchantRates: [MerchantRate]?
    var credits: [Credit]?
    var rotating: [RotatingBonus]?

    var displayName: String { "\(issuer) \(name)" }
}

struct EarnRate: Codable, Equatable, Hashable {
    var category: RewardCategory
    var multiplier: Double
    var note: String?
}

struct MerchantRate: Codable, Equatable, Hashable {
    var merchants: [String]
    var multiplier: Double
    var note: String?
}

struct Credit: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var description: String
    var amount: Double
    var resetPeriod: ResetPeriod
    /// If set, the credit applies anywhere in these categories (unless `merchants` is also set).
    var categories: [RewardCategory]?
    /// If set, the credit applies only at these merchants.
    var merchants: [String]?
    /// Set when the credit only works after the cardholder does something first (enroll, link an app, activate).
    var setup: CreditSetup?
}

struct CreditSetup: Codable, Equatable, Hashable {
    enum Kind: String, Codable { case enroll, linkApp, activate }
    var kind: Kind
    /// For linkApp: the app the card must be added to, e.g. "Uber".
    var app: String?
    var url: String?
}

struct RotatingBonus: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var categories: [RewardCategory]
    var merchants: [String]?
    var multiplier: Double
    var start: String
    var end: String
    var activationRequired: Bool
    var capAmount: Double?
    var verified: Bool?
    var note: String?
}

enum Day {
    static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func parse(_ s: String?) -> Date? {
        guard let s else { return nil }
        return formatter.date(from: s)
    }

    static func string(_ d: Date) -> String { formatter.string(from: d) }
}

enum MerchantName {
    /// Lowercased letters and digits only, so "Uber Eats" and "UBER   EATS*1234" compare cleanly.
    static func normalize(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// Lowercased words, with apostrophes and symbols dropped: "Applebee's Grill" → ["applebees", "grill"].
    static func words(_ s: String) -> [String] {
        s.lowercased()
            .replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// True when a listed name appears as whole words in the merchant name (or the names are identical ignoring spaces).
    /// "Apple Union Square" matches "Apple"; "Applebee's" does not. "UBER *TRIP" matches "Uber".
    static func matches(_ merchant: String?, any list: [String]?) -> Bool {
        guard let merchant, let list, !list.isEmpty else { return false }
        let m = words(merchant)
        guard !m.isEmpty else { return false }
        let joined = m.joined()
        return list.contains { candidate in
            let c = words(candidate)
            guard !c.isEmpty else { return false }
            if c.joined() == joined { return true }
            guard c.count <= m.count else { return false }
            return (0...(m.count - c.count)).contains { Array(m[$0..<($0 + c.count)]) == c }
        }
    }
}
