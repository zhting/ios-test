import Combine
import Foundation
import RealityKit

enum SlapBustLoadError: Error {
    case missing
    case emptyBounds
}

private final class SlapBustLoadBox: @unchecked Sendable {
    var cancellable: AnyCancellable?
    var resumed = false
}

/// Lazily loads the Rocketbox shoulders-up bust. Nothing is touched at app launch.
@MainActor
enum SlapBustAssetLoader {
    static let resourceName = "slap_bust"
    static let standingHeight: Float = 0.26
    static let headPivot = SIMD3<Float>(0, 0.12732, -0.00184)

    private static var prototype: Entity?

    static func bundleURL() -> URL? {
        Bundle.main.url(forResource: resourceName, withExtension: "usdz")
    }

    static func licenseBundled() -> Bool {
        Bundle.main.url(forResource: "LICENSE-Rocketbox", withExtension: "md") != nil
    }

    static func loadPrototype() async throws -> Entity {
        if let prototype {
            return prototype
        }
        guard let url = bundleURL() else { throw SlapBustLoadError.missing }
        let entity = try await loadEntity(from: url)
        prototype = entity
        return entity
    }

    static func makeInstance() async throws -> Entity {
        let source = try await loadPrototype()
        return source.clone(recursive: true)
    }

    static func inspect() async -> (passed: Bool, summary: String) {
        guard bundleURL() != nil else {
            return (false, "半身模型未打进安装包")
        }
        do {
            let entity = try await loadPrototype()
            let bounds = entity.visualBounds(relativeTo: nil)
            guard bounds.extents.y > 0.20, bounds.extents.y < 0.32 else {
                return (false, "半身模型高度异常")
            }
            guard SlapBustRig.findHeadModel(in: entity) != nil else {
                return (false, "半身模型缺少 Head 关节")
            }
            return (true, "半身模型已加载 Head")
        } catch {
            return (false, "半身模型加载失败")
        }
    }

    static func loadSynchronously() throws -> Entity {
        guard let url = bundleURL() else { throw SlapBustLoadError.missing }
        let entity = try Entity.load(contentsOf: url)
        let bounds = entity.visualBounds(relativeTo: nil)
        guard bounds.extents.y > 0.0001, bounds.extents.y.isFinite else {
            throw SlapBustLoadError.emptyBounds
        }
        return entity
    }

    private static func loadEntity(from url: URL) async throws -> Entity {
        try await withCheckedThrowingContinuation { continuation in
            let box = SlapBustLoadBox()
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
}
