import ARKit
import RealityKit
import simd

struct HandOccluderPose {
    var palm: SIMD3<Float>
    var wrist: SIMD3<Float>
    var bases: [SIMD3<Float>]
    var mids: [SIMD3<Float>]
    var tips: [SIMD3<Float>]

    var isComplete: Bool {
        bases.count == 5 && mids.count == 5 && tips.count == 5
    }
}

enum HandOcclusionSupport {
    static var personSegmentationSupported: Bool {
        ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth)
    }

    static func applyPersonSegmentation(to config: inout ARWorldTrackingConfiguration, enabled: Bool) {
        if enabled, personSegmentationSupported {
            config.frameSemantics.insert(.personSegmentationWithDepth)
        } else {
            config.frameSemantics.remove(.personSegmentationWithDepth)
        }
    }

    static func applyRenderOptions(on arView: ARView, enabled: Bool) {
        if enabled {
            arView.renderOptions.remove(.disablePersonOcclusion)
        } else {
            arView.renderOptions.insert(.disablePersonOcclusion)
        }
    }
}

/// Invisible palm pad + finger capsules that write only depth.
/// The palm pad stays inside the detected hand and never drops a disc below the wrist.
@MainActor
final class HandOcclusionRig {
    let root = Entity()
    private let palm: ModelEntity
    private var fingers: [ModelEntity] = []
    private let material: OcclusionMaterial
    private(set) var receivesDynamicLighting = false
    static let slapNudge: Float = 0.012
    static let inset: Float = 0.82
    static let maxPalmRadius: Float = 0.028
    static let maxFingerRadius: Float = 0.0072

    init() {
        material = Self.makeMaterial()
        receivesDynamicLighting = material.receivesDynamicLighting
        root.name = "handOcclusionRig"
        palm = ModelEntity(
            mesh: MeshFactory.box(size: SIMD3<Float>(0.046, 0.012, 0.052), cornerRadius: 0.004),
            materials: [material]
        )
        palm.name = "handOccluderPalm"
        root.addChild(palm)
        for index in 0..<10 {
            let finger = ModelEntity(
                mesh: MeshFactory.cylinder(height: 1, radius: 0.0062, sides: 8),
                materials: [material]
            )
            finger.name = "handOccluderFinger\(index)"
            root.addChild(finger)
            fingers.append(finger)
        }
        hide()
    }

    static func makeMaterial() -> OcclusionMaterial {
        OcclusionMaterial(receivesDynamicLighting: false)
    }

    var usesDepthOnlyOcclusion: Bool {
        !receivesDynamicLighting && palm.model?.materials.first is OcclusionMaterial
    }

    var hasBelowWristDisc: Bool {
        root.findEntity(named: "handOccluderWristDisc") != nil
            || palm.name == "handOccluderWristDisc"
    }

    var palmUsesSphere: Bool {
        palm.model?.mesh.bounds.extents.x ?? 0 > 0.06
    }

    var maxOcclusionRadius: Float {
        let palmExtent = palm.model?.mesh.bounds.extents ?? .zero
        let palmRadius = max(palmExtent.x, palmExtent.z) * 0.5 * max(palm.scale.x, palm.scale.z)
        let fingerRadius = fingers.compactMap { finger -> Float? in
            guard finger.isEnabled else { return nil }
            return 0.0062 * max(finger.scale.x, finger.scale.z)
        }.max() ?? 0
        return max(palmRadius, fingerRadius)
    }

    func hide() {
        root.isEnabled = false
        palm.isEnabled = false
        palm.scale = .zero
        palm.position = SIMD3<Float>(0, -8, 0)
        for finger in fingers {
            finger.isEnabled = false
            finger.scale = .zero
            finger.position = SIMD3<Float>(0, -8, 0)
        }
    }

    var isHidden: Bool {
        !root.isEnabled && !palm.isEnabled && fingers.allSatisfy { !$0.isEnabled }
    }

    func update(pose: HandOccluderPose?, cameraPosition: SIMD3<Float>, nudgeTowardCamera: Bool) {
        guard let pose, pose.isComplete else {
            hide()
            return
        }
        root.isEnabled = true
        palm.isEnabled = true
        let nudge = nudgeTowardCamera ? Self.cameraNudge(from: pose.palm, camera: cameraPosition) : .zero
        let wrist = pose.wrist + nudge
        let indexBase = pose.bases[1] + nudge
        let littleBase = pose.bases[4] + nudge
        let middleBase = pose.bases[2] + nudge

        let across = littleBase - indexBase
        let width = min(max(simd_length(across) * Self.inset, 0.022), Self.maxPalmRadius * 2)
        let palmForward = middleBase - wrist
        let length = min(max(simd_length(palmForward) * 0.78, 0.028), 0.062)
        // Keep the pad between wrist and knuckles. Do not extend below the wrist.
        let center = wrist + palmForward * 0.48
        palm.position = center
        palm.scale = SIMD3<Float>(width / 0.046, 1, length / 0.052)
        if simd_length(palmForward) > 0.001 {
            palm.orientation = simd_quatf(from: SIMD3<Float>(0, 0, 1), to: simd_normalize(palmForward))
        }

        for index in 0..<5 {
            let radius = (index == 0 ? 0.0066 : 0.0058) * Self.inset / 0.82
            let clamped = min(radius, Self.maxFingerRadius)
            place(fingers[index * 2], from: pose.bases[index] + nudge, to: pose.mids[index] + nudge, radius: clamped)
            place(fingers[index * 2 + 1], from: pose.mids[index] + nudge, to: pose.tips[index] + nudge, radius: clamped * 0.92)
        }
    }

    static func cameraNudge(from point: SIMD3<Float>, camera: SIMD3<Float>) -> SIMD3<Float> {
        let delta = camera - point
        let length = simd_length(delta)
        guard length > 0.001 else { return .zero }
        return delta / length * slapNudge
    }

    private func place(_ finger: ModelEntity, from base: SIMD3<Float>, to tip: SIMD3<Float>, radius: Float) {
        let delta = tip - base
        let length = simd_length(delta)
        guard length > 0.004 else {
            finger.isEnabled = false
            return
        }
        finger.isEnabled = true
        finger.position = (base + tip) * 0.5
        finger.scale = SIMD3<Float>(radius / 0.0062, length, radius / 0.0062)
        finger.orientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: delta / length)
    }
}
