import Foundation

/// Rejects a benefits feed that is malformed or has implausible numbers, so a bad update never replaces a good one.
enum FeedValidator {
    static func validate(_ feed: BenefitsFeed) -> [String] {
        var errors: [String] = []
        if feed.version.trimmingCharacters(in: .whitespaces).isEmpty { errors.append("Feed has no version.") }
        if feed.cards.isEmpty { errors.append("Feed has no cards.") }

        var seen = Set<String>()
        for card in feed.cards {
            let tag = card.id.isEmpty ? "(card with no id)" : card.id
            if !seen.insert(card.id).inserted { errors.append("\(tag): duplicate card id.") }
            if card.id.isEmpty || card.issuer.isEmpty || card.name.isEmpty { errors.append("\(tag): id, issuer and name are required.") }
            if !(card.pointValueCents > 0 && card.pointValueCents <= 5) { errors.append("\(tag): point value \(card.pointValueCents)¢ is outside 0–5¢.") }
            if card.earnRates.isEmpty { errors.append("\(tag): no earn rates.") }
            if !card.sourceURL.hasPrefix("https://") { errors.append("\(tag): source URL must be https.") }
            if card.colorHex.range(of: "^#?[0-9A-Fa-f]{6}$", options: .regularExpression) == nil { errors.append("\(tag): colorHex must be 6 hex digits.") }
            if let v = card.lastVerified, Day.parse(v) == nil { errors.append("\(tag): lastVerified '\(v)' is not yyyy-MM-dd.") }

            for r in card.earnRates where !(0...25).contains(r.multiplier) {
                errors.append("\(tag): \(r.category.rawValue) multiplier \(r.multiplier) is outside 0–25.")
            }
            for r in card.merchantRates ?? [] {
                if r.merchants.isEmpty { errors.append("\(tag): merchant rate with no merchants.") }
                if !(0...25).contains(r.multiplier) { errors.append("\(tag): merchant multiplier \(r.multiplier) is outside 0–25.") }
            }

            var creditIDs = Set<String>()
            for c in card.credits ?? [] {
                if !creditIDs.insert(c.id).inserted { errors.append("\(tag): duplicate credit id \(c.id).") }
                if !(c.amount > 0 && c.amount <= 2000) { errors.append("\(tag): credit \(c.id) amount \(c.amount) is outside $0–2000.") }
                if (c.merchants ?? []).isEmpty && (c.categories ?? []).isEmpty { errors.append("\(tag): credit \(c.id) needs merchants or categories.") }
            }

            for b in card.rotating ?? [] {
                guard let s = Day.parse(b.start), let e = Day.parse(b.end) else {
                    errors.append("\(tag): rotating \(b.id) has invalid dates."); continue
                }
                if s > e { errors.append("\(tag): rotating \(b.id) starts after it ends.") }
                if !(0...25).contains(b.multiplier) { errors.append("\(tag): rotating \(b.id) multiplier is outside 0–25.") }
                if let cap = b.capAmount, cap <= 0 { errors.append("\(tag): rotating \(b.id) cap must be positive.") }
                if b.categories.isEmpty && (b.merchants ?? []).isEmpty { errors.append("\(tag): rotating \(b.id) needs categories or merchants.") }
            }
        }
        return errors
    }
}

struct FeedChange: Equatable {
    let cardID: String
    let summary: String
}

/// Describes what changed between two versions of the database, for the Updates screen.
enum FeedDiff {
    static func diff(old: BenefitsFeed, new: BenefitsFeed) -> [FeedChange] {
        var changes: [FeedChange] = []
        let oldByID = Dictionary(old.cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newByID = Dictionary(new.cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        for card in new.cards where oldByID[card.id] == nil {
            changes.append(.init(cardID: card.id, summary: "Added \(card.displayName)."))
        }
        for card in old.cards where newByID[card.id] == nil {
            changes.append(.init(cardID: card.id, summary: "Removed \(card.displayName)."))
        }
        for new in new.cards {
            guard let old = oldByID[new.id], old != new else { continue }
            let name = new.name

            let oldRates = Dictionary(old.earnRates.map { ($0.category, $0.multiplier) }, uniquingKeysWith: max)
            let newRates = Dictionary(new.earnRates.map { ($0.category, $0.multiplier) }, uniquingKeysWith: max)
            for cat in RewardCategory.allCases {
                switch (oldRates[cat], newRates[cat]) {
                case let (o?, n?) where o != n:
                    changes.append(.init(cardID: new.id, summary: "\(name): \(cat.label) went from \(Recommender.fmt(o))x to \(Recommender.fmt(n))x."))
                case (nil, let n?):
                    changes.append(.init(cardID: new.id, summary: "\(name): now earns \(Recommender.fmt(n))x on \(cat.label.lowercased())."))
                case (let o?, nil):
                    changes.append(.init(cardID: new.id, summary: "\(name): no longer earns \(Recommender.fmt(o))x on \(cat.label.lowercased())."))
                default: break
                }
            }

            let oldCredits = Dictionary((old.credits ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let newCredits = Dictionary((new.credits ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for (id, c) in newCredits.sorted(by: { $0.key < $1.key }) {
                if let o = oldCredits[id] {
                    if o.amount != c.amount || o.resetPeriod != c.resetPeriod {
                        changes.append(.init(cardID: new.id, summary: "\(name): \(c.description) is now \(Recommender.money(c.amount)) \(c.resetPeriod.label.lowercased())."))
                    }
                } else {
                    changes.append(.init(cardID: new.id, summary: "\(name): new \(Recommender.money(c.amount)) \(c.description) (\(c.resetPeriod.label.lowercased()))."))
                }
            }
            for (id, c) in oldCredits.sorted(by: { $0.key < $1.key }) where newCredits[id] == nil {
                changes.append(.init(cardID: new.id, summary: "\(name): \(c.description) was removed."))
            }

            let oldRot = Set((old.rotating ?? []).map(\.id))
            for b in new.rotating ?? [] where !oldRot.contains(b.id) {
                let cats = b.categories.map(\.label).joined(separator: ", ")
                changes.append(.init(cardID: new.id, summary: "\(name): new \(Recommender.fmt(b.multiplier))x bonus on \(cats) from \(b.start) to \(b.end)."))
            }

            if changes.last?.cardID != new.id {
                changes.append(.init(cardID: new.id, summary: "\(name): details updated."))
            }
        }
        return changes
    }
}
