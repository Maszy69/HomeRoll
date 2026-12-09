import Foundation

struct TestImage: Decodable {
    let id: String
    let file: String
    let labels: [String]
}

struct TestQuery {
    let label: String
    let english: String
    let french: String
    let minimumEnglishHits: Int
}

enum BenchmarkError: Error {
    case usage
    case invalidCorpus
    case tokenizerRegression(String)
    case rankingRegression
}

func milliseconds(since start: ContinuousClock.Instant) -> Double {
    let elapsed = start.duration(to: .now).components
    return Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
}

func checkTokenizer(_ tokenizer: CLIPTokenizer) throws {
    let cases: [(String, [Int32])] = [
        ("", [49406, 49407]),
        ("red car", [49406, 736, 1615, 49407]),
        ("nourriture", [49406, 77, 727, 5156, 726, 49407]),
        ("voiture rouge", [49406, 947, 25547, 16209, 49407]),
        ("Cafe\u{301}", [49406, 15304, 49407]),
        ("a photo of a pizza", [49406, 320, 1125, 539, 320, 4474, 49407]),
        ("123", [49406, 272, 273, 274, 49407]),
        (String(repeating: "car ", count: 100), [49406] + Array(repeating: 1615, count: 75) + [49407])
    ]
    for (input, expected) in cases {
        let padded = expected + Array(repeating: 0, count: 77 - expected.count)
        guard try tokenizer.encode(input) == padded else { throw BenchmarkError.tokenizerRegression(input) }
    }
}

func benchmark() throws {
    guard CommandLine.arguments.count == 3 else { throw BenchmarkError.usage }
    let modelDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let fixtureDir = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    let catalog = try JSONDecoder().decode([TestImage].self, from: Data(contentsOf: fixtureDir.appendingPathComponent("catalog.json")))
    let queries = [
        TestQuery(label: "food", english: "food", french: "nourriture", minimumEnglishHits: 2),
        TestQuery(label: "pizza", english: "pizza", french: "pizza", minimumEnglishHits: 1),
        TestQuery(label: "red-car", english: "red car", french: "voiture rouge", minimumEnglishHits: 2),
        TestQuery(label: "sunset", english: "sunset", french: "coucher de soleil", minimumEnglishHits: 1),
        TestQuery(label: "snow", english: "snowy landscape", french: "paysage enneigé", minimumEnglishHits: 1)
    ]
    guard Set(catalog.map(\.id)).count == catalog.count,
          queries.allSatisfy({ query in catalog.contains { $0.labels.contains(query.label) } }),
          catalog.count > 5 else { throw BenchmarkError.invalidCorpus }

    let tokenizer = try CLIPTokenizer(vocabularyURL: modelDir.appendingPathComponent("vocab.json"),
                                      mergesURL: modelDir.appendingPathComponent("merges.txt"))
    try checkTokenizer(tokenizer)
    let loadStart = ContinuousClock.now
    let machine = try MobileCLIPS2(
        imageModelURL: modelDir.appendingPathComponent("mobileclip_s2_image.mlmodelc"),
        textModelURL: modelDir.appendingPathComponent("mobileclip_s2_text.mlmodelc"),
        tokenizer: tokenizer
    )
    let loadMS = milliseconds(since: loadStart)
    let indexStart = ContinuousClock.now
    let index = try catalog.map { image in
        let vector = try machine.encodeImage(at: fixtureDir.appendingPathComponent(image.file))
        return (image, vector)
    }
    let indexMS = milliseconds(since: indexStart)
    print("# MobileCLIP-S2 · Core ML")
    print()
    print("Tokenizer checks passed (8). Fixture images: \(index.count). Runner timings, including the first prediction.")
    print(String(format: "Model load: %.1f ms. Image preprocessing plus encoding: %.1f ms/image.", loadMS, indexMS / Double(index.count)))
    print()
    print("| Language | Query | Relevant in Top 3 | Recall@5 | Top 3 IDs | Query + rank (ms) |")
    print("| --- | --- | ---: | ---: | --- | ---: |")

    var passed = true
    for query in queries {
        let relevantCount = catalog.filter { $0.labels.contains(query.label) }.count
        for (language, text) in [("EN", query.english), ("FR", query.french)] {
            let queryStart = ContinuousClock.now
            let embedding = try machine.encodeText(text)
            let scored: [(image: TestImage, similarity: Float)] = index.map { entry in
                (entry.0, embedding.similarity(to: entry.1))
            }
            let ranked = scored.sorted { left, right in
                if left.similarity == right.similarity { return left.image.id < right.image.id }
                return left.similarity > right.similarity
            }
            let queryMS = milliseconds(since: queryStart)
            let top3 = ranked.prefix(3)
            let hits = top3.filter { $0.image.labels.contains(query.label) }.count
            let top5Hits = ranked.prefix(5).filter { $0.image.labels.contains(query.label) }.count
            let recall = Double(top5Hits) / Double(relevantCount)
            let ids = top3.map { $0.image.id }.joined(separator: ", ")
            print("| \(language) | \(text) | \(hits) | \(String(format: "%.0f%%", recall * 100)) | \(ids) | \(String(format: "%.1f", queryMS)) |")
            if language == "EN", hits < query.minimumEnglishHits { passed = false }
        }
    }
    print()
    print(passed ? "English Top 3 targets passed." : "At least one English Top 3 target failed.")
    if !passed { throw BenchmarkError.rankingRegression }
}

do {
    try benchmark()
} catch {
    FileHandle.standardError.write(Data("Benchmark failed: \(error)\n".utf8))
    exit(EXIT_FAILURE)
}
