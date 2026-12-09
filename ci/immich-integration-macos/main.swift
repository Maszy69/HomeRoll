import Foundation

private enum Assertion: Error { case failed(String) }

private func require(_ condition: Bool, _ message: String) throws {
    guard condition else { throw Assertion.failed(message) }
}

private func selectFixture(_ phase: String, server: URL) async throws {
    let (_, response) = try await URLSession.shared.data(from: server.appendingPathComponent("fixture/" + phase))
    try require((response as? HTTPURLResponse)?.statusCode == 200, "Fixture phase \(phase)")
}

private func runIntegration() async throws {
    let server = URL(string: "http://127.0.0.1:29864")!
    try require(CommandLine.arguments.count == 2, "Expected the test directory containing compiled models")
    let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let manifestURL = URL(fileURLWithPath: "Resources/SemanticModel.json")
    let manifest = try JSONDecoder().decode(SemanticModels.Manifest.self, from: Data(contentsOf: manifestURL))
    let source = SemanticImmichSource(server: server, token: UUID().uuidString)
    let library = SemanticLibrary(root: root, modelManifest: manifest)
    let pizza = "00000000-0000-4000-8000-000000000011"
    let pasta = "00000000-0000-4000-8000-000000000012"
    let redCar = "00000000-0000-4000-8000-000000000013"

    try require(try await library.installed(), "Verified Core ML encoders available")

    try await library.scan(source) { progress in
        if progress.visitedBuckets == progress.totalBuckets { print(progress) }
    }
    try require(try await library.indexCount(source) == 2, "Indexing continues past a malformed month")
    let first = try await library.search("pizza", source: source, offlineAssets: nil)
    try require(first.first?.id == pizza, "The image and text encoders retrieve the pizza")
    let cars = try await library.search("voiture rouge", source: source, offlineAssets: nil)
    try require(cars.first?.id == redCar, "French lookup retrieves the red car")

    try await selectFixture("partial", server: server)
    try await library.scan(source) { _ in }
    try require(try await library.indexCount(source) == 3, "The partial month must preserve existing rows")
    let partial = try await library.search("nourriture", source: source, offlineAssets: nil)
    try require(Set(partial.prefix(2).map(\.id)) == [pizza, pasta], "Both food photos remain searchable")

    try await selectFixture("reconciled", server: server)
    let reopened = SemanticLibrary(root: root, modelManifest: manifest)
    try await reopened.scan(source) { _ in }
    let final = try await reopened.search("nourriture", source: source, offlineAssets: nil)
    try require(Set(final.map(\.id)) == [pasta, redCar], "A complete response prunes the deleted pizza after reopening")
    print("Immich fixture integration passed: 2 → 3 → 2 embeddings, including French retrieval.")
}

do {
    try await runIntegration()
} catch {
    FileHandle.standardError.write(Data("Immich integration failed: \(error)\n".utf8))
    exit(EXIT_FAILURE)
}
