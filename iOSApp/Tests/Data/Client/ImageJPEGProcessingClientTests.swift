import Dependencies
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import iOSApp

struct ImageJPEGProcessingClientTests {
    @Test("画像を JPEG に変換して共通容量・画素数制限に収める")
    func createsValidJPEG() throws {
        let input = try makeJPEG(width: 80, height: 40)
        let jpeg = try ImageJPEGProcessingClient().makeJPEG(from: input)

        #expect(jpeg.count <= 10 * 1_024 * 1_024)
        #expect(jpeg.starts(with: [0xFF, 0xD8]))
        let source = CGImageSourceCreateWithData(jpeg as CFData, nil)
        let image = source.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        #expect(image?.width == 80)
        #expect(image?.height == 40)
    }

    @Test("PNG を JPEG に変換する")
    func convertsPNGToJPEG() throws {
        let input = try makeImage(width: 80, height: 40, type: .png)
        let jpeg = try ImageJPEGProcessingClient().makeJPEG(from: input)

        #expect(jpeg.starts(with: [0xFF, 0xD8]))
        let source = CGImageSourceCreateWithData(jpeg as CFData, nil)
        let outputType = source.flatMap { CGImageSourceGetType($0) } as String?
        #expect(outputType == UTType.jpeg.identifier)
    }

    @Test("縦横比が共通上限を超える画像を拒否する")
    func rejectsInvalidAspectRatio() throws {
        let input = try makeJPEG(width: 101, height: 10)

        #expect(throws: ImageJPEGProcessingError.invalidDimensions) {
            try ImageJPEGProcessingClient().makeJPEG(from: input)
        }
    }

    @Test("画像として解釈できないデータを拒否する")
    func rejectsInvalidData() {
        #expect(throws: ImageJPEGProcessingError.invalidImage) {
            try ImageJPEGProcessingClient().makeJPEG(from: Data([1, 2, 3]))
        }
    }

    @Test("縦横比の上限ちょうどは許可する")
    func acceptsMaximumAspectRatio() throws {
        let input = try makeJPEG(width: 100, height: 10)
        let result = try ImageJPEGProcessingClient().makeJPEG(from: input)
        #expect(result.starts(with: [0xFF, 0xD8]))
    }

    @Test("縦長画像でも縦横比の上限を超えた場合は拒否する")
    func rejectsTallAspectRatio() throws {
        let input = try makeJPEG(width: 10, height: 101)
        #expect(throws: ImageJPEGProcessingError.invalidDimensions) {
            try ImageJPEGProcessingClient().makeJPEG(from: input)
        }
    }

    @Test("空データと途中で切れたJPEGは不正な画像として拒否する")
    func rejectsEmptyAndTruncatedImage() throws {
        #expect(throws: ImageJPEGProcessingError.invalidImage) {
            try ImageJPEGProcessingClient().makeJPEG(from: Data())
        }
        let original = try makeJPEG(width: 80, height: 40)
        #expect(throws: ImageJPEGProcessingError.invalidImage) {
            try ImageJPEGProcessingClient().makeJPEG(from: Data(original.prefix(2)))
        }
    }

    @Test("画像エラーの各種メッセージが利用者向けに用意されている")
    func providesImageErrorDescriptions() {
        #expect(ImageJPEGProcessingError.invalidImage.errorDescription?.isEmpty == false)
        #expect(ImageJPEGProcessingError.invalidDimensions.errorDescription?.isEmpty == false)
        #expect(ImageJPEGProcessingError.imageTooLarge.errorDescription?.isEmpty == false)
    }

    @Test("GIFの単一フレームもJPEGへ変換できる")
    func convertsGIFToJPEG() throws {
        let input = try makeImage(width: 32, height: 24, type: .gif)
        let output = try ImageJPEGProcessingClient().makeJPEG(from: input)
        let source = CGImageSourceCreateWithData(output as CFData, nil)
        #expect(source != nil)
        #expect((source.flatMap { CGImageSourceGetType($0) } as String?) == UTType.jpeg.identifier)
    }

    @Test("縦横比の上限ちょうどの縦長画像も受け付ける")
    func acceptsMaximumTallAspectRatio() throws {
        let input = try makeJPEG(width: 10, height: 100)
        let output = try ImageJPEGProcessingClient().makeJPEG(from: input)
        let source = CGImageSourceCreateWithData(output as CFData, nil)
        let image = source.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        #expect(image?.width == 10)
        #expect(image?.height == 100)
    }

    @Test("依存注入で選択したJPEG変換処理を使用する")
    func dependencyOverrideUsesSelectedImageProcessor() throws {
        let input = try makeImage(width: 24, height: 16, type: .png)
        let output = try withDependencies {
            $0.imageJPEGProcessingClient = ImageJPEGProcessingClient()
        } operation: {
            @Dependency(\.imageJPEGProcessingClient) var processor
            return try processor.makeJPEG(from: input)
        }

        #expect(output.starts(with: [0xFF, 0xD8]))
    }

    private func makeJPEG(width: Int, height: Int) throws -> Data {
        try makeImage(width: width, height: height, type: .jpeg)
    }

    private func makeImage(width: Int, height: Int, type: UTType) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ), let image = context.makeImage()
        else {
            throw ImageJPEGProcessingError.invalidImage
        }

        let data = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                data,
                type.identifier as CFString,
                1,
                nil
            )
        else {
            throw ImageJPEGProcessingError.invalidImage
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageJPEGProcessingError.invalidImage
        }
        return data as Data
    }
}
