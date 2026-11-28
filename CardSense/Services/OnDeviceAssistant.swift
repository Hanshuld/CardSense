import Foundation
import FoundationModels

/// Reads a shopping question with Apple's on-device language model (Apple Intelligence).
/// Runs entirely on the iPhone: no internet, no API key, no cost per question.
/// The model only extracts facts; `Recommender` still picks the card.
@available(iOS 26.0, *)
enum OnDeviceIntentParser {
    @Generable
    enum StoreKind: String {
        case dining, groceries, gas, travel, transit, rideshare, streaming, drugstore, entertainment, phone, other
    }

    @Generable
    struct Extracted {
        @Guide(description: "true only if the person is buying, paying for, or about to pay for something at a business. false for greetings, jokes, small talk, the time or weather, or questions about this app")
        var isPurchaseQuestion: Bool
        @Guide(description: "The kind of business being paid. Decide from the store, not the item: shoes at a clothing store is other, gas bought at Costco is gas, food at a grocery store is groceries.")
        var storeKind: StoreKind
        @Guide(description: "The business's name if the user named one (for example Costco, Uber, Starbucks), otherwise an empty string")
        var merchantName: String
        @Guide(description: "The amount in US dollars if the user said one, otherwise 0")
        var amount: Double
    }

    /// Which Apple model setup to use. Chosen by measurement: see tools/ai-accuracy.
    /// Looser safety filter: the default one sometimes blocked harmless questions about gas or prescriptions.
    /// Measured on 40 test questions: 36/40 vs 34/40 with the default (tools/ai-accuracy).
    nonisolated(unsafe) static var model: SystemLanguageModel = SystemLanguageModel(guardrails: .permissiveContentTransformations)

    static var isAvailable: Bool {
        if case .available = model.availability { return true }
        return false
    }

    /// Why the on-device model can't be used, in words for the user. nil when it's available.
    static var unavailableReason: String? {
        switch model.availability {
        case .available: return nil
        case .unavailable(.deviceNotEligible): return "This iPhone doesn't support Apple Intelligence"
        case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence is turned off in Settings"
        case .unavailable(.modelNotReady): return "Apple Intelligence is still downloading"
        case .unavailable: return "Apple Intelligence isn't available"
        }
    }

    private static let instructions = """
        You read short questions from someone deciding which credit card to pay with.
        Extract where they are paying. Credit card rewards depend on the type of business that charges the card,
        not on the item bought, so classify the business. Clothing, shoe, department, electronics, home and general
        stores are "other". Restaurants, cafes, bars and food delivery are "dining". Supermarkets are "groceries".
        Gas stations and EV charging are "gas". Uber and Lyft are "rideshare". Trains, buses, subways and parking
        are "transit". Flights, hotels and car rentals are "travel".
        Some messages are not about paying for anything: greetings, jokes, small talk, the time, the weather,
        or questions about this app or about you. For those, set isPurchaseQuestion to false.
        """

    /// A fresh session with the model and instructions already loaded, waiting for the next question.
    nonisolated(unsafe) private static var readySession: LanguageModelSession?

    /// Loads the model and instructions ahead of time, so the next question doesn't wait for them.
    /// Called when the Ask tab opens, and again after every answer.
    static func prewarm() {
        guard readySession == nil, isAvailable else { return }
        let session = LanguageModelSession(model: model, instructions: instructions)
        session.prewarm()
        readySession = session
    }

    static func parse(_ text: String) async throws -> ShoppingIntent {
        // A fresh session per question, so earlier questions can't change later answers.
        let session = readySession ?? LanguageModelSession(model: model, instructions: instructions)
        readySession = nil
        defer { prewarm() } // get the next session ready while the user reads this answer
        let response = try await session.respond(to: text, generating: Extracted.self,
                                                 options: GenerationOptions(samplingMode: .greedy))
        let e = response.content
        guard e.isPurchaseQuestion else {
            return ShoppingIntent(understood: false,
                                  clarifyingQuestion: "I can help you pick a card. Tell me where you're paying, like \"I'm at a grocery store\" or \"buying shoes at Nike\".")
        }
        let merchant = e.merchantName.trimmingCharacters(in: .whitespacesAndNewlines)
        return ShoppingIntent(understood: true,
                              category: RewardCategory(rawValue: e.storeKind.rawValue) ?? .other,
                              merchant: merchant.isEmpty ? nil : merchant,
                              amount: e.amount > 0 ? e.amount : nil)
    }
}

/// Tries Apple's on-device model, then falls back to offline keyword rules. Never goes online.
enum IntentReader {
    enum Source: String { case appleIntelligence = "Apple Intelligence (on device)", keywords = "Keyword rules (on device)" }

    /// Combines the AI's reading with the keyword rules.
    static func reconcile(model: ShoppingIntent, keyword: ShoppingIntent) -> ShoppingIntent {
        // Backstop: the model rarely says "not a purchase". If all it found was "everything else", with no store
        // name and no amount, and the keyword rules found nothing purchase-related either, ask instead of guessing.
        if model.understood, (model.category ?? .other) == .other, model.merchant == nil, model.amount == nil, !keyword.understood {
            return ShoppingIntent(understood: false,
                                  clarifyingQuestion: "I can help you pick a card. Tell me where you're paying, like \"I'm at a grocery store\" or \"buying shoes at Nike\".")
        }
        var intent = model
        // A merchant from CardSense's own database (Costco, Uber...) is trusted over the model's spelling.
        if let known = keyword.merchant { intent.merchant = known }
        return intent
    }

    static func read(_ text: String, knownMerchants: [String]) async -> (ShoppingIntent, Source, String?) {
        let keywordIntent = LocalIntentParser.parse(text, knownMerchants: knownMerchants)
        if #available(iOS 26.0, *) {
            if OnDeviceIntentParser.isAvailable {
                do {
                    let modelIntent = try await withTimeout(seconds: 8) { try await OnDeviceIntentParser.parse(text) }
                    // A merchant from CardSense's own database (Costco, Uber...) is trusted over the model's spelling.
                    return (reconcile(model: modelIntent, keyword: keywordIntent), .appleIntelligence, nil)
                } catch is TimedOut {
                    return (keywordIntent, .keywords, "Apple Intelligence took too long, so keyword rules were used")
                } catch {
                    return (keywordIntent, .keywords, "Apple Intelligence couldn't answer, so keyword rules were used")
                }
            }
            return (keywordIntent, .keywords, OnDeviceIntentParser.unavailableReason)
        }
        return (keywordIntent, .keywords, "Apple Intelligence needs iOS 26 or later")
    }
}

struct TimedOut: Error {}

/// Runs `work`, giving up after `seconds` so a slow or stuck model never leaves the user waiting.
/// Returns as soon as either finishes, without waiting for a stuck call to end.
func withTimeout<T: Sendable>(seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    let gate = FirstResultGate<T>()
    return try await withCheckedThrowingContinuation { continuation in
        gate.set(continuation)
        Task {
            do { gate.finish(.success(try await work())) } catch { gate.finish(.failure(error)) }
        }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            gate.finish(.failure(TimedOut()))
        }
    }
}

/// Resumes the continuation exactly once, with whichever result arrives first.
private final class FirstResultGate<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    func set(_ c: CheckedContinuation<T, Error>) { lock.lock(); continuation = c; lock.unlock() }

    func finish(_ result: Result<T, Error>) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(with: result)
    }
}
