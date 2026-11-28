import Foundation
import Observation

/// Holds the benefits database: bundled seed data, replaced by a validated remote feed when one is configured.
@MainActor @Observable final class BenefitsStore {
    static let refreshTaskID = "com.hanshul.cardsense.refresh"
    /// Feed location is backend config, set in Info.plist (`BenefitsFeedURL` in project.yml). Users never see or change it.
    static let feedURLInfoKey = "BenefitsFeedURL"

    private(set) var feed: BenefitsFeed
    private(set) var lastRefresh: Date?
    private(set) var lastError: String?

    init() {
        let bundled = Self.loadBundled()
        // A downloaded copy only wins if it's at least as new as the one shipped with the app,
        // so an app update that adds cards isn't hidden by an older cached feed.
        if let cached = Self.loadCached(), cached.version.compare(bundled.version, options: .numeric) != .orderedAscending {
            feed = cached
        } else {
            feed = bundled
        }
        lastRefresh = UserDefaults.standard.object(forKey: "benefitsLastRefresh") as? Date
    }

    var products: [CardProduct] { feed.cards.sorted { $0.displayName < $1.displayName } }

    func product(_ id: String) -> CardProduct? { feed.cards.first { $0.id == id } }

    enum RefreshError: LocalizedError {
        case noURL, badResponse(Int), decode(String), invalid([String])
        var errorDescription: String? {
            switch self {
            case .noURL: "No benefits feed URL is set. The app is using its built-in database."
            case .badResponse(let code): "The feed server answered with HTTP \(code)."
            case .decode(let msg): "The feed couldn't be read: \(msg)"
            case .invalid(let errors): "The feed failed validation and was ignored:\n• " + errors.prefix(5).joined(separator: "\n• ")
            }
        }
    }

    /// Downloads the remote feed, validates it, and swaps it in. A failed or invalid feed never replaces the current one.
    @discardableResult
    func refreshFromRemote() async -> Result<[FeedChange], RefreshError> {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: Self.feedURLInfoKey) as? String,
              !raw.isEmpty, let url = URL(string: raw) else {
            lastError = nil // no feed configured is normal, not an error
            return .failure(.noURL)
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return fail(.badResponse(http.statusCode))
            }
            return apply(data: data)
        } catch {
            return fail(.decode(error.localizedDescription))
        }
    }

    func apply(data: Data) -> Result<[FeedChange], RefreshError> {
        let new: BenefitsFeed
        do {
            new = try JSONDecoder().decode(BenefitsFeed.self, from: data)
        } catch {
            return fail(.decode(String(describing: error)))
        }
        let errors = FeedValidator.validate(new)
        guard errors.isEmpty else { return fail(.invalid(errors)) }

        let changes = FeedDiff.diff(old: feed, new: new)
        feed = new
        try? data.write(to: Self.cacheURL, options: .atomic)
        lastRefresh = .now
        lastError = nil
        UserDefaults.standard.set(lastRefresh, forKey: "benefitsLastRefresh")
        return .success(changes)
    }

    private func fail(_ e: RefreshError) -> Result<[FeedChange], RefreshError> {
        lastError = e.errorDescription
        return .failure(e)
    }

    // MARK: Loading

    private static var cacheURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("benefits-cache.json")
    }

    private static func loadCached() -> BenefitsFeed? {
        guard let data = try? Data(contentsOf: cacheURL),
              let feed = try? JSONDecoder().decode(BenefitsFeed.self, from: data),
              FeedValidator.validate(feed).isEmpty else { return nil }
        return feed
    }

    nonisolated static func loadBundled(bundle: Bundle = .main) -> BenefitsFeed {
        guard let url = bundle.url(forResource: "benefits", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let feed = try? JSONDecoder().decode(BenefitsFeed.self, from: data) else {
            return BenefitsFeed(version: "empty", cards: [])
        }
        return feed
    }
}
