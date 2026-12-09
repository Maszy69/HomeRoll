import CryptoKit
import Foundation

struct SemanticImmichSource: Sendable {
    let server: URL
    private let token: String
    private let read: @Sendable (URLRequest) async throws -> Data

    @MainActor
    init?() {
        guard let server = ImmichClient.shared.baseURL, let token = ImmichClient.shared.token else { return nil }
        self.init(server: server, token: token)
    }

    init(server: URL, token: String, read: @escaping @Sendable (URLRequest) async throws -> Data = { request in
        try await ImmichClient.shared.semanticRead(request)
    }) {
        self.server = server
        self.token = token
        self.read = read
    }

    struct Month: Sendable {
        let photos: [SemanticIndex.Photo]
        let isComplete: Bool
    }

    private struct BucketPhotos: Decodable {
        let id: [String]
        let isImage: [Bool]
        let fileCreatedAt: [String]
        let thumbhash: [String?]?
        let ownerId: [String?]?
        let visibility: [String?]?
        let isTrashed: [Bool?]?
        let isFavorite: [Bool?]?
        let localOffsetHours: [Double?]?
        let ratio: [Double?]?
        let livePhotoVideoId: [String?]?
    }

    private struct AccountID: Decodable { let id: String }

    var sessionFingerprint: String {
        SHA256.hash(data: Data("\(server.absoluteString)\n\(token)".utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    func account() async throws -> String {
        let data = try await get("users/me", stage: .account)
        guard let account = try? JSONDecoder().decode(AccountID.self, from: data),
              !account.id.isEmpty else { throw SourceError.invalidAccount }
        return account.id
    }

    func buckets() async throws -> [TimeBucket] {
        let data = try await get("timeline/buckets", stage: .inventory, query: Self.timelineQuery)
        guard let buckets = try? JSONDecoder().decode([TimeBucket].self, from: data),
              Set(buckets.map(\.id)).count == buckets.count,
              buckets.allSatisfy({ $0.count >= 0 && $0.monthDate != .distantPast }) else {
            throw SourceError.invalidInventory
        }
        return buckets.sorted { $0.monthDate > $1.monthDate }
    }

    func photos(in bucket: TimeBucket, owner: String) async throws -> Month {
        let data = try await get("timeline/bucket", stage: .month,
                                 query: Self.timelineQuery + [.init(name: "timeBucket", value: bucket.id)])
        guard let columns = try? JSONDecoder().decode(BucketPhotos.self, from: data) else { throw SourceError.invalidMonth }
        let count = columns.id.count
        guard Set(columns.id).count == count, columns.id.allSatisfy({ UUID(uuidString: $0) != nil }),
              columns.isImage.count == count, columns.fileCreatedAt.count == count,
              aligned(columns.thumbhash, count), aligned(columns.ownerId, count),
              aligned(columns.visibility, count), aligned(columns.isTrashed, count),
              aligned(columns.isFavorite, count), aligned(columns.ratio, count),
              aligned(columns.livePhotoVideoId, count), aligned(columns.localOffsetHours, count) else {
            throw SourceError.invalidMonth
        }

        let encoder = JSONEncoder()
        var photos: [(date: Date, photo: SemanticIndex.Photo)] = []
        for index in columns.id.indices where columns.isImage[index] {
            try Task.checkCancellation()
            let id = columns.id[index]
            guard columns.ownerId.map({ $0[index] == owner }) ?? true,
                  columns.visibility.map({ $0[index] == "timeline" }) ?? true,
                  columns.isTrashed.map({ $0[index] == false }) ?? true,
                  let revision = columns.thumbhash?[index], !revision.isEmpty else { continue }
            let utc = DateParsing.wallClock(columns.fileCreatedAt[index]) ?? .distantPast
            let date = utc.addingTimeInterval((columns.localOffsetHours?[index] ?? 0) * 3600)
            let asset = Asset(id: id, isImage: true, isFavorite: columns.isFavorite?[index] ?? false,
                              date: date, ratio: columns.ratio?[index] ?? 1, durationMs: nil,
                              livePhotoVideoId: columns.livePhotoVideoId?[index], city: nil, country: nil)
            photos.append((date, SemanticIndex.Photo(id: id, revision: revision, metadata: try encoder.encode(asset))))
        }
        return Month(photos: photos.sorted { $0.date > $1.date }.map(\.photo),
                     isComplete: count == bucket.count && columns.thumbhash != nil)
    }

    private func aligned<T>(_ column: [T]?, _ count: Int) -> Bool { column.map { $0.count == count } ?? true }

    func preview(_ photo: SemanticIndex.Photo) async throws -> Data {
        try Task.checkCancellation()
        if ImageCache.shared.hash(photo.id) == photo.revision,
           let cached = OfflineStore.shared.data(.preview, photo.id) ?? OfflineStore.shared.data(.thumbnail, photo.id) {
            return cached
        }
        return try await get("assets/\(photo.id)/thumbnail", stage: .preview, query: [
            .init(name: "size", value: "preview"), .init(name: "edited", value: "true"),
            .init(name: "v", value: photo.revision)
        ])
    }

    private func get(_ path: String, stage: Stage, query: [URLQueryItem] = []) async throws -> Data {
        try Task.checkCancellation()
        guard var components = URLComponents(url: server.appendingPathComponent("api/" + path), resolvingAgainstBaseURL: false) else {
            throw SourceError.url
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw SourceError.url }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let data = try await read(request)
            try Task.checkCancellation()
            return data
        } catch APIError.http(let status, _) {
            throw SourceError.http(stage, status)
        }
    }

    private static let timelineQuery = [
        URLQueryItem(name: "visibility", value: "timeline"),
        URLQueryItem(name: "withStacked", value: "true"),
        URLQueryItem(name: "withPartners", value: "false")
    ]

    enum SourceError: Error {
        case http(Stage, Int)
        case url
        case invalidAccount
        case invalidInventory
        case invalidMonth
    }

    enum Stage: Sendable {
        case account, inventory, month, preview

        var title: String {
            switch self {
            case .account: "Vérification du compte Immich"
            case .inventory: "Lecture de la liste des mois Immich"
            case .month: "Lecture d’un mois Immich"
            case .preview: "Téléchargement d’un aperçu Immich"
            }
        }
    }
}
