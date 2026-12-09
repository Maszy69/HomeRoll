import Foundation

struct CLIPTokenizer {
    static let contextLength = 77
    private static let start: Int32 = 49_406
    private static let end: Int32 = 49_407

    private struct Pair: Hashable {
        let left: String
        let right: String
    }

    private let vocabulary: [String: Int32]
    private let ranks: [Pair: Int]
    private let pattern: NSRegularExpression

    init(vocabularyURL: URL, mergesURL: URL) throws {
        let vocabulary = try JSONDecoder().decode([String: Int32].self, from: Data(contentsOf: vocabularyURL))
        let lines = try String(contentsOf: mergesURL, encoding: .utf8).split(whereSeparator: \.isNewline)
        guard vocabulary.count == 49_408,
              vocabulary["<|startoftext|>"] == Self.start, vocabulary["<|endoftext|>"] == Self.end,
              lines.count == 48_895, lines.first?.hasPrefix("#version:") == true else {
            throw TokenizerError.invalidResources
        }

        var ranks = [Pair: Int](minimumCapacity: lines.count - 1)
        for (rank, line) in lines.dropFirst().enumerated() {
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count == 2 else { throw TokenizerError.invalidResources }
            ranks[Pair(left: String(parts[0]), right: String(parts[1]))] = rank
        }
        self.vocabulary = vocabulary
        self.ranks = ranks
        pattern = try NSRegularExpression(pattern: #"'s|'t|'re|'ve|'m|'ll|'d|\p{L}+|\p{N}|[^\s\p{L}\p{N}]+"#)
    }

    func encode(_ text: String) throws -> [Int32] {
        let normalized = String(text.prefix(512)).precomposedStringWithCanonicalMapping.lowercased()
        let source = normalized as NSString
        var tokens = [Self.start]
        for match in pattern.matches(in: normalized, range: NSRange(location: 0, length: source.length)) {
            let bytes = source.substring(with: match.range).utf8.map { Self.byteSymbols[Int($0)] }
            for symbol in merge(bytes) {
                guard let id = vocabulary[symbol] else { throw TokenizerError.invalidResources }
                tokens.append(id)
                if tokens.count == Self.contextLength - 1 { break }
            }
            if tokens.count == Self.contextLength - 1 { break }
        }
        tokens.append(Self.end)
        tokens.append(contentsOf: repeatElement(0, count: Self.contextLength - tokens.count))
        return tokens
    }

    private func merge(_ bytes: [String]) -> [String] {
        guard !bytes.isEmpty else { return [] }
        var symbols = bytes
        symbols[symbols.count - 1] += "</w>"
        while symbols.count > 1 {
            var best: Pair?
            var bestRank = Int.max
            for index in 0..<(symbols.count - 1) {
                let pair = Pair(left: symbols[index], right: symbols[index + 1])
                if let rank = ranks[pair], rank < bestRank {
                    best = pair
                    bestRank = rank
                }
            }
            guard let best else { break }
            var next: [String] = []
            var index = 0
            while index < symbols.count {
                if index + 1 < symbols.count,
                   symbols[index] == best.left, symbols[index + 1] == best.right {
                    next.append(best.left + best.right)
                    index += 2
                } else {
                    next.append(symbols[index])
                    index += 1
                }
            }
            symbols = next
        }
        return symbols
    }

    // CLIP maps each input byte to a distinct printable Unicode scalar before BPE.
    private static let byteSymbols: [String] = {
        var next = 256
        return (0...255).map { byte in
            let printable = (33...126).contains(byte) || (161...172).contains(byte) || (174...255).contains(byte)
            let code = printable ? byte : next
            if !printable { next += 1 }
            return String(UnicodeScalar(code)!)
        }
    }()

    enum TokenizerError: Error {
        case invalidResources
    }
}
