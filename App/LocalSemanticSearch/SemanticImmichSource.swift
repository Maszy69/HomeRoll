import CryptoKit
import Foundation

struct SemanticImmichSource: Sendable {
    let server: URL
    private let token: String

    @MainActor
    init?() {
        guard let server = ImmichClient.shared.baseURL, let token = ImmichClient.shared.token else { return nil }
        self.server = server
        self.token = token
    }

    var sessionFingerprint: String {
        SHA256.hash(data: Data("\(server.absoluteString)\n\(token)".utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    func account() async throws -> String {
        try JSONDecoder().decode(UserDTO.self, from: await get("users/me")).id
    }

    func buckets() async throws -> [TimeBucket] {
        let data = try await get("timeline/buckets", query: Self.timelineQuery)
        let buckets = try JSONDecoder().decode([TimeBucket].self, from: data)
        guard Set(buckets.map(\.id)).count == buckets.count,
              buckets.allSatisfy({ $0.count >= 0 && $0.monthDate != .distantPast }) else {
            throw SourceError.incompleteTimeline
        }
        return buckets.sorted { $0.monthDate > $1.monthDate }
    }

    func photos(in bucket: TimeBucket, owner: String) async throws -> [SemanticIndex.Photo] {
        let data = try await get("timeline/bucket", query: Self.timelineQuery + [.init(name: "timeBucket", value: bucket.id)])
        let columns = try JSONDecoder().decode(BucketColumns.self, from: data)
        let count = columns.id.count
        guard count == bucket.count, Set(columns.id).count == count,
              columns.isImage.count == count, columns.fileCreatedAt.count == count,
              columns.ratio.count == count, columns.isFavorite.count == count,
              columns.livePhotoVideoId.count == count,
              columns.thumbhash.map({ $0.count == count }) ?? true,
              columns.localOffsetHours.map({ $0.count == count }) ?? true,
              columns.ownerId.map({ $0.count == count }) ?? true else { throw SourceError.incompleteTimeline }

        let encoder = JSONEncoder()
        var photos: [(date: Date, photo: SemanticIndex.Photo)] = []
        for index in columns.id.indices where columns.isImage[index] {
            try Task.checkCancellation()
            let id = columns.id[index]
            guard UUID(uuidString: id) != nil,
                  columns.ownerId.map({ $0[index] == owner }) ?? true,
                  let revision = columns.thumbhash?[index], !revision.isEmpty else { continue }
            let utc = DateParsing.wallClock(columns.fileCreatedAt[index]) ?? .distantPast
            let date = utc.addingTimeInterval((columns.localOffsetHours?[index] ?? 0) * 3600)
            let asset = Asset(id: id, isImage: true, isFavorite: columns.isFavorite[index],
                              date: date, ratio: columns.ratio[index] ?? 1, durationMs: nil,
                              livePhotoVideoId: columns.livePhotoVideoId[index], city: nil, country: nil)
            photos.append((date, SemanticIndex.Photo(id: id, revision: revision, metadata: try encoder.encode(asset))))
        }
        return photos.sorted { $0.date > $1.date }.map(\.photo)
    }

    func preview(_ photo: SemanticIndex.Photo) async throws -> Data {
        try Task.checkCancellation()
        if ImageCache.shared.hash(photo.id) == photo.revision,
           let cached = OfflineStore.shared.data(.preview, photo.id) ?? OfflineStore.shared.data(.thumbnail, photo.id) {
            return cached
        }
        return try await get("assets/\(photo.id)/thumbnail", query: [
            .init(name: "size", value: "preview"), .init(name: "edited", value: "true"),
            .init(name: "v", value: photo.revision)
        ])
    }

    private func get(_ path: String, query: [URLQueryItem] = []) async throws -> Data {
        try Task.checkCancellation()
        guard var components = URLComponents(url: server.appendingPathComponent("api/" + path), resolvingAgainstBaseURL: false) else {
            throw SourceError.url
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw SourceError.url }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data = try await ImmichClient.shared.semanticRead(request)
        try Task.checkCancellation()
        return data
    }

    private static let timelineQuery = [
        URLQueryItem(name: "visibility", value: "timeline"),
        URLQueryItem(name: "withStacked", value: "true"),
        URLQueryItem(name: "withPartners", value: "false")
    ]

    enum SourceError: Error {
        case url
        case incompleteTimeline
    }
}
