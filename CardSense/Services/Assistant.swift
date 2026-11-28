import Foundation

/// What the user is trying to buy, pulled out of a free-form question.
/// The AI (or the offline keyword parser) only fills this in; the card is always chosen by `Recommender`,
/// so differently worded questions about the same purchase get the same answer.
struct ShoppingIntent: Codable, Equatable {
    var understood: Bool
    var category: RewardCategory?
    var merchant: String?
    var amount: Double?
    var clarifyingQuestion: String?

    enum CodingKeys: String, CodingKey {
        case understood, category, merchant, amount, clarifyingQuestion = "clarifying_question"
    }
}

/// Offline fallback: keyword rules. Used when the AI server is unreachable, and as a sanity baseline.
enum LocalIntentParser {
    /// Card rewards follow the *kind of business* you pay, not the item, so store words come before item words.
    private static let rules: [(RewardCategory, [String])] = [
        (.groceries, ["grocery", "groceries", "supermarket", "whole foods", "trader joe", "safeway", "kroger", "food market"]),
        (.gas, ["gas station", "gas", "fuel", "petrol", "shell", "chevron", "exxon", "ev charg", "chargepoint", "charging"]),
        (.rideshare, ["uber", "lyft", "rideshare", "ride share", "taxi", "cab"]),
        (.transit, ["subway", "metro", "train", "bus", "transit", "bart", "parking", "toll"]),
        (.travel, ["flight", "airline", "airport", "hotel", "airbnb", "rental car", "car rental", "vacation", "trip"]),
        (.streaming, ["netflix", "spotify", "hulu", "disney+", "disney plus", "streaming", "youtube premium", "max subscription"]),
        (.drugstore, ["pharmacy", "drugstore", "drug store", "cvs", "walgreens", "rite aid", "prescription"]),
        (.entertainment, ["movie", "cinema", "theater", "theatre", "concert", "ticket", "stadium", "museum", "amusement"]),
        (.phone, ["phone bill", "cell phone", "phone plan", "wireless bill", "verizon", "at&t", "t-mobile"]),
        (.dining, ["restaurant", "dinner", "lunch", "breakfast", "brunch", "cafe", "café", "coffee", "starbucks", "dunkin",
                   "bar", "takeout", "take-out", "doordash", "grubhub", "pizza", "burger", "food truck", "eat"]),
        (.other, ["clothing", "clothes", "shoe", "shoes", "sneaker", "department store", "mall", "target", "walmart",
                  "amazon", "electronics", "best buy", "furniture", "ikea", "hardware", "home depot", "bookstore", "store", "shop"]),
    ]

    /// Matches at the start of a word, so "eat" finds "eating" but not "weather".
    private static func hasWord(_ text: String, _ word: String) -> Bool {
        text.range(of: "\\b" + NSRegularExpression.escapedPattern(for: word), options: .regularExpression) != nil
    }

    static func parse(_ text: String, knownMerchants: [String] = []) -> ShoppingIntent {
        let t = " " + text.lowercased() + " "
        var intent = ShoppingIntent(understood: false)

        // A known merchant from the benefits database (Costco, Uber, Grubhub...) is the strongest signal.
        if let m = knownMerchants.sorted(by: { $0.count > $1.count })
            .first(where: { t.contains(" " + $0.lowercased()) }) {
            intent.merchant = m
        }

        // The place you're paying comes first ("at a clothing store"), so check "at ..." before the whole sentence.
        let atClause = t.range(of: " at ").map { String(t[$0.upperBound...]) }
        for source in [atClause, t].compactMap({ $0 }) {
            if let cat = rules.first(where: { _, words in words.contains { hasWord(source, $0) } })?.0 {
                intent.category = cat
                break
            }
        }

        if let r = t.range(of: #"\$\s?\d+(\.\d{1,2})?"#, options: .regularExpression) {
            intent.amount = Double(t[r].filter { $0.isNumber || $0 == "." })
        }
        intent.understood = intent.category != nil || intent.merchant != nil
        if !intent.understood {
            intent.clarifyingQuestion = "What kind of place are you paying at? For example a restaurant, grocery store, gas station or clothing store."
        }
        return intent
    }
}

struct AssistantAnswer: Equatable {
    let text: String
    let bestCardName: String?
}

/// Turns an intent plus ranked recommendations into the reply. Deterministic: same intent, same words.
enum AnswerBuilder {
    static func build(intent: ShoppingIntent, ranked: [Recommendation]) -> AssistantAnswer {
        guard intent.understood else {
            return AssistantAnswer(text: intent.clarifyingQuestion ?? "Where are you paying, and what are you buying?", bestCardName: nil)
        }
        guard let best = ranked.first else {
            return AssistantAnswer(text: "Add a card in the Wallet tab first, then I can tell you which one to use.", bestCardName: nil)
        }
        let category = intent.category ?? .other
        var lines: [String] = []
        lines.append("Use your \(best.card.displayName)\(best.card.last4.map { " ••\($0)" } ?? "").")
        lines.append(best.reasons.joined(separator: ". ") + ".")

        if let amount = intent.amount, amount > 0 {
            let credit = min(amount, best.credit?.remaining ?? 0)
            let value = credit + amount * best.centsPerDollar / 100
            lines.append(String(format: "On %@ that's worth about $%.2f back.", Recommender.money(amount), value))
        }

        if category == .other && intent.merchant == nil {
            lines.append("Card rewards depend on the type of store, not the item, so this counts as general shopping.")
        }
        if let runner = ranked.dropFirst().first {
            lines.append("Next best: \(runner.card.displayName) (\(runner.shortReason)).")
        }
        if let hint = best.hints.first ?? ranked.dropFirst().first?.hints.first {
            lines.append("Tip: \(hint).")
        }
        return AssistantAnswer(text: lines.joined(separator: " "), bestCardName: best.card.displayName)
    }
}
