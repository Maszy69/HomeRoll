import Foundation

actor SemanticLibrary {
    static let shared = SemanticLibrary()

    struct Progress: Sendable {
        let indexed: Int
        let visitedBuckets: Int
        let totalBuckets: Int
        let failedPreviews: Int
        let incompleteMonths: Int
        let unreadableMonths: Int
    }

    private struct Account {
        let session: String
        let scope: SemanticScope
        let index: SemanticIndex
    }

    private static let bookmarkKey = "localAI.verifiedAccount"
    private var account: Account?
    private var model: MobileCLIPS2?
    private var invalidated: Set<String> = []
    private var scanning = false
    private var installing = false

    private let root: URL
    private let modelManifest: SemanticModels.Manifest?

    init(root: URL = URL.applicationSupportDirectory.appendingPathComponent("LocalSemanticSearch", isDirectory: true),
         modelManifest: SemanticModels.Manifest? = nil) {
        self.root = root
        self.modelManifest = modelManifest
    }

    private func modelFiles() throws -> SemanticModels { try SemanticModels(root: root, manifest: modelManifest) }

    func installed() throws -> Bool { try modelFiles().installed }

    func install(progress: @Sendable (Int, Int) async -> Void) async throws {
        while installing { try await Task.sleep(for: .milliseconds(150)) }
        try Task.checkCancellation()
        installing = true
        defer { installing = false }
        try await modelFiles().install(progress: progress)
    }

    func releaseModel() { model = nil }

    func disconnect() {
        account = nil
        invalidated = []
        model = nil
    }

    func indexCount(_ source: SemanticImmichSource) async throws -> Int {
        let account = try await bind(source)
        return try await account.index.count()
    }

    func scan(_ source: SemanticImmichSource, progress: @Sendable (Progress) async -> Void) async throws {
        while scanning { try await Task.sleep(for: .milliseconds(150)) }
        scanning = true
        defer { scanning = false }
        let account = try await bind(source, refresh: true)
        try check(account)
        invalidated = []
        let buckets = try await source.buckets()
        try check(account)
        try await account.index.retainBuckets(Set(buckets.map(\.id)))
        var failed = 0
        var visited = 0
        var incomplete = 0
        var unreadable = 0
        var saved = 0
        func report(visited: Int, failed: Int, incomplete: Int, unreadable: Int) async throws {
            let indexed = try await account.index.count()
            await progress(Progress(indexed: indexed, visitedBuckets: visited, totalBuckets: buckets.count,
                                    failedPreviews: failed, incompleteMonths: incomplete, unreadableMonths: unreadable))
        }
        try await report(visited: visited, failed: failed, incomplete: incomplete, unreadable: unreadable)
        for bucket in buckets {
            try check(account)
            let month: SemanticImmichSource.Month
            do {
                month = try await source.photos(in: bucket, owner: account.scope.account)
            } catch SemanticImmichSource.SourceError.invalidMonth {
                unreadable += 1
                visited += 1
                try await report(visited: visited, failed: failed, incomplete: incomplete, unreadable: unreadable)
                continue
            } catch SemanticImmichSource.SourceError.http(.month, 404) {
                incomplete += 1
                visited += 1
                try await report(visited: visited, failed: failed, incomplete: incomplete, unreadable: unreadable)
                continue
            }
            try check(account)
            if !month.isComplete { incomplete += 1 }
            let revisions = Dictionary(uniqueKeysWithValues: month.photos.map { ($0.id, $0.revision) })
            let complete = try await account.index.reconcile(bucket: bucket.id, revisions: revisions, isComplete: month.isComplete)
            for photo in month.photos where !complete.contains(photo.id) && !invalidated.contains(photo.id) {
                try check(account)
                do {
                    let preview = try await source.preview(photo)
                    try check(account)
                    guard !invalidated.contains(photo.id) else { continue }
                    guard preview.count <= 8 * 1024 * 1024 else { throw MobileCLIPS2.EmbeddingError.invalidImage }
                    let encoder = try encoder()
                    try check(account)
                    let vector = try encoder.encodeImage(preview)
                    try check(account)
                    try await account.index.save(photo, bucket: bucket.id, vector: vector)
                    try Task.checkCancellation()
                    saved += 1
                    if saved == 1 || saved.isMultiple(of: 8) {
                        try await report(visited: visited, failed: failed, incomplete: incomplete, unreadable: unreadable)
                    }
                } catch SemanticImmichSource.SourceError.http(.preview, let status) where [403, 404, 410].contains(status) {
                    failed += 1
                } catch MobileCLIPS2.EmbeddingError.invalidImage {
                    failed += 1
                }
                try await Task.sleep(for: .milliseconds(120))
            }
            visited += 1
            try await report(visited: visited, failed: failed, incomplete: incomplete, unreadable: unreadable)
        }
    }

    func search(_ query: String, source: SemanticImmichSource, offlineAssets: [Asset]?) async throws -> [Asset] {
        let account = try await bind(source)
        try check(account)
        let encoder = try encoder()
        try check(account)
        let vector = try encoder.encodeText(query)
        try check(account)
        let forbidden = invalidated
        let visible = offlineAssets.map { assets in
            Set(assets.lazy.filter { $0.isImage && !$0.isHidden && !$0.isLocked && $0.trashedAt == nil }.map(\.id))
        }
        let found = try await account.index.search(vector, limit: 36) { id, revision in
            guard !forbidden.contains(id) else { return false }
            let hash = ImageCache.shared.hash(id)
            if let visible {
                return visible.contains(id) && hash == revision &&
                    (OfflineStore.shared.has(.thumbnail, id) || OfflineStore.shared.has(.preview, id))
            }
            return hash == nil || hash == revision
        }
        try check(account)
        let decoder = JSONDecoder()
        return found.filter { !invalidated.contains($0.id) }.compactMap { try? decoder.decode(Asset.self, from: $0.metadata) }
    }

    func remove(_ id: String, source: SemanticImmichSource) async {
        let session = source.sessionFingerprint
        if let account, account.session == session {
            invalidated.insert(id)
            try? await account.index.remove(id)
        } else if let scope = try? lastVerifiedScope(source),
                  FileManager.default.fileExists(atPath: indexDirectory.appendingPathComponent(scope.fileName).path),
                  let index = try? SemanticIndex(directory: indexDirectory, scope: scope) {
            try? await index.remove(id)
        }
    }

    func clear(_ source: SemanticImmichSource) async throws {
        while scanning { try await Task.sleep(for: .milliseconds(150)) }
        let account = try await bind(source)
        try check(account)
        try await account.index.clear()
    }

    private var indexDirectory: URL { root.appendingPathComponent("indexes", isDirectory: true) }

    private func encoder() throws -> MobileCLIPS2 {
        if let model { return model }
        let loaded: MobileCLIPS2
        do { loaded = try modelFiles().load() }
        catch is CancellationError { throw CancellationError() }
        catch { throw AccessError.model }
        try Task.checkCancellation()
        model = loaded
        return loaded
    }

    private func bind(_ source: SemanticImmichSource, refresh: Bool = false) async throws -> Account {
        try Task.checkCancellation()
        let session = source.sessionFingerprint
        if let account, account.session == session, !refresh { return account }
        let scope: SemanticScope
        do {
            let id = try await source.account()
            try Task.checkCancellation()
            guard !id.isEmpty else { throw AccessError.unverified }
            scope = try makeScope(server: source.server, account: id)
            UserDefaults.standard.set(["session": session, "account": id], forKey: Self.bookmarkKey)
        } catch let error as URLError where !refresh && Self.allowsOffline(error) {
            scope = try lastVerifiedScope(source)
        }
        if let account, account.session == session, account.scope.fileName == scope.fileName { return account }
        try Task.checkCancellation()
        let index = try SemanticIndex(directory: indexDirectory, scope: scope)
        invalidated = []
        let next = Account(session: session, scope: scope, index: index)
        account = next
        return next
    }

    private func check(_ bound: Account) throws {
        try Task.checkCancellation()
        guard account?.index === bound.index else { throw AccessError.unverified }
    }

    private static func allowsOffline(_ error: URLError) -> Bool {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: true
        default: false
        }
    }

    private func lastVerifiedScope(_ source: SemanticImmichSource) throws -> SemanticScope {
        let bookmark = UserDefaults.standard.dictionary(forKey: Self.bookmarkKey)
        guard bookmark?["session"] as? String == source.sessionFingerprint,
              let id = bookmark?["account"] as? String else { throw AccessError.unverified }
        return try makeScope(server: source.server, account: id)
    }

    private func makeScope(server: URL, account: String) throws -> SemanticScope {
        try SemanticScope(server: server, account: account, model: modelFiles().manifest.id)
    }

    enum AccessError: Error { case unverified, model }
}
