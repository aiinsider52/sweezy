import CoreGraphics
import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import sweezy

/// Every photo is drawn anew before it leaves the phone.
struct ChatPhotoPreparerTests {
    private let folder = FileManager.default.temporaryDirectory

    /// Red at the top left of what is stored, blue everywhere else, with a place, a camera and a name in it.
    private func photo(_ width: Int, _ height: Int, orientation: Int = 1, type: UTType = .jpeg) throws -> URL {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: height / 2, width: width / 2, height: height - height / 2))
        let file = folder.appendingPathComponent("test-\(UUID().uuidString)")
        let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 47.37, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 8.54, kCGImagePropertyGPSLongitudeRef: "E"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "SECRET-COMMENT", kCGImagePropertyExifDateTimeOriginal: "2026:12:26 10:00:00"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "SECRET-CAMERA", kCGImagePropertyTIFFArtist: "SECRET-NAME"],
            kCGImageDestinationLossyCompressionQuality: 0.8
        ] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return file
    }

    /// The markers of a JPEG up to its picture, and what follows the end of it.
    private func markers(_ data: Data) -> [UInt8] {
        var found: [UInt8] = []
        var index = 2
        while index + 4 <= data.count, data[index] == 0xFF {
            let marker = data[index + 1]
            found.append(marker)
            if marker == 0xDA { break }
            index += 2 + Int(data[index + 2]) << 8 + Int(data[index + 3])
        }
        return found
    }

    private func colour(_ data: Data, x: Double, y: Double) throws -> (red: UInt8, green: UInt8, blue: UInt8) {
        let image = try #require(UIImage(data: data)?.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let width = Double(image.width), height = Double(image.height)
        context.draw(image, in: CGRect(x: -x * width, y: -(1 - y) * height, width: width, height: height))
        return (pixel[0], pixel[1], pixel[2])
    }

    @Test func nothingButThePictureLeavesThePhone() async throws {
        let source = try photo(8064, 6048)
        defer { try? FileManager.default.removeItem(at: source) }
        // The place really is in the original, otherwise this test would prove nothing.
        #expect(try Data(contentsOf: source).range(of: Data("SECRET-CAMERA".utf8)) != nil)
        let original = try #require(CGImageSourceCreateWithURL(source as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] })
        #expect(original[kCGImagePropertyGPSDictionary] != nil)

        let prepared = try await ChatPhotoPreparer.prepare(source, folder: folder)
        defer { try? FileManager.default.removeItem(at: prepared.file) }
        let data = try Data(contentsOf: prepared.file)
        #expect((prepared.width, prepared.height) == (1920, 1440))
        #expect(data.count <= 2_000_000)

        for secret in ["SECRET", "GPS", "Photoshop", "http://", "2026:12:26"] { #expect(data.range(of: Data(secret.utf8)) == nil, "\(secret)") }
        let properties = try #require(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] })
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect(properties[kCGImagePropertyTIFFDictionary] == nil || (properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] == nil)

        // The server reads only plain JPEGs: baseline, one scan, eight bits.
        let found = markers(data)
        #expect(found.contains(0xC0))
        #expect(!found.contains { (0xE1...0xEF).contains($0) || $0 == 0xFE })
        #expect(!found.contains(0xC1) && !found.contains(0xC2))
        #expect(data.suffix(2) == Data([0xFF, 0xD9]))
    }

    @Test func aRotatedPhotoStandsUpright() async throws {
        // 6: the phone was held upright, the picture is stored lying down.
        let source = try photo(1600, 1200, orientation: 6)
        defer { try? FileManager.default.removeItem(at: source) }
        let prepared = try await ChatPhotoPreparer.prepare(source, folder: folder)
        defer { try? FileManager.default.removeItem(at: prepared.file) }
        #expect((prepared.width, prepared.height) == (1200, 1600))
        let data = try Data(contentsOf: prepared.file)
        // The red corner has moved from the top left to the top right.
        let right = try colour(data, x: 0.75, y: 0.25), left = try colour(data, x: 0.25, y: 0.25)
        #expect(right.red > 200 && right.blue < 60)
        #expect(left.blue > 200 && left.red < 60)
    }

    @Test func coloursAreThoseOfEveryScreen() async throws {
        let source = try photo(400, 400)
        defer { try? FileManager.default.removeItem(at: source) }
        let prepared = try await ChatPhotoPreparer.prepare(source, folder: folder)
        defer { try? FileManager.default.removeItem(at: prepared.file) }
        // Taken apart from any profile, as the other side sees it: pure sRGB red, not the paler numbers of Display P3.
        let image = try #require(UIImage(data: try Data(contentsOf: prepared.file))?.cgImage)
        #expect(image.colorSpace?.name.map { $0 as String } != CGColorSpace.displayP3 as String)
        let red = try colour(try Data(contentsOf: prepared.file), x: 0.25, y: 0.25)
        #expect(red.red > 245 && red.green < 12 && red.blue < 12)
        #expect(prepared.tone.count == 6)
    }

    @Test func pictureFilesOfOtherKindsBecomeJPEGs() async throws {
        for type in [UTType.png, .heic, .tiff] {
            guard let source = try? photo(900, 700, type: type) else { continue }
            defer { try? FileManager.default.removeItem(at: source) }
            let prepared = try await ChatPhotoPreparer.prepare(source, folder: folder)
            defer { try? FileManager.default.removeItem(at: prepared.file) }
            #expect(try Data(contentsOf: prepared.file).starts(with: [0xFF, 0xD8, 0xFF]), "\(type)")
            #expect((prepared.width, prepared.height) == (900, 700))
        }
    }

    @Test func noiseStillFits() async throws {
        let width = 1920, height = 1440
        var generator = SystemRandomNumberGenerator()
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let value = generator.next()
            pixels[index] = UInt8(truncatingIfNeeded: value)
            pixels[index + 1] = UInt8(truncatingIfNeeded: value >> 8)
            pixels[index + 2] = UInt8(truncatingIfNeeded: value >> 16)
        }
        let context = try #require(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let source = folder.appendingPathComponent("noise-\(UUID().uuidString).jpg")
        let noise = try #require(context.makeImage())
        try #require(ChatPhotoPreparer.jpeg(noise, quality: 1)).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let prepared = try await ChatPhotoPreparer.prepare(source, folder: folder)
        defer { try? FileManager.default.removeItem(at: prepared.file) }
        #expect(try Data(contentsOf: prepared.file).count <= 2_000_000)
    }

    @Test func whatIsNotAPhotoIsRefused() async throws {
        let text = folder.appendingPathComponent("text-\(UUID().uuidString)")
        try Data("not a photo".utf8).write(to: text)
        defer { try? FileManager.default.removeItem(at: text) }
        await #expect(throws: ChatPhotoPreparer.Failure.self) { try await ChatPhotoPreparer.prepare(text, folder: folder) }
        let dot = try photo(8, 8)
        defer { try? FileManager.default.removeItem(at: dot) }
        await #expect(throws: ChatPhotoPreparer.Failure.self) { try await ChatPhotoPreparer.prepare(dot, folder: folder) }
    }

    /// `TEST_RUNNER_CHAT_MEDIA_OUT=<folder>` keeps a photo and a voice message for the cleaners of the server.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHAT_MEDIA_OUT"] != nil))
    @MainActor func filesForTheServer() async throws {
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CHAT_MEDIA_OUT"]))
        let source = try photo(4032, 3024, orientation: 6)
        let prepared = try await ChatPhotoPreparer.prepare(source, folder: folder)
        try Data(contentsOf: prepared.file).write(to: output.appendingPathComponent("photo.jpg"))
        let raw = folder.appendingPathComponent("raw-\(UUID().uuidString).aac")
        try ChatSamples.writeHum(seconds: 7.5, to: raw)
        let voice = folder.appendingPathComponent("voice-\(UUID().uuidString).aac")
        _ = try VoiceFile.rewrite(raw, to: voice)
        try Data(contentsOf: voice).write(to: output.appendingPathComponent("voice.aac"))
    }
}
