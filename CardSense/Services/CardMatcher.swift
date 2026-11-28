import Foundation

/// Identifies a card product from free text: a Plaid account name, or text read off the card by the camera.
enum CardMatcher {
    private static let stopwords: Set<String> = ["card", "credit", "the", "of", "and", "from", "by"]

    /// Removes every digit, so card numbers, expiry dates and CVVs never get past the scanner.
    static func redactNumbers(_ text: String) -> String {
        String(text.map { $0.isNumber ? " " : $0 })
    }

    static func tokens(_ s: String) -> Set<String> {
        let words = s.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { $0.count > 1 && !stopwords.contains($0) }
        return Set(words)
    }

    struct Match: Equatable {
        let product: CardProduct
        let score: Double
    }

    static func match(text: String, catalog: [CardProduct], threshold: Double = 0.6) -> [Match] {
        let found = tokens(redactNumbers(text))
        guard !found.isEmpty else { return [] }

        return catalog.compactMap { product -> Match? in
            let issuerTokens = tokens(product.issuer)
            let issuerHit = !issuerTokens.isEmpty && !issuerTokens.isDisjoint(with: found)
            let names = [product.name] + (product.aliases ?? [])
            let nameScore = names.map { name -> Double in
                let t = tokens(name).subtracting(issuerTokens)
                guard !t.isEmpty else { return 0 }
                return Double(t.intersection(found).count) / Double(t.count)
            }.max() ?? 0
            let score = nameScore * 0.8 + (issuerHit ? 0.2 : 0)
            return score >= threshold ? Match(product: product, score: score) : nil
        }
        .sorted { $0.score > $1.score }
    }
}
