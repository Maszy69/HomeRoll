import Foundation

actor ImmichFixture {
    enum Phase: Equatable { case initial, partial, reconciled }

    static let server = URL(string: "https://immich.example")!
    static let owner = "00000000-0000-4000-8000-000000000001"
    static let pizza = "00000000-0000-4000-8000-000000000011"
    static let pasta = "00000000-0000-4000-8000-000000000012"
    static let redCar = "00000000-0000-4000-8000-000000000013"
    private let fixtureDirectory = URL(fileURLWithPath: "ci/semantic/catalog", isDirectory: true)
    private let token = UUID().uuidString
    private var phase = Phase.initial
    private(set) var previews = 0

    func source() -> SemanticImmichSource {
        SemanticImmichSource(server: Self.server, token: token) { request in try await self.read(request) }
    }

    func setPhase(_ next: Phase) { phase = next }

    private func read(_ request: URLRequest) throws -> Data {
        guard let url = request.url, url.host == Self.server.host, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)" else {
            throw FixtureError.unexpectedRequest
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        switch url.path {
        case "/api/users/me":
            return try JSONSerialization.data(withJSONObject: ["id": Self.owner])
        case "/api/timeline/buckets":
            let months: [[String: Any]] = [
                ["timeBucket": "2024-03-01", "count": phase == .partial ? 2 : 1],
                ["timeBucket": "2024-02-01", "count": 1],
                ["timeBucket": "2024-01-01", "count": 1]
            ]
            return try JSONSerialization.data(withJSONObject: months)
        case "/api/timeline/bucket":
            guard value("visibility") == "timeline", value("withPartners") == "false" else {
                throw FixtureError.unexpectedRequest
            }
            switch value("timeBucket") {
            case "2024-03-01": return try month(phase == .initial ? Self.pizza : Self.pasta)
            case "2024-02-01": return try month(Self.pizza, malformed: true)
            case "2024-01-01": return try month(Self.redCar)
            default: throw FixtureError.unexpectedRequest
            }
        case "/api/assets/\(Self.pizza)/thumbnail":
            return try preview("pizza-margherita.jpg", size: value("size"), edited: value("edited"))
        case "/api/assets/\(Self.pasta)/thumbnail":
            return try preview("pasta-red-sauce.jpg", size: value("size"), edited: value("edited"))
        case "/api/assets/\(Self.redCar)/thumbnail":
            return try preview("car-ferrari.jpg", size: value("size"), edited: value("edited"))
        default:
            throw FixtureError.unexpectedRequest
        }
    }

    private func month(_ id: String, malformed: Bool = false) throws -> Data {
        let response: [String: Any] = [
            "id": [id], "isImage": malformed ? [] : [true],
            "fileCreatedAt": ["2024-02-01T12:00:00.000Z"], "thumbhash": ["revision-" + id],
            "ownerId": [Self.owner], "visibility": ["timeline"], "isTrashed": [false]
        ]
        return try JSONSerialization.data(withJSONObject: response)
    }

    private func preview(_ file: String, size: String?, edited: String?) throws -> Data {
        guard size == "preview", edited == "true" else { throw FixtureError.unexpectedRequest }
        previews += 1
        return try Data(contentsOf: fixtureDirectory.appendingPathComponent(file))
    }

    enum FixtureError: Error { case unexpectedRequest }
}
