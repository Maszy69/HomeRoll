import Foundation

private enum IndexCheckError: Error { case expected(String) }

private func expect(_ result: Bool, _ description: String) throws {
    if !result { throw IndexCheckError.expected(description) }
}

func checkPersistentIndex() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let server = URL(string: "https://immich.example")!
    let scope = SemanticScope(server: server, account: "account-a", model: "model-a")
    let jan = "2024-01-01"
    let feb = "2024-02-01"
    let first = SemanticIndex.Photo(id: "first", revision: "a1", metadata: Data("first".utf8))
    let second = SemanticIndex.Photo(id: "second", revision: "b1", metadata: Data("second".utf8))
    let newest = SemanticIndex.Photo(id: "newest", revision: "c1", metadata: Data("newest".utf8))
    let vector = try SemanticVector([1] + Array(repeating: 0, count: MobileCLIPS2.dimensions - 1))
    let opposite = try SemanticVector([-1] + Array(repeating: 0, count: MobileCLIPS2.dimensions - 1))

    let firstOpen = try SemanticIndex(directory: root, scope: scope)
    try await firstOpen.save(first, bucket: jan, vector: vector)
    try await firstOpen.save(second, bucket: jan, vector: opposite)

    let reopened = try SemanticIndex(directory: root, scope: scope)
    try expect(try await reopened.count() == 2, "committed rows survive reopening")
    let unchanged = try await reopened.reconcile(bucket: jan, revisions: [first.id: first.revision, second.id: second.revision])
    try expect(unchanged == [first.id, second.id], "unchanged images are reused")
    let ranked = try await reopened.search(vector, limit: 1)
    try expect(ranked.map(\.id) == [first.id] && ranked.first?.metadata == first.metadata, "rank by similarity and preserve metadata")
    let cached = try await reopened.search(vector, limit: 1) { id, hash in id == second.id && hash == second.revision }
    try expect(cached.map(\.id) == [second.id], "preview availability filters before Top K")

    let edited = SemanticIndex.Photo(id: first.id, revision: "a2", metadata: first.metadata)
    let complete = try await reopened.reconcile(bucket: jan, revisions: [edited.id: edited.revision, newest.id: newest.revision])
    try expect(complete.isEmpty, "changed assets need encoding again")
    try expect(try await reopened.count() == 0, "deleted and superseded embeddings disappear")
    try await reopened.save(edited, bucket: jan, vector: vector)
    try await reopened.save(newest, bucket: feb, vector: opposite)
    try await reopened.retainBuckets([feb])
    try expect(try await reopened.search(vector, limit: 2).map(\.id) == [newest.id], "removed buckets are pruned")

    let isolated = [
        SemanticScope(server: URL(string: "https://other.example")!, account: "account-a", model: "model-a"),
        SemanticScope(server: server, account: "account-b", model: "model-a"),
        SemanticScope(server: server, account: "account-a", model: "model-b")
    ]
    for other in isolated {
        let index = try SemanticIndex(directory: root, scope: other)
        try expect(try await index.count() == 0, "server, account and model isolation")
        try await index.save(first, bucket: jan, vector: vector)
    }

    let write = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        try await reopened.save(first, bucket: jan, vector: vector)
    }
    do {
        try await write.value
        throw IndexCheckError.expected("cancelled write throws")
    } catch is CancellationError {}
    try expect(try await reopened.count() == 1, "cancelled write leaves durable state intact")
    try await reopened.remove(newest.id)
    try expect(try await reopened.count() == 0, "a local removal immediately hides the asset")
    try await reopened.save(first, bucket: jan, vector: vector)
    try await reopened.clear()
    try expect(try await firstOpen.count() == 0, "clear removes embeddings from all open handles")
    for other in isolated {
        let index = try SemanticIndex(directory: root, scope: other)
        try expect(try await index.count() == 1, "clear is scoped to one database")
    }
    print("Persistent index checks passed (reopen, change, delete, isolation, cancellation, offline filter and clear).")
}
