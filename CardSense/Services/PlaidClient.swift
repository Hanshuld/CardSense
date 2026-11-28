import Foundation

struct PlaidAccount: Codable, Identifiable, Hashable {
    let accountID: String
    let name: String
    let officialName: String?
    let mask: String?
    let type: String
    let subtype: String?

    var id: String { accountID }
    var bestName: String { officialName ?? name }

    enum CodingKeys: String, CodingKey {
        case accountID = "account_id", name, officialName = "official_name", mask, type, subtype
    }
}

struct PlaidTransaction: Codable, Hashable {
    let transactionID: String
    let accountID: String
    let amount: Double
    let date: String
    let merchantName: String?
    let name: String
    let categoryPrimary: String?
    let categoryDetailed: String?

    enum CodingKeys: String, CodingKey {
        case transactionID = "transaction_id", accountID = "account_id", amount, date
        case merchantName = "merchant_name", name, categoryPrimary = "category_primary", categoryDetailed = "category_detailed"
    }
}

/// Talks to the small CardSense server in backend/plaid_server.py, which holds the Plaid keys.
/// Plaid secrets must never ship inside the app.
struct PlaidClient {
    static let baseURLKey = "plaidBackendURL"
    static let defaultBaseURL = "http://localhost:8787"

    let baseURL: URL

    init(baseURL: URL? = nil) {
        let raw = UserDefaults.standard.string(forKey: Self.baseURLKey) ?? Self.defaultBaseURL
        self.baseURL = baseURL ?? URL(string: raw) ?? URL(string: Self.defaultBaseURL)!
    }

    enum PlaidError: LocalizedError {
        case unreachable(String), server(String)
        var errorDescription: String? {
            switch self {
            case .unreachable(let host): "Couldn't reach the CardSense Plaid server at \(host). Start backend/plaid_server.py, or add your card from the list instead."
            case .server(let msg): "The Plaid server reported an error: \(msg)"
            }
        }
    }

    /// Sandbox only: links a Plaid test bank without the Link UI. Production would open Plaid Link instead.
    func connectSandbox() async throws {
        _ = try await request("sandbox/connect", method: "POST")
    }

    func accounts() async throws -> [PlaidAccount] {
        try JSONDecoder().decode([PlaidAccount].self, from: try await request("accounts"))
    }

    func transactions() async throws -> [PlaidTransaction] {
        try JSONDecoder().decode([PlaidTransaction].self, from: try await request("transactions"))
    }

    private func request(_ path: String, method: String = "GET") async throws -> Data {
        var req = URLRequest(url: baseURL.appendingPathComponent(path))
        req.httpMethod = method
        req.timeoutInterval = 20
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw PlaidError.unreachable(baseURL.absoluteString)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw PlaidError.server(msg ?? "HTTP \(http.statusCode)")
        }
        return data
    }
}
