import XCTest
@testable import CardSense

/// Different wordings of the same purchase must give the same answer.
final class AssistantTests: XCTestCase {
    let merchants = ["Costco", "Uber", "Uber Eats", "Grubhub", "Five Guys", "Dunkin"]

    func category(_ q: String) -> RewardCategory? { LocalIntentParser.parse(q, knownMerchants: merchants).category }

    func test_shoesAtClothingStore_isGeneralShopping_howeverWorded() {
        for q in ["I am currently at a clothing store and I want to buy shoes, which card should I use",
                  "buying shoes at a clothing store",
                  "which card for sneakers at the clothes shop?",
                  "At a clothing store. Shoes. Card?"] {
            XCTAssertEqual(category(q), .other, q)
        }
    }

    func test_storeBeatsItem() {
        // Rewards follow the business, not the item: food at a supermarket is groceries, not dining.
        XCTAssertEqual(category("buying lunch stuff at the grocery store"), .groceries)
        XCTAssertEqual(category("getting gas at Costco"), .gas)
    }

    func test_commonCategories() {
        XCTAssertEqual(category("grabbing dinner at a restaurant"), .dining)
        XCTAssertEqual(category("filling up at the gas station"), .gas)
        XCTAssertEqual(category("picking up a prescription at CVS"), .drugstore)
        XCTAssertEqual(category("booking a hotel for my trip"), .travel)
    }

    func test_knownMerchantAndAmount() {
        let i = LocalIntentParser.parse("ordering an Uber Eats for $23.50", knownMerchants: merchants)
        XCTAssertEqual(i.merchant, "Uber Eats")
        XCTAssertEqual(i.amount, 23.5)
    }

    func test_unrelatedQuestionAsksForClarification() {
        let i = LocalIntentParser.parse("what's the weather like?", knownMerchants: merchants)
        XCTAssertFalse(i.understood)
        XCTAssertNotNil(i.clarifyingQuestion)
    }

    func test_sameIntentGivesIdenticalAnswer() {
        let p = CardProduct(id: "flat", issuer: "Citi", name: "Double Cash", network: "Mastercard", colorHex: "#000000",
                            pointValueCents: 1, rewardUnit: "%", sourceURL: "https://e.com", lastVerified: nil, aliases: nil,
                            earnRates: [EarnRate(category: .other, multiplier: 2, note: nil)],
                            merchantRates: nil, credits: nil, rotating: nil)
        let ctx = WalletCardContext(userCardID: UUID(), product: p, nickname: nil, last4: nil,
                                    activatedRotationIDs: [], rotatingSpend: [:], creditUsed: [:])
        let answers = ["buying shoes at a clothing store", "which card for sneakers at the clothes shop?"].map { q -> String in
            let intent = LocalIntentParser.parse(q, knownMerchants: merchants)
            let ranked = Recommender.rank(cards: [ctx], purchase: .init(category: intent.category ?? .other,
                                                                         merchantName: intent.merchant, date: .now))
            return AnswerBuilder.build(intent: intent, ranked: ranked).text
        }
        XCTAssertEqual(answers[0], answers[1])
        XCTAssertTrue(answers[0].hasPrefix("Use your Double Cash."))
    }
}
