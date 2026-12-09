import Accelerate
import CoreGraphics
import CoreML
import CoreVideo
import Foundation
import ImageIO

struct MobileCLIPS2 {
    private static let output = "final_emb_1"
    private static let edge = 256
    static let dimensions = 512
    private let tokenizer: CLIPTokenizer
    private let imageModel: MLModel
    private let textModel: MLModel

    init(imageModelURL: URL, textModelURL: URL, tokenizer: CLIPTokenizer, computeUnits: MLComputeUnits = .all) throws {
        self.tokenizer = tokenizer
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        imageModel = try MLModel(contentsOf: imageModelURL, configuration: configuration)
        textModel = try MLModel(contentsOf: textModelURL, configuration: configuration)

        let imageInput = imageModel.modelDescription.inputDescriptionsByName["image"]?.imageConstraint
        let textInput = textModel.modelDescription.inputDescriptionsByName["text"]?.multiArrayConstraint
        guard imageInput?.pixelsWide == Self.edge, imageInput?.pixelsHigh == Self.edge,
              textInput?.shape.map(\.intValue) == [1, CLIPTokenizer.contextLength], textInput?.dataType == .int32 else {
            throw EmbeddingError.invalidModel
        }
        for model in [imageModel, textModel] {
            let output = model.modelDescription.outputDescriptionsByName[Self.output]?.multiArrayConstraint
            guard output?.shape.map(\.intValue) == [1, Self.dimensions], output?.dataType == .float32 else {
                throw EmbeddingError.invalidModel
            }
        }
    }

    func encodeText(_ query: String) throws -> SemanticVector {
        let tokens = try tokenizer.encode(query)
        let input = try MLMultiArray(shape: [1, NSNumber(value: CLIPTokenizer.contextLength)], dataType: .int32)
        for (index, token) in tokens.enumerated() {
            input[index] = NSNumber(value: token)
        }
        return try Self.predict(textModel, name: "text", value: MLFeatureValue(multiArray: input))
    }

    func encodeImage(at url: URL) throws -> SemanticVector {
        try encodeImage(Data(contentsOf: url))
    }

    func encodeImage(_ data: Data) throws -> SemanticVector {
        let buffer = try Self.imageBuffer(data)
        return try Self.predict(imageModel, name: "image", value: MLFeatureValue(pixelBuffer: buffer))
    }

    private static func predict(_ model: MLModel, name: String, value: MLFeatureValue) throws -> SemanticVector {
        let inputs = try MLDictionaryFeatureProvider(dictionary: [name: value])
        let result = try model.prediction(from: inputs)
        guard let output = result.featureValue(for: Self.output)?.multiArrayValue,
              output.count == Self.dimensions else { throw EmbeddingError.invalidOutput }
        return try SemanticVector((0..<output.count).map { output[$0].floatValue })
    }

    private static func imageBuffer(_ data: Data) throws -> CVPixelBuffer {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1024
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw EmbeddingError.invalidImage
        }
        let side = min(image.width, image.height)
        let crop = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)
        guard let square = image.cropping(to: crop) else { throw EmbeddingError.invalidImage }

        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, edge, edge, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess,
              let buffer, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
            throw EmbeddingError.invalidImage
        }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: CVPixelBufferGetBaseAddress(buffer), width: edge, height: edge, bitsPerComponent: 8,
                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: colorSpace,
                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
              ) else { throw EmbeddingError.invalidImage }
        let bounds = CGRect(x: 0, y: 0, width: edge, height: edge)
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(bounds)
        context.interpolationQuality = .medium
        context.draw(square, in: bounds)
        return buffer
    }

    enum EmbeddingError: Error {
        case invalidImage
        case invalidModel
        case invalidOutput
    }
}

struct SemanticVector {
    let values: [Float]

    init(_ values: [Float]) throws {
        var squaredNorm: Float = 0
        vDSP_svesq(values, 1, &squaredNorm, vDSP_Length(values.count))
        guard squaredNorm.isFinite, squaredNorm > 0 else { throw MobileCLIPS2.EmbeddingError.invalidOutput }
        let norm = squaredNorm.squareRoot()
        self.values = values.map { $0 / norm }
    }

    func similarity(to other: SemanticVector) -> Float {
        precondition(values.count == other.values.count)
        var score: Float = 0
        vDSP_dotpr(values, 1, other.values, 1, &score, vDSP_Length(values.count))
        return score
    }
}
