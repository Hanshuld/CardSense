import Foundation
import Observation

/// A fixed set of questions with known answers, used to measure how well each way of reading a question works.
/// Eight situations, five wordings each: some plain, some casual or tricky. `nil` = not a purchase question.
enum AccuracyTestSet {
    struct Case: Identifiable, Hashable {
        let id: Int
        let situation: String
        let question: String
        let expected: RewardCategory?
    }

    static let cases: [Case] = {
        let groups: [(String, RewardCategory?, [String])] = [
            ("Buying shoes at a clothing store", .other, [
                "I'm at a clothing store buying shoes, which card should I use?",
                "which card for sneakers at the mall?",
                "picking up a new pair of trainers at Foot Locker",
                "about to pay for a jacket at Nordstrom",
                "what should I tap for new kicks?",
            ]),
            ("Grocery shopping", .groceries, [
                "I'm at the supermarket, what card?",
                "doing my weekly grocery run",
                "buying milk and eggs at Safeway",
                "which card for food shopping at Trader Joe's",
                "stocking up the fridge for the week",
            ]),
            ("Getting gas or charging", .gas, [
                "filling up my car at a gas station",
                "which card at Shell?",
                "topping off the tank before the road trip",
                "need fuel, what should I use?",
                "charging my EV at a ChargePoint station",
            ]),
            ("Eating out", .dining, [
                "having dinner at a restaurant",
                "grabbing a bite at a taco place",
                "paying the bill at a sushi spot",
                "coffee at Starbucks",
                "ordering takeout on DoorDash",
            ]),
            ("Taking a rideshare", .rideshare, [
                "taking an Uber home",
                "which card for Lyft?",
                "need a ride to the airport",
                "booking a taxi downtown",
                "getting a lift home from the bar",
            ]),
            ("Booking travel", .travel, [
                "booking a hotel for my vacation",
                "buying plane tickets",
                "checking into my Airbnb",
                "paying for a rental car at the airport",
                "which card for a flight to New York?",
            ]),
            ("At the pharmacy", .drugstore, [
                "picking up a prescription at CVS",
                "which card at Walgreens?",
                "buying cold medicine at the pharmacy",
                "grabbing my meds",
                "at the drugstore getting vitamins",
            ]),
            ("Not a purchase question", nil, [
                "what's the weather like today?",
                "how do I add a card?",
                "tell me a joke",
                "what time is it?",
                "who are you?",
            ]),
        ]
        var out: [Case] = []
        for (situation, expected, questions) in groups {
            for q in questions { out.append(Case(id: out.count, situation: situation, question: q, expected: expected)) }
        }
        return out
    }()

    static var situations: [String] {
        var seen: [String] = []
        for c in cases where !seen.contains(c.situation) { seen.append(c.situation) }
        return seen
    }
}

/// How one method read one question.
struct AccuracyResult: Identifiable, Hashable {
    let testCase: AccuracyTestSet.Case
    /// nil = the method said it isn't a purchase question (or couldn't tell).
    let got: RewardCategory?
    let seconds: Double
    let failed: String?   // e.g. "timed out"

    var id: Int { testCase.id }
    var isCorrect: Bool { failed == nil && got == testCase.expected }
}

/// Totals for one method.
struct AccuracyScore: Equatable {
    let correct: Int
    let total: Int
    /// Situations where all five wordings were read the same way (right or wrong). Same reading → same card.
    let consistentSituations: Int
    let situations: Int
    let averageSeconds: Double
    let misses: [AccuracyResult]

    var percent: Int { total == 0 ? 0 : Int((Double(correct) / Double(total) * 100).rounded()) }

    static func score(_ results: [AccuracyResult]) -> AccuracyScore {
        let groups = Dictionary(grouping: results, by: \.testCase.situation)
        let consistent = groups.values.filter { group in
            group.allSatisfy { $0.failed == nil } && Set(group.map { $0.got?.rawValue ?? "none" }).count == 1
        }.count
        let timed = results.filter { $0.failed == nil }
        return AccuracyScore(
            correct: results.filter(\.isCorrect).count,
            total: results.count,
            consistentSituations: consistent,
            situations: groups.count,
            averageSeconds: timed.isEmpty ? 0 : timed.map(\.seconds).reduce(0, +) / Double(timed.count),
            misses: results.filter { !$0.isCorrect }.sorted { $0.testCase.id < $1.testCase.id })
    }
}

/// Runs the test set through the keyword rules and, when available, Apple's on-device model. Nothing goes online.
@MainActor @Observable final class AccuracyCheckRunner {
    enum Method: String, CaseIterable { case appleIntelligence = "Apple Intelligence", keywords = "Keyword rules" }

    var isRunning = false
    var progress = 0
    var total = 0
    var keywordResults: [AccuracyResult] = []
    var modelResults: [AccuracyResult] = []
    var modelUnavailable: String?
    var finishedAt: Date?

    var keywordScore: AccuracyScore? { keywordResults.isEmpty ? nil : .score(keywordResults) }
    var modelScore: AccuracyScore? { modelResults.isEmpty ? nil : .score(modelResults) }
    /// What the app actually does: the AI's answer, or the keyword rules when the AI errors or times out.
    /// Filled during the run: the AI's reading combined with the keyword rules exactly as the app does it.
    var appResults: [AccuracyResult] = []
    var combinedResults: [AccuracyResult] { appResults }
    var combinedScore: AccuracyScore? { modelResults.isEmpty ? nil : .score(combinedResults) }

    /// The keyword half alone, also used by unit tests.
    nonisolated static func runKeywords(knownMerchants: [String]) -> [AccuracyResult] {
        AccuracyTestSet.cases.map { c in
            let start = Date()
            let intent = LocalIntentParser.parse(c.question, knownMerchants: knownMerchants)
            return AccuracyResult(testCase: c, got: intent.understood ? (intent.category ?? .other) : nil,
                                  seconds: Date().timeIntervalSince(start), failed: nil)
        }
    }

    func run(knownMerchants: [String]) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false; finishedAt = .now }
        modelResults = []
        appResults = []
        keywordResults = Self.runKeywords(knownMerchants: knownMerchants)

        guard #available(iOS 26.0, *), OnDeviceIntentParser.isAvailable else {
            if #available(iOS 26.0, *) { modelUnavailable = OnDeviceIntentParser.unavailableReason }
            else { modelUnavailable = "Apple Intelligence needs iOS 26 or later" }
            return
        }
        modelUnavailable = nil
        total = AccuracyTestSet.cases.count
        progress = 0
        for c in AccuracyTestSet.cases {
            let start = Date()
            do {
                let intent = try await withTimeout(seconds: 20) { try await OnDeviceIntentParser.parse(c.question) }
                let app = IntentReader.reconcile(model: intent, keyword: LocalIntentParser.parse(c.question, knownMerchants: knownMerchants))
                let elapsed = Date().timeIntervalSince(start)
                // The app gives the AI 8 seconds, then answers with the keyword rules instead.
                if elapsed > 8, let k = keywordResults.first(where: { $0.id == c.id }) { appResults.append(k) }
                else { appResults.append(AccuracyResult(testCase: c, got: app.understood ? (app.category ?? .other) : nil,
                                                        seconds: elapsed, failed: nil)) }
                modelResults.append(AccuracyResult(testCase: c, got: intent.understood ? (intent.category ?? .other) : nil,
                                                   seconds: Date().timeIntervalSince(start), failed: nil))
            } catch is TimedOut {
                modelResults.append(AccuracyResult(testCase: c, got: nil, seconds: 20, failed: "timed out"))
                if let k = keywordResults.first(where: { $0.id == c.id }) { appResults.append(k) }
            } catch {
                modelResults.append(AccuracyResult(testCase: c, got: nil, seconds: Date().timeIntervalSince(start),
                                                   failed: "error: \(error.localizedDescription)"))
                if let k = keywordResults.first(where: { $0.id == c.id }) { appResults.append(k) }
            }
            progress += 1
        }
    }

    /// Plain-text results to paste into the project write-up.
    func reportText(device: String) -> String {
        var lines = ["CardSense AI accuracy check (\(AccuracyTestSet.cases.count) questions, \(AccuracyTestSet.situations.count) situations × 5 wordings)",
                     "Device: \(device) · \((finishedAt ?? .now).formatted(date: .abbreviated, time: .shortened))", ""]
        func section(_ name: String, _ s: AccuracyScore?, _ note: String? = nil) {
            guard let s else { lines.append("\(name): not run\(note.map { " (\($0))" } ?? "")"); return }
            lines.append("\(name): \(s.correct)/\(s.total) correct (\(s.percent)%), "
                         + "\(s.consistentSituations)/\(s.situations) situations read the same way for all 5 wordings, "
                         + String(format: "%.2f s average", s.averageSeconds))
            for m in s.misses {
                lines.append("  ✗ \"\(m.testCase.question)\" expected \(m.testCase.expected?.label ?? "not a purchase"), got "
                             + (m.failed ?? m.got?.label ?? "not a purchase"))
            }
        }
        section("As the app uses it (AI, keywords if the AI errors)", combinedScore, modelUnavailable)
        lines.append("")
        section("Apple Intelligence alone (20 s limit)", modelScore, modelUnavailable)
        let slow = modelResults.filter { $0.failed == nil && $0.seconds > 8 }.count
        if !modelResults.isEmpty { lines.append("  \(slow) answers took longer than the app's 8 s limit (the app used keyword rules for those)") }
        lines.append("")
        section("Keyword rules (on device)", keywordScore)
        return lines.joined(separator: "\n")
    }
}
