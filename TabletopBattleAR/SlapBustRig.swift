import CoreGraphics
import RealityKit
import UIKit
import simd

enum SlapFaceMood {
    case idle
    case impact
    case dazed
}

@MainActor
final class SlapBustRig {
    let root = Entity()
    private let headAnchor = Entity()
    private var modelRoot: Entity?
    private var skinnedModel: ModelEntity?
    private var restJointTransforms: [Transform] = []
    private var headJointIndex: Int?
    private var bodyJointIndex: Int?
    private var jointTransformsAreModelSpace = false
    private var damage = SlapDamageState()
    private var originalHeadImage: CGImage?
    private var damageTexture: TextureResource?
    private var skinMaterialIndex: Int?
    private var damageGeneration = 0
    private var whippedSide: Float = 0
    private let damageQueue = DispatchQueue(label: "com.zhting.tabletopbattlear.slap-damage", qos: .userInitiated)
    private var birds: [Entity] = []
    private var birdWings: [(left: Entity, right: Entity)] = []
    private var spring = SlapHeadSpring()
    private var torsoYaw: Float = 0
    private var torsoYawVel: Float = 0
    private var idleClock: Float = 0
    private var mood: SlapFaceMood = .idle
    private var moodTime: Float = 0
    private var starTime: Float = 0
    private var starsActive = false
    private var hitstopLeft: Float = 0
    private(set) var headMeshSwapCount = 0
    private(set) var standingHeight: Float = 0.26
    private(set) var foundHeadJoint = false
    private(set) var lastSpeedFactor: Float = 0

    static let headPivot = SIMD3<Float>(0, 0.12732, -0.00184)
    static let viewerLeftCheek = SIMD3<Float>(-0.02281, 0.17825, 0.05551)
    static let viewerRightCheek = SIMD3<Float>(0.02281, 0.17825, 0.05551)
    static let viewerLeftNormal = SIMD3<Float>(-0.4343, 0.001, 0.9008)
    static let viewerRightNormal = SIMD3<Float>(0.4336, 0.0001, 0.9011)
    static let dizzyStarsOrigin = SIMD3<Float>(0, 0.275, 0)
    private static let cheekNudge: Float = 0.0032

    static func make(model: Entity) -> SlapBustRig {
        let rig = SlapBustRig()
        rig.build(model: model)
        return rig
    }

    static func findHeadModel(in entity: Entity) -> ModelEntity? {
        if let model = entity as? ModelEntity, headJointIndex(in: model.jointNames) != nil {
            return model
        }
        for child in entity.children {
            if let found = findHeadModel(in: child) {
                return found
            }
        }
        return nil
    }

    static func headJointIndex(in names: [String]) -> Int? {
        if let index = names.firstIndex(of: "Body/Head") { return index }
        if let index = names.firstIndex(of: "Head") { return index }
        return names.firstIndex { $0.hasSuffix("/Head") || $0.hasSuffix("Head") }
    }

    func applySlap(_ event: SlapEvent, combo: Int) {
        spring.impulse(for: event)
        let yawSign: Float = event.speed >= 0 ? 1 : -1
        let torsoGain = 0.35 + min(max(event.speedFactor, 0.25), 1) * 1.55
        torsoYawVel = yawSign * torsoGain
        lastSpeedFactor = event.speedFactor
        // Fresh directional whip on every slap, including rapid combos.
        spring.tick(dt: 1.0 / 60.0)
        hitstopLeft = 0.035
        mood = .impact
        moodTime = 0.28
        damage.register(cheek: event.cheek, force: event.force)
        whippedSide = event.cheek == .viewerLeft ? -1 : 1
        if event.force == .heavy || combo >= 3 {
            starsActive = true
            starTime = 1.6
        }
        refreshDamageTexture(synchronously: false)
        applyPose()
    }

    var damageState: SlapDamageState { damage }
    var visibleMessyHairCount: Int { 0 }
    var hasFloatingCheekOverlay: Bool {
        root.findEntity(named: "slapCheekLeft") != nil || root.findEntity(named: "slapCheekRight") != nil
    }

    var skinMaterialName: String {
        guard let model = skinnedModel, let index = skinMaterialIndex, let materials = model.model?.materials, index < materials.count else {
            return ""
        }
        return materials[index].__resource.name
    }

    var hitstopActive: Bool { hitstopLeft > 0 }

    func resetLook() {
        spring.reset()
        torsoYaw = 0
        torsoYawVel = 0
        mood = .idle
        moodTime = 0
        starsActive = false
        starTime = 0
        hitstopLeft = 0
        damage = SlapDamageState()
        whippedSide = 0
        refreshDamageTexture(synchronously: true)
        birds.forEach { $0.isEnabled = false }
        applyPose()
    }

    private(set) var textureUploadCount = 0
    var dizzyOrbitAngle: Float { idleClock * 6 }

    var hasMouthOverlay: Bool {
        root.findEntity(named: "slapMouthAssembly") != nil
            || root.findEntity(named: "slapMouthCavity") != nil
            || root.findEntity(named: "slapMouthTeeth") != nil
            || root.findEntity(named: "slapMouthLip") != nil
    }

    var poseIsFinite: Bool {
        spring.yaw.isFinite && spring.pitch.isFinite && spring.roll.isFinite
            && idleClock.isFinite && torsoYaw.isFinite
    }

    func tick(dt: Float) {
        let step = dt.isFinite ? min(max(dt, 0.001), 0.05) : 0.016
        idleClock += step
        if !idleClock.isFinite { idleClock = 0 }
        if hitstopLeft > 0 {
            hitstopLeft = max(0, hitstopLeft - step)
        } else {
            spring.tick(dt: step)
            torsoYawVel += (-28 * torsoYaw - 6.4 * torsoYawVel) * step
            torsoYaw += torsoYawVel * step
            if !torsoYaw.isFinite { torsoYaw = 0 }
            if !torsoYawVel.isFinite { torsoYawVel = 0 }
            torsoYaw = min(max(torsoYaw, -0.28), 0.28)
        }
        applyPose()

        if moodTime > 0 {
            moodTime -= step
            if moodTime <= 0 {
                mood = mood == .impact ? .dazed : .idle
                moodTime = mood == .dazed ? 0.85 : 0
            }
        }

        if starsActive {
            starTime -= step
            let orbit = idleClock * 6
            let flap = sin(idleClock * 18) * 0.55
            for (index, bird) in birds.enumerated() {
                bird.isEnabled = starTime > 0
                let angle = orbit + Float(index) * (.pi * 2 / 3)
                let bob = sin(angle * 1.3 + idleClock * 4) * 0.008
                bird.position = Self.dizzyStarsOrigin + SIMD3<Float>(cos(angle) * 0.052, bob, sin(angle) * 0.032)
                let tangent = SIMD3<Float>(-sin(angle), 0, cos(angle))
                let heading = simd_length(tangent) > 0.001 ? simd_normalize(tangent) : SIMD3<Float>(0, 0, 1)
                bird.orientation = simd_quatf(from: SIMD3<Float>(0, 0, 1), to: heading)
                if index < birdWings.count {
                    birdWings[index].left.orientation = simd_quatf(angle: flap, axis: SIMD3<Float>(0, 0, 1))
                    birdWings[index].right.orientation = simd_quatf(angle: -flap, axis: SIMD3<Float>(0, 0, 1))
                }
            }
            if starTime <= 0 {
                starsActive = false
            }
        }
    }

    var currentYaw: Float { spring.yaw }
    var currentRoll: Float { spring.roll }
    var currentPitch: Float { spring.pitch }
    var targetYaw: Float { spring.targetYaw }

    func headNoseDirection() -> SIMD3<Float> {
        guard let model = skinnedModel, let index = headJointIndex, index < model.jointTransforms.count else {
            let yaw = spring.yaw
            return SIMD3<Float>(sin(yaw), 0, cos(yaw))
        }
        let rotation = modelSpaceTransform(index: index, transforms: model.jointTransforms).rotation
        return rotation.act(SIMD3<Float>(0, 0, 1))
    }

    var headJointYaw: Float {
        guard let model = skinnedModel, let index = headJointIndex, index < model.jointTransforms.count else {
            return spring.yaw
        }
        let rotation = modelSpaceTransform(index: index, transforms: model.jointTransforms).rotation
        let yawAxis = rotation.act(SIMD3<Float>(0, 0, 1))
        return atan2(yawAxis.x, yawAxis.z)
    }

    func headWorldPosition() -> SIMD3<Float> {
        headAnchor.convert(position: SIMD3<Float>(0, 0.0499, 0.07556), to: nil)
    }

    private func build(model: Entity) {
        root.name = "slapBustRoot"
        headAnchor.name = "slapHead"
        model.name = "slapBustModel"
        root.addChild(model)
        modelRoot = model

        let bounds = root.visualBounds(relativeTo: root)
        standingHeight = max(bounds.max.y, bounds.extents.y)
        if abs(bounds.min.y) > 0.002 {
            model.position.y -= bounds.min.y
        }

        if let skinned = Self.findHeadModel(in: model) {
            skinnedModel = skinned
            restJointTransforms = skinned.jointTransforms
            headJointIndex = Self.headJointIndex(in: skinned.jointNames)
            bodyJointIndex = skinned.jointNames.firstIndex(of: "Body")
            foundHeadJoint = headJointIndex != nil
            if let headJointIndex, headJointIndex < restJointTransforms.count {
                let rest = restJointTransforms[headJointIndex].translation
                jointTransformsAreModelSpace = simd_distance(rest, Self.headPivot) < 0.03
            }
        }

        root.addChild(headAnchor)
        prepareHeadTexture()
        attachFaceOverlays()
        applyPose()
    }

    var dizzyBirdCount: Int { birds.count }

    var dizzyBirdsAreComplete: Bool {
        birds.count == 3 && birds.allSatisfy { bird in
            bird.findEntity(named: "birdBody") != nil
                && bird.findEntity(named: "birdHead") != nil
                && bird.findEntity(named: "birdBeak") != nil
                && bird.findEntity(named: "birdWingL") != nil
                && bird.findEntity(named: "birdWingR") != nil
        }
    }

    private func attachFaceOverlays() {
        let palette: [UIColor] = [
            UIColor(red: 1.00, green: 0.84, blue: 0.22, alpha: 1),
            UIColor(red: 0.98, green: 0.72, blue: 0.28, alpha: 1),
            UIColor(red: 0.42, green: 0.74, blue: 0.98, alpha: 1)
        ]
        for index in 0..<3 {
            let bird = Self.makeBird(color: palette[index], name: "dizzyBird\(index)")
            bird.root.isEnabled = false
            bird.root.position = Self.dizzyStarsOrigin
            root.addChild(bird.root)
            birds.append(bird.root)
            birdWings.append((bird.leftWing, bird.rightWing))
        }
    }

    private static func makeBird(color: UIColor, name: String) -> (root: Entity, leftWing: Entity, rightWing: Entity) {
        let root = Entity()
        root.name = name
        let body = ModelEntity(mesh: MeshFactory.sphere(radius: 0.011), materials: [MaterialFactory.unlit(color)])
        body.name = "birdBody"
        body.scale = SIMD3<Float>(1.15, 0.92, 1.35)
        root.addChild(body)

        let head = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0072), materials: [MaterialFactory.unlit(color)])
        head.name = "birdHead"
        head.position = SIMD3<Float>(0, 0.006, 0.012)
        root.addChild(head)

        let beak = ModelEntity(
            mesh: MeshFactory.cone(height: 0.008, radius: 0.0024),
            materials: [MaterialFactory.unlit(UIColor(red: 1.0, green: 0.55, blue: 0.16, alpha: 1))]
        )
        beak.name = "birdBeak"
        beak.position = SIMD3<Float>(0, 0.005, 0.019)
        beak.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        root.addChild(beak)

        let eyeMat = MaterialFactory.unlit(UIColor(white: 0.08, alpha: 1))
        let eyeL = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0015), materials: [eyeMat])
        eyeL.name = "birdEyeL"
        eyeL.position = SIMD3<Float>(-0.0032, 0.0074, 0.016)
        root.addChild(eyeL)
        let eyeR = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0015), materials: [eyeMat])
        eyeR.name = "birdEyeR"
        eyeR.position = SIMD3<Float>(0.0032, 0.0074, 0.016)
        root.addChild(eyeR)

        let tail = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0045), materials: [MaterialFactory.unlit(color)])
        tail.name = "birdTail"
        tail.scale = SIMD3<Float>(0.7, 0.35, 1.3)
        tail.position = SIMD3<Float>(0, 0.001, -0.014)
        root.addChild(tail)

        let wingMesh = MeshFactory.sphere(radius: 0.007)
        let leftWing = ModelEntity(mesh: wingMesh, materials: [MaterialFactory.unlit(color)])
        leftWing.name = "birdWingL"
        leftWing.scale = SIMD3<Float>(1.5, 0.28, 0.7)
        leftWing.position = SIMD3<Float>(-0.012, 0.001, 0.0)
        root.addChild(leftWing)
        let rightWing = ModelEntity(mesh: wingMesh, materials: [MaterialFactory.unlit(color)])
        rightWing.name = "birdWingR"
        rightWing.scale = SIMD3<Float>(1.5, 0.28, 0.7)
        rightWing.position = SIMD3<Float>(0.012, 0.001, 0.0)
        root.addChild(rightWing)
        return (root, leftWing, rightWing)
    }

    private func prepareHeadTexture() {
        originalHeadImage = SlapDamageTexture.loadOriginalImage()
        guard let model = skinnedModel, let materials = model.model?.materials else { return }
        skinMaterialIndex = materials.firstIndex { material in
            material.__resource.name.localizedCaseInsensitiveContains("Skin")
        } ?? (materials.count > 1 ? 1 : 0)
    }

    func refreshDamageTexture(synchronously: Bool) {
        guard let originalHeadImage else { return }
        damageGeneration += 1
        let generation = damageGeneration
        let state = damage
        if synchronously {
            if let image = SlapDamageTexture.composite(state: state, original: originalHeadImage) {
                applyHeadTexture(image)
            }
            return
        }
        damageQueue.async { [weak self] in
            let image = SlapDamageTexture.composite(state: state, original: originalHeadImage)
            DispatchQueue.main.async {
                guard let self, self.damageGeneration == generation, let image else { return }
                self.applyHeadTexture(image)
            }
        }
    }

    private func applyHeadTexture(_ image: CGImage) {
        guard let model = skinnedModel, var mesh = model.model, let skinMaterialIndex, skinMaterialIndex < mesh.materials.count else {
            return
        }
        do {
            let texture: TextureResource
            if let damageTexture {
                try damageTexture.replace(withImage: image, options: .init(semantic: .color))
                texture = damageTexture
            } else {
                texture = try TextureResource.generate(from: image, withName: "slap-head-damage", options: .init(semantic: .color))
                damageTexture = texture
            }
            if var pbr = mesh.materials[skinMaterialIndex] as? PhysicallyBasedMaterial {
                pbr.baseColor = .init(texture: .init(texture))
                mesh.materials[skinMaterialIndex] = pbr
                model.model = mesh
                textureUploadCount += 1
            }
        } catch {
            return
        }
    }

    static func debugDamagedTexture() -> CGImage? {
        guard let original = loadOriginalImageForCheck() else { return nil }
        var state = SlapDamageState()
        state.register(cheek: .viewerLeft, force: .medium)
        state.register(cheek: .viewerLeft, force: .medium)
        state.register(cheek: .viewerRight, force: .heavy)
        state.register(cheek: .viewerLeft, force: .heavy)
        state.register(cheek: .viewerRight, force: .medium)
        return SlapDamageTexture.composite(state: state, original: original)
    }

    private static func loadOriginalImageForCheck() -> CGImage? {
        SlapDamageTexture.loadOriginalImage()
    }

    private func applyPose() {
        let breath = sin(idleClock * 1.55) * 0.010
        let sway = sin(idleClock * 0.72) * 0.016
        let yaw = (spring.yaw.isFinite ? spring.yaw : 0) + sway
        let pitch = (spring.pitch.isFinite ? spring.pitch : 0) + breath
        let roll = (spring.roll.isFinite ? spring.roll : 0) + sway * 0.25

        if let model = skinnedModel, let headJointIndex, headJointIndex < restJointTransforms.count {
            var transforms = restJointTransforms
            if let bodyJointIndex, bodyJointIndex < transforms.count {
                var body = transforms[bodyJointIndex]
                body.rotation = restJointTransforms[bodyJointIndex].rotation * simd_quatf(angle: torsoYaw, axis: SIMD3<Float>(0, 1, 0))
                transforms[bodyJointIndex] = body
            }
            var head = restJointTransforms[headJointIndex]
            let delta =
                simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
                * simd_quatf(angle: pitch, axis: SIMD3<Float>(1, 0, 0))
                * simd_quatf(angle: roll, axis: SIMD3<Float>(0, 0, 1))
            head.rotation = restJointTransforms[headJointIndex].rotation * delta
            transforms[headJointIndex] = head
            model.jointTransforms = transforms
            syncHeadAnchor(from: model)
        } else {
            modelRoot?.orientation =
                simd_quatf(angle: yaw + torsoYaw, axis: SIMD3<Float>(0, 1, 0))
                * simd_quatf(angle: pitch, axis: SIMD3<Float>(1, 0, 0))
                * simd_quatf(angle: roll, axis: SIMD3<Float>(0, 0, 1))
            headAnchor.position = Self.headPivot
            headAnchor.orientation = modelRoot?.orientation ?? simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        }

        if bodyJointIndex == nil {
            modelRoot?.orientation = simd_quatf(angle: torsoYaw * 0.45, axis: SIMD3<Float>(0, 1, 0))
        }
    }

    private func syncHeadAnchor(from model: ModelEntity) {
        guard let headJointIndex else { return }
        let head = modelSpaceTransform(index: headJointIndex, transforms: model.jointTransforms)
        // RealityKit reports the Head pose in the displayed Y-up bust space.
        // BustMesh sits under the USD -90° X correction, so converting through
        // that mesh would rotate the pivot a second time and drop the cheeks.
        let host = modelRoot ?? model
        headAnchor.position = host.position + host.orientation.act(head.translation)
        headAnchor.orientation = host.orientation * head.rotation
        headAnchor.scale = SIMD3<Float>(repeating: 1)
    }

    private func modelSpaceTransform(index: Int, transforms: [Transform]) -> Transform {
        guard index < transforms.count else { return Transform() }
        if jointTransformsAreModelSpace {
            return transforms[index]
        }
        guard let model = skinnedModel else { return transforms[index] }
        let names = model.jointNames
        var chain: [Int] = [index]
        var cursor = names[index]
        while let slash = cursor.lastIndex(of: "/") {
            cursor = String(cursor[..<slash])
            if let parent = names.firstIndex(of: cursor) {
                chain.append(parent)
            }
        }
        var matrix = matrix_identity_float4x4
        for joint in chain.reversed() {
            matrix *= transforms[joint].matrix
        }
        var transform = Transform()
        transform.matrix = matrix
        return transform
    }
}
