import Foundation

// The integration executable uses the production semantic sources and a loopback server.
// The media cache is empty in this harness and no HomeRoll account is configured.
enum APIError: Error { case http(Int, String) }

struct ImmichClient: Sendable {
    static let shared = Self()
    let baseURL: URL? = nil
    let token: String? = nil

    func semanticRead(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw APIError.http(status, "Fixture preview") }
        return data
    }
}

struct ImageCache: Sendable {
    static let shared = Self()
    func hash(_ id: String) -> String? { nil }
    func setHash(_ id: String, _ hash: String?, video: Bool) {}
}

struct OfflineStore: Sendable {
    static let shared = Self()
    enum Kind { case preview, thumbnail }
    func data(_ kind: Kind, _ id: String) -> Data? { nil }
    func has(_ kind: Kind, _ id: String) -> Bool { false }
}
