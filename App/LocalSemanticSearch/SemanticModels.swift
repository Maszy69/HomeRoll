import CoreML
import CryptoKit
import Foundation

struct SemanticModels: Sendable {
    let manifest: Manifest
    let directory: URL

    struct Manifest: Decodable, Sendable {
        let id: String
        let files: [File]

        struct File: Decodable, Sendable {
            let path: String
            let url: URL
            let sha256: String
        }
    }

    init(root: URL, manifest: Manifest? = nil) throws {
        if let manifest {
            self.manifest = manifest
        } else {
            guard let manifestURL = Bundle.main.url(forResource: "SemanticModel", withExtension: "json") else {
                throw ModelError.manifest
            }
            self.manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifestURL))
        }
        directory = root.appendingPathComponent("models", isDirectory: true).appendingPathComponent(self.manifest.id, isDirectory: true)
    }

    var installed: Bool { FileManager.default.fileExists(atPath: directory.path) }

    func install(progress: @Sendable (Int, Int) async -> Void) async throws {
        guard !installed else { return }
        let files = FileManager.default
        var staging = directory.deletingLastPathComponent().appendingPathComponent(".installing", isDirectory: true)
        if files.fileExists(atPath: staging.path) { try files.removeItem(at: staging) }
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try staging.setResourceValues(values)

        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 300
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        for (index, item) in manifest.files.enumerated() {
            try Task.checkCancellation()
            let (temporary, response) = try await session.download(from: item.url)
            defer { try? files.removeItem(at: temporary) }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw ModelError.download }
            guard try Self.digest(temporary) == item.sha256 else { throw ModelError.checksum }
            let target = staging.appendingPathComponent(item.path)
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.moveItem(at: temporary, to: target)
            await progress(index + 1, manifest.files.count)
        }
        for kind in ["image", "text"] {
            try Task.checkCancellation()
            let package = staging.appendingPathComponent("mobileclip_s2_\(kind).mlpackage")
            let compiled = try await MLModel.compileModel(at: package)
            defer { try? files.removeItem(at: compiled) }
            try Task.checkCancellation()
            try files.moveItem(at: compiled, to: staging.appendingPathComponent("mobileclip_s2_\(kind).mlmodelc"))
            try files.removeItem(at: package)
        }
        try Task.checkCancellation()
        try files.moveItem(at: staging, to: directory)
    }

    func load() throws -> MobileCLIPS2 {
        try Task.checkCancellation()
        let tokenizer = try CLIPTokenizer(vocabularyURL: directory.appendingPathComponent("vocab.json"),
                                          mergesURL: directory.appendingPathComponent("merges.txt"))
        return try MobileCLIPS2(
            imageModelURL: directory.appendingPathComponent("mobileclip_s2_image.mlmodelc"),
            textModelURL: directory.appendingPathComponent("mobileclip_s2_text.mlmodelc"),
            tokenizer: tokenizer
        )
    }

    private static func digest(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    enum ModelError: Error {
        case manifest
        case download
        case checksum
    }
}
