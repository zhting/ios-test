import AVFoundation
import CoreGraphics
import Foundation
import RealityKit
import UIKit

enum Woman360FrameCacheError: Error {
    case missingVideo
    case noVideoTrack
    case readerFailed
    case emptyFrames
}

/// Decodes 60 keyed RGBA frames for the orbit scene and drops them on exit.
@MainActor
final class Woman360FrameCache {
    nonisolated static let frameCount = 60
    nonisolated static let clipDuration: Double = 10.0
    nonisolated static let resourceName = "woman360_orbit_iframe"

    private(set) var textures: [TextureResource] = []
    private(set) var previewImages: [UIImage] = []
    private(set) var loadedCount = 0

    var isReady: Bool { textures.count == Self.frameCount }
    var hasFirstFrame: Bool { !textures.isEmpty }

    nonisolated static func bundledURL() -> URL? {
        Bundle.main.url(forResource: resourceName, withExtension: "mp4")
    }

    func load(onFrame: ((Int) -> Void)? = nil) async throws {
        release()
        guard let url = Self.bundledURL() else { throw Woman360FrameCacheError.missingVideo }

        let first = try await Task.detached(priority: .userInitiated) {
            try Self.decodeKeyedFrame(url: url, index: 0)
        }.value
        try appendKeyedFrame(first, index: 0)
        onFrame?(1)

        for index in 1..<Self.frameCount {
            try Task.checkCancellation()
            let image = try await Task.detached(priority: .userInitiated) {
                try Self.decodeKeyedFrame(url: url, index: index)
            }.value
            try appendKeyedFrame(image, index: index)
            onFrame?(textures.count)
        }
        guard textures.count == Self.frameCount else { throw Woman360FrameCacheError.emptyFrames }
    }

    private func appendKeyedFrame(_ image: CGImage, index: Int) throws {
        let texture = try TextureResource.generate(
            from: image,
            withName: "woman360-\(index)",
            options: .init(semantic: .color)
        )
        textures.append(texture)
        previewImages.append(UIImage(cgImage: image))
        loadedCount = textures.count
    }

    func dropPreviewImages() {
        previewImages.removeAll(keepingCapacity: false)
    }

    func release() {
        textures.removeAll(keepingCapacity: false)
        previewImages.removeAll(keepingCapacity: false)
        loadedCount = 0
    }

    nonisolated static func decodeKeyedFrame(url: URL, index: Int) throws -> CGImage {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: Woman360ChromaKey.outputWidth, height: Woman360ChromaKey.outputHeight)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let seconds = Double(index) * clipDuration / Double(frameCount)
        let cgImage = try generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
        guard let keyed = Woman360ChromaKey.keyAndDespill(image: cgImage) else {
            throw Woman360FrameCacheError.emptyFrames
        }
        return keyed
    }

    nonisolated static func alphaStats(of image: CGImage) -> (opaque: Float, transparent: Float) {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: info
        ) else {
            return (0, 0)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var opaque = 0
        var transparent = 0
        let total = width * height
        for i in 0..<total {
            let alpha = pixels[i * 4 + 3]
            if alpha > 127 { opaque += 1 }
            if alpha < 26 { transparent += 1 }
        }
        return (Float(opaque) / Float(max(total, 1)), Float(transparent) / Float(max(total, 1)))
    }

    nonisolated private static func decodeKeyedFrames(url: URL, skippingFirst: Bool) async throws -> [CGImage] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else {
            throw Woman360FrameCacheError.noVideoTrack
        }

        if let frames = try? decodeWithReader(asset: asset, track: track), frames.count == frameCount {
            return skippingFirst ? Array(frames.dropFirst()) : frames
        }
        let generated = try decodeWithGenerator(asset: asset)
        return skippingFirst ? Array(generated.dropFirst()) : generated
    }

    nonisolated private static func decodeWithReader(asset: AVAsset, track: AVAssetTrack) throws -> [CGImage] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Woman360FrameCacheError.readerFailed }
        reader.add(output)
        guard reader.startReading() else { throw Woman360FrameCacheError.readerFailed }

        var samples: [(time: Double, image: CGImage)] = []
        samples.reserveCapacity(256)
        while reader.status == .reading {
            guard let sample = output.copyNextSampleBuffer(),
                  let buffer = CMSampleBufferGetImageBuffer(sample),
                  let image = cgImage(from: buffer) else {
                continue
            }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            samples.append((time.isFinite ? time : 0, image))
        }
        if reader.status == .failed {
            throw reader.error ?? Woman360FrameCacheError.readerFailed
        }
        guard !samples.isEmpty else { throw Woman360FrameCacheError.emptyFrames }

        var keyed: [CGImage] = []
        keyed.reserveCapacity(frameCount)
        for index in 0..<frameCount {
            let target = Double(index) * clipDuration / Double(frameCount)
            let nearest = samples.min(by: { abs($0.time - target) < abs($1.time - target) }) ?? samples[0]
            guard let image = Woman360ChromaKey.keyAndDespill(image: nearest.image) else {
                throw Woman360FrameCacheError.emptyFrames
            }
            keyed.append(image)
        }
        return keyed
    }

    nonisolated private static func decodeWithGenerator(asset: AVAsset) throws -> [CGImage] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: Woman360ChromaKey.outputWidth, height: Woman360ChromaKey.outputHeight)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        var keyed: [CGImage] = []
        keyed.reserveCapacity(frameCount)
        for index in 0..<frameCount {
            let seconds = Double(index) * clipDuration / Double(frameCount)
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            let cgImage = try generator.copyCGImage(at: time, actualTime: nil)
            guard let image = Woman360ChromaKey.keyAndDespill(image: cgImage) else {
                throw Woman360FrameCacheError.emptyFrames
            }
            keyed.append(image)
        }
        return keyed
    }

    nonisolated private static func cgImage(from buffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: base,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        return ctx.makeImage()
    }
}
