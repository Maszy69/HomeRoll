import Foundation
import XCTest
@testable import HomeRoll

final class SemanticImmichIntegrationTests: XCTestCase {
    func testInstallsModelAndIndexesImmichThroughPartialMonth() async throws {
        let server = try XCTUnwrap(URL(string: "http://127.0.0.1:29864"))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundledManifest = try SemanticModels(root: root).manifest
        let manifest = SemanticModels.Manifest(id: bundledManifest.id, files: bundledManifest.files.map { file in
            .init(path: file.path, url: server.appendingPathComponent("models/" + file.path), sha256: file.sha256)
        })
        let library = SemanticLibrary(root: root, modelManifest: manifest)
        let source = SemanticImmichSource(server: server, token: UUID().uuidString)
        let progress = ProgressLog()
        let pizza = "00000000-0000-4000-8000-000000000011"
        let pasta = "00000000-0000-4000-8000-000000000012"
        let redCar = "00000000-0000-4000-8000-000000000013"

        try await library.install { _, _ in }
        let installed = try await library.installed()
        XCTAssertTrue(installed)

        try await library.scan(source) { await progress.add($0) }
        let initialCount = try await library.indexCount(source)
        XCTAssertEqual(initialCount, 2)
        let initialProgress = await progress.latest
        XCTAssertEqual(initialProgress?.unreadableMonths, 1)
        XCTAssertEqual(initialProgress?.visitedBuckets, 3)
        let initialFood = try await library.search("pizza", source: source, offlineAssets: nil)
        XCTAssertEqual(initialFood.first?.id, pizza)
        let initialCars = try await library.search("voiture rouge", source: source, offlineAssets: nil)
        XCTAssertEqual(initialCars.first?.id, redCar)

        try await switchFixture("partial", server: server)
        try await library.scan(source) { await progress.add($0) }
        let partialCount = try await library.indexCount(source)
        XCTAssertEqual(partialCount, 3, "The partial inventory adds rows and preserves the absent row.")
        let partial = await progress.latest
        XCTAssertEqual(partial?.incompleteMonths, 1)
        XCTAssertEqual(partial?.unreadableMonths, 1)
        let interimFood = try await library.search("nourriture", source: source, offlineAssets: nil)
        XCTAssertEqual(Set(interimFood.prefix(2).map(\.id)), [pizza, pasta])

        try await switchFixture("reconciled", server: server)
        let reopened = SemanticLibrary(root: root, modelManifest: manifest)
        try await reopened.scan(source) { _ in }
        let finalCount = try await reopened.indexCount(source)
        XCTAssertEqual(finalCount, 2)
        let finalAssets = try await reopened.search("nourriture", source: source, offlineAssets: nil)
        XCTAssertEqual(Set(finalAssets.map(\.id)), [pasta, redCar])
    }

    private func switchFixture(_ phase: String, server: URL) async throws {
        let (_, response) = try await URLSession.shared.data(from: server.appendingPathComponent("fixture/" + phase))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }
}

private actor ProgressLog {
    private(set) var latest: SemanticLibrary.Progress?
    func add(_ progress: SemanticLibrary.Progress) { latest = progress }
}
