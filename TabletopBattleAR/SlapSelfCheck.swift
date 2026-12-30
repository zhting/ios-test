import CoreGraphics
import Foundation
import RealityKit
import simd

@MainActor
enum SlapSelfCheck {
    static func run() -> (passed: Bool, details: [String]) {
        var details: [String] = []
        var passed = true
        func check(_ name: String, _ ok: Bool) {
            details.append("\(ok ? "OK" : "FAIL") \(name)")
            if !ok { passed = false }
        }

        var detector = SlapSwipeDetector()
        let face = CGRect(x: 140, y: 280, width: 120, height: 150)
        let viewport = CGSize(width: 390, height: 844)
        _ = detector.updateHand(palm: CGPoint(x: 120, y: 340), viewport: viewport, faceBox: face, time: 1.00)
        let entryPalm = CGPoint(x: 158, y: 342)
        let leftToRight = detector.updateHand(palm: entryPalm, viewport: viewport, faceBox: face, time: 1.06)
        check("L->R swipe hits viewer-left cheek", leftToRight?.direction == .leftToRight && leftToRight?.cheek == .viewerLeft)
        check("L->R snaps classified", leftToRight != nil)
        check("contact fires when hand enters face zone", leftToRight != nil)

        let blocked = detector.updateHand(palm: CGPoint(x: 130, y: 340), viewport: viewport, faceBox: face, time: 1.12)
        check("cooldown blocks immediate second slap", blocked == nil)

        detector.tickCooldown(dt: 0.40)
        _ = detector.updateHand(palm: nil, viewport: viewport, faceBox: face, time: 1.90)
        _ = detector.updateHand(palm: CGPoint(x: 330, y: 338), viewport: viewport, faceBox: face, time: 2.00)
        let rightEntry = CGPoint(x: 236, y: 340)
        let rightToLeft = detector.updateHand(palm: rightEntry, viewport: viewport, faceBox: face, time: 2.05)
        check("R->L swipe hits viewer-right cheek", rightToLeft?.direction == .rightToLeft && rightToLeft?.cheek == .viewerRight)
        check("right contact fires inside generous face zone", rightToLeft != nil)

        detector.reset()
        let screenLeft = detector.screenSwipe(dx: 80, dy: 4, speed: 2.1, hitFace: true)
        check("screen L->R swipe", screenLeft?.direction == .leftToRight && screenLeft?.force == .medium)
        detector.tickCooldown(dt: 0.40)
        let screenRight = detector.screenSwipe(dx: -90, dy: 3, speed: 3.4, hitFace: true)
        check("screen R->L heavy swipe", screenRight?.direction == .rightToLeft && screenRight?.force == .heavy)

        check("light force tier", SlapSwipeDetector.force(for: 0.50) == .light)
        check("medium force tier", SlapSwipeDetector.force(for: 1.40) == .medium)
        check("heavy force tier", SlapSwipeDetector.force(for: 2.70) == .heavy)
        check("slow swipe ignored", SlapSwipeDetector.force(for: 0.20) == nil)

        var moderate = SlapSwipeDetector()
        let moderateFace = CGRect(x: 140, y: 280, width: 120, height: 150)
        _ = moderate.updateHand(palm: CGPoint(x: 70, y: 350), viewport: viewport, faceBox: moderateFace, time: 4.00)
        let moderateHit = moderate.updateHand(palm: CGPoint(x: 92, y: 350), viewport: viewport, faceBox: moderateFace, time: 4.08)
        check("moderate 0.7 width/s swipe triggers slap", moderateHit?.direction == .leftToRight)
        var phantom = SlapSwipeDetector()
        check("zero hands never slap", phantom.updateHand(palm: nil, viewport: viewport, faceBox: moderateFace, time: 5.00) == nil)

        check("slow swipe maps near speedFactor 0.25", abs(SlapSwipeDetector.speedFactor(for: 0.70) - 0.29) < 0.08)
        check("medium swipe maps near speedFactor 0.60", abs(SlapSwipeDetector.speedFactor(for: 1.90) - 0.60) < 0.08)
        check("fast swipe maps to speedFactor 1.0", SlapSwipeDetector.speedFactor(for: 3.6) == 1)

        func peakWhip(_ event: SlapEvent) -> (yaw: Float, roll: Float, pitch: Float) {
            var spring = SlapHeadSpring()
            spring.impulse(for: event)
            var bestYaw = spring.yaw
            var bestRoll = spring.roll
            var bestPitch = spring.pitch
            for _ in 0..<36 {
                spring.tick(dt: 1.0 / 60.0)
                if abs(spring.yaw) > abs(bestYaw) { bestYaw = spring.yaw }
                if abs(spring.roll) > abs(bestRoll) { bestRoll = spring.roll }
                if abs(spring.pitch) > abs(bestPitch) { bestPitch = spring.pitch }
            }
            return (bestYaw, bestRoll, bestPitch)
        }

        let lightLeft = SlapEvent(direction: .leftToRight, force: .light, cheek: .viewerLeft, speed: 1.0, speedFactor: 0.25)
        let mediumLeft = SlapEvent(direction: .leftToRight, force: .medium, cheek: .viewerLeft, speed: 1.9, speedFactor: 0.60)
        let heavyLeft = SlapEvent(direction: .leftToRight, force: .heavy, cheek: .viewerLeft, speed: 3.5, speedFactor: 1.0)
        let heavyRight = SlapEvent(direction: .rightToLeft, force: .heavy, cheek: .viewerRight, speed: -3.5, speedFactor: 1.0)
        let lightPeak = peakWhip(lightLeft)
        let mediumPeak = peakWhip(mediumLeft)
        let heavyPeak = peakWhip(heavyLeft)
        let rightPeak = peakWhip(heavyRight)
        check("vx > 0 produces positive yaw", lightPeak.yaw > 0 && mediumPeak.yaw > 0 && heavyPeak.yaw > 0)
        check("vx < 0 produces negative yaw", rightPeak.yaw < 0)
        check("L->R roll tilts crown right", heavyPeak.roll < 0)
        check("R->L roll tilts crown left", rightPeak.roll > 0)
        check("chin lifts on impact", heavyPeak.pitch < 0 && rightPeak.pitch < 0)
        check("light whip yaw stays about 18 to 25 degrees", degrees(lightPeak.yaw) >= 18 && degrees(lightPeak.yaw) <= 25)
        check("medium whip yaw stays about 42 to 55 degrees", degrees(mediumPeak.yaw) >= 42 && degrees(mediumPeak.yaw) <= 55)
        check("heavy whip yaw stays about 68 to 78 degrees", degrees(heavyPeak.yaw) >= 68 && degrees(heavyPeak.yaw) <= 78)
        check("light roll stays near 6 degrees", abs(degrees(lightPeak.roll) - 6) <= 2.2)
        check("medium roll stays near 14 degrees", abs(degrees(mediumPeak.roll) - 14) <= 3.0)
        check("heavy roll stays near 22 degrees", abs(degrees(heavyPeak.roll) - 22) <= 3.5)
        check("faster swipe whips farther", degrees(heavyPeak.yaw) > degrees(mediumPeak.yaw) + 8 && degrees(mediumPeak.yaw) > degrees(lightPeak.yaw) + 8)

        var spring = SlapHeadSpring()
        spring.impulse(for: mediumLeft)
        var peak = abs(spring.yaw)
        for _ in 0..<18 {
            spring.tick(dt: 1.0 / 60.0)
            peak = max(peak, abs(spring.yaw))
        }
        for _ in 0..<90 {
            spring.tick(dt: 1.0 / 60.0)
        }
        check("spring recoils toward rest", abs(spring.yaw) < peak * 0.55)

        let plane = MeshFactory.plane(width: 0.040, depth: 0.028, cornerRadius: 0.020)
        check("safe slap plane geometry", plane.bounds.extents.x > 0)
        let box = MeshFactory.box(size: SIMD3<Float>(0.16, 0.07, 0.08), cornerRadius: 0.012)
        check("safe slap box geometry", box.bounds.extents.y > 0)

        check("slap bust usdz bundled", SlapBustAssetLoader.bundleURL() != nil)
        check("rocketbox license bundled", SlapBustAssetLoader.licenseBundled())
        do {
            let model = try SlapBustAssetLoader.loadSynchronously()
            let headModel = SlapBustRig.findHeadModel(in: model)
            check("slap bust loads in RealityKit", true)
            check("slap bust finds Head joint", headModel != nil)
            let bust = SlapBustRig.make(model: model)
            check("bust root named", bust.root.name == "slapBustRoot")
            check("bust height in range", bust.standingHeight >= 0.24 && bust.standingHeight <= 0.28)
            let modelBaseY = bust.root.findEntity(named: "slapBustModel")?.visualBounds(relativeTo: bust.root).min.y ?? -1
            check("bust base sits near y=0", abs(modelBaseY) < 0.01)
            check("bust overlays stay above the table", bust.root.visualBounds(relativeTo: bust.root).min.y > -0.01)
            let headAnchor = bust.root.findEntity(named: "slapHead")
            check("bust has head anchor", headAnchor != nil)
            if let headAnchor {
                let pivot = headAnchor.position(relativeTo: bust.root)
                check(
                    "head anchor sits on the Head pivot",
                    simd_distance(pivot, SlapBustRig.headPivot) < 0.02
                )
            } else {
                check("head anchor sits on the Head pivot", false)
            }
            check("floating cheek discs removed", !bust.hasFloatingCheekOverlay)
            check("messy hair stays removed", bust.visibleMessyHairCount == 0)
            check("circular impact flash removed", bust.root.findEntity(named: "slapFlashCore") == nil)
            check("head color texture bundled", SlapDamageTexture.bundledURL() != nil)
            check("damage texture targets the head skin", bust.skinMaterialName.localizedCaseInsensitiveContains("Skin"))
            check("bust drives Head joint", bust.foundHeadJoint)
            bust.applySlap(heavyLeft, combo: 1)
            for _ in 0..<18 {
                bust.tick(dt: 1.0 / 60.0)
            }
            let leftNose = bust.headNoseDirection()
            check(
                "vx > 0 rotates nose +Z toward +X",
                bust.currentYaw > 0.2 && leftNose.x > 0.15 && leftNose.z > 0
            )
            bust.resetLook()
            bust.applySlap(heavyRight, combo: 1)
            for _ in 0..<18 {
                bust.tick(dt: 1.0 / 60.0)
            }
            let rightNose = bust.headNoseDirection()
            check(
                "vx < 0 rotates nose +Z toward -X",
                bust.currentYaw < -0.2 && rightNose.x < -0.15 && rightNose.z > 0
            )
            bust.resetLook()
            if let leftToRight {
                bust.applySlap(leftToRight, combo: 1)
                let heldYaw = bust.currentYaw
                check("impact hitstop starts on contact", bust.hitstopActive && abs(heldYaw) > 0.005)
                bust.tick(dt: 1.0 / 60.0)
                bust.tick(dt: 1.0 / 60.0)
                check("hitstop holds head for two frames", abs(bust.currentYaw - heldYaw) < 0.002)
                for _ in 0..<8 {
                    bust.tick(dt: 1.0 / 60.0)
                }
                check("slap turns Head joint", abs(bust.headJointYaw) > 0.01 || abs(bust.currentYaw) > 0.02)
                check("first slap flushes the struck cheek", bust.damageState.viewerLeftFlush > 0.2 && bust.damageState.viewerLeftBlood == 0)
                check("messy hair stays removed after slap", bust.visibleMessyHairCount == 0)
            } else {
                check("impact hitstop starts on contact", false)
                check("hitstop holds head for two frames", false)
                check("slap turns Head joint", false)
                check("first slap flushes the struck cheek", false)
                check("messy hair stays removed after slap", false)
            }
            if let rightToLeft {
                bust.applySlap(rightToLeft, combo: 2)
                bust.applySlap(rightToLeft, combo: 3)
                check("repeated slaps deepen cheek flush", bust.damageState.viewerRightFlush > 0.7)
                check("blood appears after repeated or heavy slaps", bust.damageState.viewerRightBlood > 0.2)
                check("later slaps still skip messy hair", bust.visibleMessyHairCount == 0)
            } else {
                check("repeated slaps deepen cheek flush", false)
                check("blood appears after repeated or heavy slaps", false)
                check("later slaps still skip messy hair", false)
            }
            bust.resetLook()
            check("reset clears cheek flush and blood", bust.damageState.isClean && bust.damageState.injuryLevel == 0)
            check("reset keeps messy hair removed", bust.visibleMessyHairCount == 0)
            check("dizzy icons are three cartoon birds", bust.dizzyBirdsAreComplete && bust.dizzyBirdCount == 3)
            check("slap bust has no mouth overlay", bust.hasMouthOverlay == false && bust.headMeshSwapCount == 0)
            let stress = runRapidSlapStress(bust: bust)
            check("rapid slap stress keeps scene and audio alive", stress)
            var idle = SlapSwipeDetector()
            check("no palm means no slap", idle.updateHand(palm: nil, viewport: viewport, faceBox: face, time: 3) == nil)
        } catch {
            check("slap bust loads in RealityKit", false)
            check("slap bust finds Head joint", false)
        }
        let occluder = HandOcclusionRig()
        let occlusionMaterial = HandOcclusionRig.makeMaterial()
        check("hand occluder uses depth-only occlusion", occluder.usesDepthOnlyOcclusion)
        check("occlusion material ignores dynamic lighting", occlusionMaterial.receivesDynamicLighting == false)
        let nudge = HandOcclusionRig.cameraNudge(from: SIMD3<Float>(0, 0.2, 0), camera: SIMD3<Float>(0, 0.2, 0.4))
        check("slap sweep nudges occluder toward camera", abs(simd_length(nudge) - HandOcclusionRig.slapNudge) < 0.0005 && nudge.z > 0)
        occluder.hide()
        check("hand occluder hides without a tracked hand", occluder.root.isEnabled == false && occluder.isHidden)
        let wrist = SIMD3<Float>(0, 0.10, 0)
        let pose = HandOccluderPose(
            palm: SIMD3<Float>(0, 0.14, 0.01),
            wrist: wrist,
            bases: [
                SIMD3<Float>(-0.018, 0.13, 0.01),
                SIMD3<Float>(-0.016, 0.16, 0.01),
                SIMD3<Float>(0.000, 0.165, 0.01),
                SIMD3<Float>(0.014, 0.16, 0.01),
                SIMD3<Float>(0.026, 0.15, 0.01)
            ],
            mids: [
                SIMD3<Float>(-0.022, 0.145, 0.012),
                SIMD3<Float>(-0.016, 0.185, 0.012),
                SIMD3<Float>(0.000, 0.195, 0.012),
                SIMD3<Float>(0.014, 0.188, 0.012),
                SIMD3<Float>(0.026, 0.175, 0.012)
            ],
            tips: [
                SIMD3<Float>(-0.024, 0.16, 0.014),
                SIMD3<Float>(-0.016, 0.21, 0.014),
                SIMD3<Float>(0.000, 0.22, 0.014),
                SIMD3<Float>(0.014, 0.21, 0.014),
                SIMD3<Float>(0.026, 0.195, 0.014)
            ]
        )
        occluder.update(pose: pose, cameraPosition: SIMD3<Float>(0, 0.14, 0.4), nudgeTowardCamera: false)
        check("no oversized wrist occlusion disc", occluder.hasBelowWristDisc == false && occluder.palmUsesSphere == false)
        check("occlusion radius stays inside the hand", occluder.maxOcclusionRadius <= HandOcclusionRig.maxPalmRadius + 0.001)
        check("palm pad stays above the wrist", occluder.root.findEntity(named: "handOccluderPalm")?.position.y ?? -1 > wrist.y)
        occluder.hide()

        check("pain clips bundled and load", SlapPainVoice.allClipsLoad() && SlapPainVoice.clips.count >= 8)
        check("pain clips are the real-human recordings", SlapPainVoice.bundledClipsMatchHumanRecordings())
        check("pain and slap clips are loud enough", SlapPainVoice.loudnessPasses())
        check("pain picker never repeats back-to-back", SlapAudioEngine.smokeTestPainPicker())
        check("slap scene disables LiDAR mesh occlusion", SlapSession.usesLiDARMeshOcclusion == false)

        if let original = SlapDamageTexture.loadOriginalImage() {
            var progressive = SlapDamageState()
            var lastLevel: Float = -1
            var lastWelts = -1
            var monotonic = true
            var firstScore: Float = 0
            var lastScore: Float = 0
            for slap in 1...15 {
                progressive.register(cheek: slap % 2 == 0 ? .viewerRight : .viewerLeft, force: slap >= 10 ? .heavy : .medium)
                let score = SlapDamageTexture.injurySignature(state: progressive, original: original)
                if progressive.injuryLevel <= lastLevel || progressive.weltCount <= lastWelts {
                    monotonic = false
                }
                if slap == 1 { firstScore = score }
                lastLevel = progressive.injuryLevel
                lastWelts = progressive.weltCount
                lastScore = score
            }
            check(
                "injury level rises across slaps 1 to 15",
                monotonic && progressive.totalSlaps == 15 && progressive.bandaid && lastScore > firstScore
            )
            progressive = SlapDamageState()
            check("reset clears progressive injuries", progressive.isClean)
        } else {
            check("injury level rises across slaps 1 to 15", false)
            check("reset clears progressive injuries", false)
        }

        let rescue = FastSwipeRescueSelfCheck.run()
        details.append(contentsOf: rescue.details)
        if !rescue.passed { passed = false }

        if let original = SlapDamageTexture.loadOriginalImage(),
           let damaged = SlapBustRig.debugDamagedTexture() {
            let leftBefore = SlapDamageTexture.pixel(in: original, uv: SlapHeadUV.viewerLeftCheek)
            let leftAfter = SlapDamageTexture.pixel(in: damaged, uv: SlapHeadUV.viewerLeftCheek)
            let mouth = SIMD2<Float>(SlapHeadUV.viewerLeftMouth.x, SlapHeadUV.viewerLeftMouth.y - 0.02)
            let mouthBefore = SlapDamageTexture.pixel(in: original, uv: mouth)
            let mouthAfter = SlapDamageTexture.pixel(in: damaged, uv: mouth)
            let clean = SlapDamageTexture.composite(state: SlapDamageState(), original: original)
            let restored = clean.flatMap { SlapDamageTexture.pixel(in: $0, uv: SlapHeadUV.viewerLeftCheek) }
            check("damaged head texture is not black", (leftAfter?.r ?? 0) > 40)
            check(
                "cheek blush darkens the struck cheek",
                leftBefore != nil && leftAfter != nil && Int(leftAfter!.r) + Int(leftAfter!.g) < Int(leftBefore!.r) + Int(leftBefore!.g)
            )
            check(
                "mouth-corner blood darkens the lip path",
                mouthBefore != nil && mouthAfter != nil && Int(mouthAfter!.r) < Int(mouthBefore!.r) - 4
            )
            check(
                "clean composite restores the original cheek",
                leftBefore != nil && restored != nil && abs(Int(leftBefore!.r) - Int(restored!.r)) <= 2
            )
            if let png = SlapDamageTexture.pngData(from: damaged) {
                let artifact = URL(fileURLWithPath: "/opt/cursor/artifacts/damaged_head_uv_check.png")
                try? FileManager.default.createDirectory(at: artifact.deletingLastPathComponent(), withIntermediateDirectories: true)
                let wroteArtifact = (try? png.write(to: artifact)) != nil
                let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("damaged_head_uv_check.png")
                try? png.write(to: fallback)
                check("damaged UV debug image saved", wroteArtifact || FileManager.default.fileExists(atPath: fallback.path))
            } else {
                check("damaged UV debug image saved", false)
            }
        } else {
            check("damaged head texture is not black", false)
            check("cheek blush darkens the struck cheek", false)
            check("mouth-corner blood darkens the lip path", false)
            check("clean composite restores the original cheek", false)
            check("damaged UV debug image saved", false)
        }

        check("slap audio buffers", SlapAudioEngine.smokeTestBuffers())

        return (passed, details)
    }

    private static func runRapidSlapStress(bust: SlapBustRig) -> Bool {
        let audio = SlapAudioEngine()
        bust.resetLook()
        let uploadsBefore = bust.textureUploadCount
        var leftYaw: Float = 0
        var rightYaw: Float = 0
        var birdAngle = bust.dizzyOrbitAngle
        var birdsMoved = false
        var motionAfterFirstSlap = false
        var yawAfterFirstSlap: Float = 0

        for slap in 1...30 {
            let left = slap % 2 == 1
            let event = SlapEvent(
                direction: left ? .leftToRight : .rightToLeft,
                force: .heavy,
                cheek: left ? .viewerLeft : .viewerRight,
                speed: left ? 2.8 : -2.8,
                speedFactor: 1
            )
            bust.applySlap(event, combo: slap)
            audio.playSlap(.heavy, speedFactor: 1)
            for _ in 0..<15 {
                bust.tick(dt: 1.0 / 60.0)
                if bust.dizzyOrbitAngle > birdAngle + 0.01 {
                    birdsMoved = true
                }
                birdAngle = bust.dizzyOrbitAngle
            }
            if slap == 1 {
                leftYaw = bust.currentYaw
                yawAfterFirstSlap = bust.currentYaw
            }
            if slap == 2 { rightYaw = bust.currentYaw }
            if slap > 1, abs(bust.currentYaw - yawAfterFirstSlap) > 0.04 || bust.dizzyOrbitAngle > 0.2 {
                motionAfterFirstSlap = true
            }
        }

        bust.refreshDamageTexture(synchronously: true)
        let uploadsAfterSlaps = bust.textureUploadCount
        for _ in 0..<150 {
            bust.tick(dt: 1.0 / 60.0)
        }
        let uploadsAfterIdle = bust.textureUploadCount

        let hashesOK = SlapPainVoice.bundledClipsMatchHumanRecordings()
        return birdsMoved
            && leftYaw > 0.05
            && rightYaw < -0.05
            && abs(bust.currentYaw) < 0.20
            && audio.slapTriggerCount == 30
            && uploadsAfterIdle == uploadsAfterSlaps
            && uploadsAfterSlaps > uploadsBefore
            && hashesOK
            && motionAfterFirstSlap
            && bust.headMeshSwapCount == 0
            && bust.poseIsFinite
            && bust.hasMouthOverlay == false
    }

    private static func degrees(_ radians: Float) -> Float {
        abs(radians) * 180 / .pi
    }
}
