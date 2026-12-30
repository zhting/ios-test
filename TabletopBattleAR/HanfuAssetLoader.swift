import Combine
import Foundation
import RealityKit
import simd

enum HanfuClip: String, CaseIterable {
    case dance = "hanfu_dancer"
    case walk = "hanfu_walk"
    case idle = "hanfu_idle"
}

enum HanfuLoadError: Error {
    case missing(String)
    case emptyBounds(String)
}

struct HanfuLoadedClips {
    let dance: Entity
    let walk: Entity
    let idle: Entity
}

private final class HanfuLoadBox: @unchecked Sendable {
    var cancellable: AnyCancellable?
    var resumed = false
}

/// Lazily loads the three Hanfu USDZ clips. Nothing is touched at app launch.
@MainActor
enum HanfuAssetLoader {
    static let standingHeight: Float = 0.20

    static func bundleURL(for clip: HanfuClip) -> URL? {
        Bundle.main.url(forResource: clip.rawValue, withExtension: "usdz")
    }

    static func allBundleFilesPresent() -> Bool {
        HanfuClip.allCases.allSatisfy { bundleURL(for: $0) != nil }
    }

    static func loadAll() async throws -> HanfuLoadedClips {
        let idleRaw = try await loadRaw(.idle)
        let walkRaw = try await loadRaw(.walk)
        let danceRaw = try await loadRaw(.dance)

        let idleHeight = max(idleRaw.visualBounds(relativeTo: nil).extents.y, 0.001)
        let scale = standingHeight / idleHeight
        return HanfuLoadedClips(
            dance: try normalize(danceRaw, scale: scale, clip: .dance),
            walk: try normalize(walkRaw, scale: scale, clip: .walk),
            idle: try normalize(idleRaw, scale: scale, clip: .idle)
        )
    }

    static func inspectAnimations() async -> (passed: Bool, summary: String) {
        guard allBundleFilesPresent() else {
            return (false, "汉服 USDZ 未打进安装包")
        }
        do {
            var parts: [String] = []
            for clip in HanfuClip.allCases {
                let entity = try await loadRaw(clip)
                let count = animationCount(entity)
                if count <= 0 {
                    return (false, "\(clip.rawValue) 没有可用动画")
                }
                parts.append("\(clip.rawValue):\(count)")
            }
            return (true, "汉服动画已加载 \(parts.joined(separator: " "))")
        } catch {
            return (false, "汉服 USDZ 加载失败")
        }
    }

    static func animationCount(_ entity: Entity) -> Int {
        var count = entity.availableAnimations.count
        for child in entity.children {
            count += animationCount(child)
        }
        return count
    }

    static func playLoop(on entity: Entity) {
        if let animation = entity.availableAnimations.first {
            entity.playAnimation(animation.repeat(), transitionDuration: 0.12, startsPaused: false)
        }
        for child in entity.children {
            playLoop(on: child)
        }
    }

    static func stopAnimations(on entity: Entity) {
        entity.stopAllAnimations(recursive: true)
    }

    private static func loadRaw(_ clip: HanfuClip) async throws -> Entity {
        guard let url = bundleURL(for: clip) else {
            throw HanfuLoadError.missing(clip.rawValue)
        }
        return try await loadEntity(from: url)
    }

    private static func loadEntity(from url: URL) async throws -> Entity {
        try await withCheckedThrowingContinuation { continuation in
            let box = HanfuLoadBox()
            box.cancellable = Entity.loadAsync(contentsOf: url).sink(
                receiveCompletion: { completion in
                    if case .failure(let error) = completion, !box.resumed {
                        box.resumed = true
                        continuation.resume(throwing: error)
                    }
                    box.cancellable = nil
                },
                receiveValue: { entity in
                    guard !box.resumed else { return }
                    box.resumed = true
                    continuation.resume(returning: entity)
                }
            )
        }
    }

    private static func normalize(_ entity: Entity, scale: Float, clip: HanfuClip) throws -> Entity {
        let wrapper = Entity()
        wrapper.name = clip.rawValue
        entity.name = "\(clip.rawValue)Model"
        wrapper.addChild(entity)

        let raw = wrapper.visualBounds(relativeTo: nil)
        guard raw.extents.y > 0.0001, raw.extents.y.isFinite else {
            throw HanfuLoadError.emptyBounds(clip.rawValue)
        }

        wrapper.scale = SIMD3<Float>(repeating: scale)
        let scaled = wrapper.visualBounds(relativeTo: nil)
        wrapper.position = SIMD3<Float>(
            -scaled.center.x,
            -scaled.min.y,
            -scaled.center.z
        )
        return wrapper
    }
}
