import RealityKit
import UIKit
import simd

enum Team {
    case blue
    case red

    var cacheKey: String { self == .blue ? "blue" : "red" }

    var primary: UIColor {
        switch self {
        case .blue: return UIColor(red: 0.22, green: 0.46, blue: 0.28, alpha: 1)
        case .red: return UIColor(red: 0.78, green: 0.28, blue: 0.18, alpha: 1)
        }
    }

    var cloth: UIColor {
        switch self {
        case .blue: return UIColor(red: 0.30, green: 0.52, blue: 0.34, alpha: 1)
        case .red: return UIColor(red: 0.86, green: 0.62, blue: 0.34, alpha: 1)
        }
    }

    var helmet: UIColor {
        switch self {
        case .blue: return UIColor(red: 0.16, green: 0.38, blue: 0.62, alpha: 1)
        case .red: return UIColor(red: 0.82, green: 0.22, blue: 0.16, alpha: 1)
        }
    }

    var accent: UIColor {
        switch self {
        case .blue: return UIColor(red: 0.42, green: 0.72, blue: 0.92, alpha: 1)
        case .red: return UIColor(red: 0.96, green: 0.78, blue: 0.32, alpha: 1)
        }
    }

    var visor: UIColor {
        UIColor(red: 0.08, green: 0.10, blue: 0.12, alpha: 1)
    }

    var glow: UIColor {
        switch self {
        case .blue: return UIColor(red: 0.42, green: 0.72, blue: 0.38, alpha: 1)
        case .red: return UIColor(red: 0.78, green: 0.62, blue: 0.28, alpha: 1)
        }
    }

    var tracer: UIColor {
        switch self {
        case .blue: return UIColor(red: 1.0, green: 0.88, blue: 0.28, alpha: 1)
        case .red: return UIColor(red: 1.0, green: 0.52, blue: 0.12, alpha: 1)
        }
    }

    var laser: UIColor {
        switch self {
        case .blue: return UIColor(red: 0.35, green: 0.95, blue: 0.42, alpha: 1)
        case .red: return UIColor(red: 1.0, green: 0.32, blue: 0.12, alpha: 1)
        }
    }
}

@MainActor
enum SoldierFactory {
    /// Chibi tabletop soldier, about 4.5 cm tall, feet at y = 0.
    static func makeSoldier(team: Team) -> Entity {
        let root = Entity()
        root.name = team == .blue ? "blueSoldier" : "redSoldier"

        let cloth = BattleAssetCache.pbr(key: "\(team.cacheKey)-cloth-toon", color: team.cloth, roughness: 0.78, metallic: 0.02)
        let armor = BattleAssetCache.pbr(key: "\(team.cacheKey)-armor-toon", color: team.primary, roughness: 0.62, metallic: 0.06)
        let helmetMat = BattleAssetCache.pbr(key: "\(team.cacheKey)-helmet-toon", color: team.helmet, roughness: 0.38, metallic: 0.12)
        let accent = BattleAssetCache.pbr(key: "\(team.cacheKey)-accent-toon", color: team.accent, roughness: 0.42, metallic: 0.16)
        let bootMat = BattleAssetCache.pbr(key: "boot-toon", color: UIColor(red: 0.16, green: 0.12, blue: 0.10, alpha: 1), roughness: 0.55, metallic: 0.08)
        let gloveMat = BattleAssetCache.pbr(key: "glove-toon", color: UIColor(red: 0.18, green: 0.16, blue: 0.14, alpha: 1), roughness: 0.66, metallic: 0.04)
        let gunMetal = BattleAssetCache.pbr(key: "gunmetal-toon", color: UIColor(white: 0.12, alpha: 1), roughness: 0.28, metallic: 0.78)
        let polymer = BattleAssetCache.pbr(key: "polymer-toon", color: UIColor(white: 0.18, alpha: 1), roughness: 0.52, metallic: 0.10)
        let skin = BattleAssetCache.pbr(key: "skin-toon", color: UIColor(red: 0.96, green: 0.76, blue: 0.62, alpha: 1), roughness: 0.62, metallic: 0.0)
        let goggleMat = BattleAssetCache.pbr(
            key: "goggle-toon",
            color: UIColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1),
            roughness: 0.08,
            metallic: 0.42,
            emissive: UIColor(red: 0.18, green: 0.28, blue: 0.36, alpha: 1),
            emissiveIntensity: 0.35
        )
        let eyeMat = BattleAssetCache.pbr(key: "eye-toon", color: UIColor(white: 0.06, alpha: 1), roughness: 0.25, metallic: 0.05)

        root.addChild(makeLeg(side: -1, cloth: cloth, armor: armor, boot: bootMat))
        root.addChild(makeLeg(side: 1, cloth: cloth, armor: armor, boot: bootMat))

        let torso = Entity()
        torso.name = "torso"
        torso.position = SIMD3<Float>(0, 0.0224, 0)
        root.addChild(torso)

        let pelvis = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0148, 0.0064, 0.0104), cornerRadius: 0.0016), materials: [cloth])
        pelvis.name = "pelvis"
        pelvis.position = SIMD3<Float>(0, -0.0062, 0)
        torso.addChild(pelvis)

        let belt = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0162, 0.0022, 0.0114), cornerRadius: 0.0006), materials: [polymer])
        belt.name = "utilityBelt"
        belt.position = SIMD3<Float>(0, -0.0034, 0.0004)
        torso.addChild(belt)

        for side: Float in [-1, 1] {
            let pouch = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0038, 0.0042, 0.0032), cornerRadius: 0.0007), materials: [armor])
            pouch.name = side < 0 ? "leftBeltPouch" : "rightBeltPouch"
            pouch.position = SIMD3<Float>(side * 0.0074, -0.0038, 0.0022)
            torso.addChild(pouch)
        }

        let vest = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0176, 0.0142, 0.0120), cornerRadius: 0.0020), materials: [armor])
        vest.name = "plateCarrier"
        vest.position = SIMD3<Float>(0, 0.0014, 0.0004)
        torso.addChild(vest)

        let plate = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0112, 0.0094, 0.0020), cornerRadius: 0.0008), materials: [helmetMat])
        plate.name = "frontPlate"
        plate.position = SIMD3<Float>(0, 0.0018, 0.0064)
        torso.addChild(plate)

        for (index, x) in [-0.0040, 0.0, 0.0040].enumerated() {
            let mag = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0030, 0.0062, 0.0024), cornerRadius: 0.0005), materials: [polymer])
            mag.name = "magPouch\(index)"
            mag.position = SIMD3<Float>(Float(x), -0.0012, 0.0076)
            torso.addChild(mag)
        }

        let backpack = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0124, 0.0126, 0.0060), cornerRadius: 0.0016), materials: [helmetMat])
        backpack.name = "backpack"
        backpack.position = SIMD3<Float>(0, 0.0018, -0.0080)
        torso.addChild(backpack)

        let antenna = ModelEntity(mesh: MeshFactory.cylinder(height: 0.012, radius: 0.0004, sides: 8), materials: [gunMetal])
        antenna.name = "radioAntenna"
        antenna.position = SIMD3<Float>(0.0036, 0.0104, -0.0086)
        torso.addChild(antenna)

        torso.addChild(makeArm(side: -1, cloth: cloth, armor: armor, accent: accent, glove: gloveMat))
        torso.addChild(makeArm(side: 1, cloth: cloth, armor: armor, accent: accent, glove: gloveMat))

        let neck = ModelEntity(mesh: MeshFactory.cylinder(height: 0.0032, radius: 0.0022, sides: 10), materials: [skin])
        neck.name = "neck"
        neck.position = SIMD3<Float>(0, 0.0096, 0.0002)
        torso.addChild(neck)

        let head = Entity()
        head.name = "head"
        head.position = SIMD3<Float>(0, 0.0146, 0.0006)
        torso.addChild(head)

        let skull = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0062), materials: [skin])
        skull.name = "face"
        skull.scale = SIMD3<Float>(1.02, 1.08, 0.98)
        skull.position = SIMD3<Float>(0, -0.0002, 0.0008)
        head.addChild(skull)

        for side: Float in [-1, 1] {
            let eye = ModelEntity(mesh: MeshFactory.sphere(radius: 0.00115), materials: [eyeMat])
            eye.name = side < 0 ? "leftEye" : "rightEye"
            eye.position = SIMD3<Float>(side * 0.0022, 0.0004, 0.0054)
            head.addChild(eye)
        }

        let mouth = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0026, 0.0007, 0.0006), cornerRadius: 0.0002), materials: [eyeMat])
        mouth.name = "mouth"
        mouth.position = SIMD3<Float>(0, -0.0022, 0.0056)
        head.addChild(mouth)

        let helmet = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0084), materials: [helmetMat])
        helmet.name = "helmet"
        helmet.position = SIMD3<Float>(0, 0.0024, -0.0004)
        helmet.scale = SIMD3<Float>(1.18, 0.78, 1.14)
        head.addChild(helmet)

        let brim = ModelEntity(mesh: MeshFactory.annulus(innerRadius: 0.0064, outerRadius: 0.0092), materials: [helmetMat])
        brim.name = "helmetBrim"
        brim.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        brim.position = SIMD3<Float>(0, -0.0010, 0.0036)
        head.addChild(brim)

        let rim = ModelEntity(mesh: MeshFactory.annulus(innerRadius: 0.0052, outerRadius: 0.0066), materials: [helmetMat])
        rim.name = "visorRim"
        rim.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        rim.position = SIMD3<Float>(0, -0.0004, 0.0052)
        head.addChild(rim)

        let nvg = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0030, 0.0020, 0.0022), cornerRadius: 0.0004), materials: [gunMetal])
        nvg.name = "nvgMount"
        nvg.position = SIMD3<Float>(0, 0.0052, 0.0050)
        head.addChild(nvg)

        let goggles = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0122, 0.0030, 0.0022), cornerRadius: 0.0008), materials: [goggleMat])
        goggles.name = "visor"
        goggles.position = SIMD3<Float>(0, 0.0006, 0.0062)
        head.addChild(goggles)

        for side: Float in [-1, 1] {
            let cup = ModelEntity(mesh: MeshFactory.cylinder(height: 0.0022, radius: 0.0024, sides: 10), materials: [polymer])
            cup.name = side < 0 ? "leftEarPro" : "rightEarPro"
            cup.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 0, 1))
            cup.position = SIMD3<Float>(side * 0.0076, 0.0002, 0.0002)
            head.addChild(cup)
        }

        let rifle = makeRifle(team: team, metal: gunMetal, polymer: polymer)
        rifle.name = "rifle"
        rifle.scale = SIMD3<Float>(repeating: 0.82)
        rifle.position = SIMD3<Float>(0.0020, -0.0010, 0.0104)
        torso.addChild(rifle)

        let shadow = ModelEntity(
            mesh: MeshFactory.cylinder(height: 0.00035, radius: 0.0064, sides: 16),
            materials: [BattleAssetCache.unlit(key: "soldier-soft-shadow", color: UIColor(white: 0.02, alpha: 1), opacity: 0.22)]
        )
        shadow.name = "contactShadow"
        shadow.position = SIMD3<Float>(0, 0.0003, 0)
        root.addChild(shadow)
        return root
    }

    static func makeSharedRifle() -> Entity {
        let metal = BattleAssetCache.pbr(key: "gunmetal-v2", color: UIColor(white: 0.09, alpha: 1), roughness: 0.26, metallic: 0.82)
        let polymer = BattleAssetCache.pbr(key: "polymer-v2", color: UIColor(white: 0.13, alpha: 1), roughness: 0.55, metallic: 0.12)
        let rifle = makeRifle(team: .blue, metal: metal, polymer: polymer)
        rifle.name = "rifle"
        return rifle
    }

    static func makeShadowDisc(name: String, width: Float, depth: Float) -> ModelEntity {
        let shadow = ModelEntity(
            mesh: MeshFactory.plane(width: width, depth: depth, cornerRadius: 0),
            materials: [BattleAssetCache.contactShadowMaterial()]
        )
        shadow.name = name
        return shadow
    }

    static func makeDrone() -> Entity {
        let root = Entity()
        root.name = "tacticalDrone"

        let chassis = BattleAssetCache.pbr(key: "drone-chassis-v3", color: UIColor(white: 0.16, alpha: 1), roughness: 0.34, metallic: 0.62)
        let carbon = BattleAssetCache.pbr(key: "drone-carbon-v3", color: UIColor(white: 0.08, alpha: 1), roughness: 0.38, metallic: 0.48)
        let metal = BattleAssetCache.pbr(key: "drone-metal-v3", color: UIColor(white: 0.34, alpha: 1), roughness: 0.18, metallic: 0.86)
        let glass = BattleAssetCache.pbr(key: "drone-glass-v3", color: UIColor(red: 0.18, green: 0.28, blue: 0.34, alpha: 1), roughness: 0.06, metallic: 0.22)
        let bladeMat = BattleAssetCache.pbr(key: "drone-blade-v3", color: UIColor(white: 0.12, alpha: 1), roughness: 0.42, metallic: 0.18)
        let blurMat = BattleAssetCache.unlit(key: "drone-blur-v3", color: UIColor(white: 0.18, alpha: 1), opacity: 0.22)
        let ledFront = BattleAssetCache.unlit(key: "drone-led-front", color: UIColor(red: 1.0, green: 0.92, blue: 0.78, alpha: 1))
        let ledRear = BattleAssetCache.unlit(key: "drone-led-rear", color: UIColor(red: 0.28, green: 0.95, blue: 0.42, alpha: 1))
        let ledSide = BattleAssetCache.unlit(key: "drone-led-side", color: UIColor(red: 1.0, green: 0.22, blue: 0.16, alpha: 1))

        let body = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.026, 0.010, 0.034), cornerRadius: 0.0032), materials: [chassis])
        body.name = "fuselage"
        root.addChild(body)

        let canopy = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.018, 0.006, 0.016), cornerRadius: 0.0022), materials: [glass])
        canopy.name = "canopy"
        canopy.position = SIMD3<Float>(0, 0.0064, 0.004)
        canopy.orientation = simd_quatf(angle: -0.28, axis: SIMD3<Float>(1, 0, 0))
        root.addChild(canopy)

        let gps = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0036), materials: [metal])
        gps.name = "gpsDome"
        gps.scale = SIMD3<Float>(1, 0.62, 1)
        gps.position = SIMD3<Float>(0, 0.0082, -0.006)
        root.addChild(gps)

        let core = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0022), materials: [metal])
        core.name = "topCore"
        core.position = SIMD3<Float>(0, 0.0104, -0.006)
        root.addChild(core)

        for side: Float in [-1, 1] {
            let rail = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0032, 0.0042, 0.018), cornerRadius: 0.0008), materials: [carbon])
            rail.name = side < 0 ? "leftBatteryRail" : "rightBatteryRail"
            rail.position = SIMD3<Float>(side * 0.0134, -0.001, -0.002)
            root.addChild(rail)

            let skid = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0018, 0.0014, 0.024), cornerRadius: 0.0004), materials: [metal])
            skid.name = side < 0 ? "leftSkid" : "rightSkid"
            skid.position = SIMD3<Float>(side * 0.008, -0.010, 0)
            root.addChild(skid)
        }

        let noseLed = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0015), materials: [ledFront])
        noseLed.name = "ledFront"
        noseLed.position = SIMD3<Float>(0, 0.001, 0.017)
        root.addChild(noseLed)
        let rearLed = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0014), materials: [ledRear])
        rearLed.name = "ledRear"
        rearLed.position = SIMD3<Float>(0, 0.001, -0.017)
        root.addChild(rearLed)
        let sideLed = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0012), materials: [ledSide])
        sideLed.name = "ledSide"
        sideLed.position = SIMD3<Float>(0.012, 0.001, 0.012)
        root.addChild(sideLed)

        let gimbal = Entity()
        gimbal.name = "gimbal"
        gimbal.position = SIMD3<Float>(0, -0.008, 0.008)
        root.addChild(gimbal)
        let pod = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0042), materials: [carbon])
        pod.name = "gimbalPod"
        gimbal.addChild(pod)
        let lens = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0022), materials: [glass])
        lens.name = "gimbalLens"
        lens.position = SIMD3<Float>(0, -0.001, 0.0032)
        gimbal.addChild(lens)

        let bay = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.012, 0.004, 0.010), cornerRadius: 0.0008), materials: [carbon])
        bay.name = "bombBay"
        bay.position = SIMD3<Float>(0, -0.0072, -0.006)
        root.addChild(bay)
        for side: Float in [-1, 1] {
            let ordnance = ModelEntity(mesh: MeshFactory.cylinder(height: 0.008, radius: 0.0016, sides: 8), materials: [metal])
            ordnance.name = side < 0 ? "bayBombL" : "bayBombR"
            ordnance.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
            ordnance.position = SIMD3<Float>(side * 0.0028, -0.0094, -0.006)
            root.addChild(ordnance)
        }

        let muzzle = Entity()
        muzzle.name = "droneMuzzle"
        muzzle.position = SIMD3<Float>(0, -0.006, 0.016)
        root.addChild(muzzle)

        let spotlight = ModelEntity(
            mesh: MeshFactory.cone(height: 0.16, radius: 0.045),
            materials: [BattleAssetCache.unlit(key: "drone-spot", color: UIColor(red: 0.85, green: 0.92, blue: 1.0, alpha: 1), opacity: 0.10)]
        )
        spotlight.name = "spotlight"
        spotlight.position = SIMD3<Float>(0, -0.006, 0)
        spotlight.isEnabled = false
        root.addChild(spotlight)

        let streak = ModelEntity(
            mesh: MeshFactory.annulus(innerRadius: 0.028, outerRadius: 0.034),
            materials: [BattleAssetCache.unlit(key: "drone-streak", color: UIColor(red: 0.95, green: 0.82, blue: 0.42, alpha: 1), opacity: 0.45)]
        )
        streak.name = "ledStreak"
        streak.isEnabled = false
        root.addChild(streak)

        let armOffsets: [SIMD3<Float>] = [
            SIMD3<Float>( 0.026, 0.0020,  0.021),
            SIMD3<Float>(-0.026, 0.0020,  0.021),
            SIMD3<Float>( 0.026, 0.0020, -0.021),
            SIMD3<Float>(-0.026, 0.0020, -0.021)
        ]
        for (index, offset) in armOffsets.enumerated() {
            let arm = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.028, 0.0032, 0.0048), cornerRadius: 0.0010), materials: [carbon])
            arm.name = "arm\(index)"
            arm.position = offset * 0.48
            arm.orientation = simd_quatf(angle: atan2(offset.x, offset.z), axis: SIMD3<Float>(0, 1, 0))
            root.addChild(arm)

            let motor = ModelEntity(mesh: MeshFactory.cylinder(height: 0.0052, radius: 0.0032, sides: 12), materials: [metal])
            motor.name = "motor\(index)"
            motor.position = offset + SIMD3<Float>(0, 0.0034, 0)
            root.addChild(motor)

            let shroud = ModelEntity(mesh: MeshFactory.annulus(innerRadius: 0.0096, outerRadius: 0.0114), materials: [carbon])
            shroud.name = "shroud\(index)"
            shroud.position = offset + SIMD3<Float>(0, 0.0062, 0)
            root.addChild(shroud)

            let rotor = Entity()
            rotor.name = "rotor\(index)"
            rotor.position = offset + SIMD3<Float>(0, 0.0064, 0)
            root.addChild(rotor)

            let blur = ModelEntity(mesh: MeshFactory.cylinder(height: 0.0004, radius: 0.0094, sides: 16), materials: [blurMat])
            blur.name = "rotorBlur\(index)"
            rotor.addChild(blur)

            let bladeA = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.017, 0.0005, 0.0022), cornerRadius: 0.0002), materials: [bladeMat])
            bladeA.name = "propBlade\(index)a"
            rotor.addChild(bladeA)
            let bladeB = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0022, 0.0005, 0.017), cornerRadius: 0.0002), materials: [bladeMat])
            bladeB.name = "propBlade\(index)b"
            rotor.addChild(bladeB)
        }

        return root
    }

    static func makeBomb() -> Entity {
        let root = Entity()
        root.name = "miniBomb"
        let bodyMat = BattleAssetCache.pbr(key: "bomb-body", color: UIColor(white: 0.16, alpha: 1), roughness: 0.34, metallic: 0.62)
        let band = BattleAssetCache.pbr(key: "bomb-band", color: UIColor(red: 0.85, green: 0.55, blue: 0.12, alpha: 1), roughness: 0.35, metallic: 0.3)
        let body = ModelEntity(mesh: MeshFactory.cylinder(height: 0.016, radius: 0.0034), materials: [bodyMat])
        root.addChild(body)
        let nose = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0034), materials: [bodyMat])
        nose.position = SIMD3<Float>(0, -0.008, 0)
        root.addChild(nose)
        let stripe = ModelEntity(mesh: MeshFactory.cylinder(height: 0.0022, radius: 0.0036), materials: [band])
        stripe.position = SIMD3<Float>(0, 0.001, 0)
        root.addChild(stripe)
        return root
    }

    static func makeGrenade() -> Entity {
        let root = Entity()
        root.name = "miniGrenade"
        let bodyMat = BattleAssetCache.pbr(key: "grenade-body", color: UIColor(white: 0.12, alpha: 1), roughness: 0.38, metallic: 0.42)
        let glow = BattleAssetCache.unlit(key: "grenade-glow", color: UIColor(red: 1.0, green: 0.62, blue: 0.16, alpha: 1))
        let body = ModelEntity(mesh: MeshFactory.sphere(radius: 0.0042), materials: [bodyMat])
        root.addChild(body)
        let stripe = ModelEntity(mesh: MeshFactory.cylinder(height: 0.0016, radius: 0.0044), materials: [glow])
        stripe.name = "grenadeGlow"
        root.addChild(stripe)
        return root
    }

    static let requiredPartNames: [String] = [
        "helmet", "helmetBrim", "visor", "nvgMount", "leftEarPro", "rightEarPro", "face", "leftEye", "rightEye", "mouth", "neck",
        "plateCarrier", "frontPlate", "magPouch0", "magPouch1", "magPouch2",
        "backpack", "radioAntenna", "utilityBelt", "leftBeltPouch", "rightBeltPouch",
        "leftShoulderPad", "rightShoulderPad",
        "rifle", "rifleReceiver", "rifleHandguard", "rifleBarrel", "rifleSuppressor",
        "rifleMagazine", "rifleOptic", "rifleStock", "muzzle",
        "leftUpperArm", "rightUpperArm", "leftForearm", "rightForearm",
        "leftGlove", "rightGlove",
        "leftThigh", "rightThigh", "leftShin", "rightShin",
        "leftKneePad", "rightKneePad", "leftBoot", "rightBoot",
        "contactShadow"
    ]

    private static func makeLeg(
        side: Float,
        cloth: PhysicallyBasedMaterial,
        armor: PhysicallyBasedMaterial,
        boot: PhysicallyBasedMaterial
    ) -> Entity {
        let thigh = Entity()
        thigh.name = side < 0 ? "leftThigh" : "rightThigh"
        thigh.position = SIMD3<Float>(side * 0.0044, 0.0186, 0)

        let thighMesh = ModelEntity(mesh: MeshFactory.cylinder(height: 0.0086, radius: 0.0033, sides: 12), materials: [cloth])
        thighMesh.position = SIMD3<Float>(0, -0.0043, 0)
        thigh.addChild(thighMesh)

        let shin = Entity()
        shin.name = side < 0 ? "leftShin" : "rightShin"
        shin.position = SIMD3<Float>(0, -0.0086, 0)
        thigh.addChild(shin)

        let shinMesh = ModelEntity(mesh: MeshFactory.cylinder(height: 0.0074, radius: 0.0030, sides: 12), materials: [cloth])
        shinMesh.position = SIMD3<Float>(0, -0.0037, 0)
        shin.addChild(shinMesh)

        let knee = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0058, 0.0036, 0.0032), cornerRadius: 0.0008), materials: [armor])
        knee.name = side < 0 ? "leftKneePad" : "rightKneePad"
        knee.position = SIMD3<Float>(0, 0.0003, 0.0024)
        shin.addChild(knee)

        let bootMesh = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0072, 0.0052, 0.0114), cornerRadius: 0.0012), materials: [boot])
        bootMesh.name = side < 0 ? "leftBoot" : "rightBoot"
        bootMesh.position = SIMD3<Float>(0, -0.0084, 0.0018)
        shin.addChild(bootMesh)

        return thigh
    }

    private static func makeArm(
        side: Float,
        cloth: PhysicallyBasedMaterial,
        armor: PhysicallyBasedMaterial,
        accent: PhysicallyBasedMaterial,
        glove: PhysicallyBasedMaterial
    ) -> Entity {
        let upper = Entity()
        upper.name = side < 0 ? "leftUpperArm" : "rightUpperArm"
        upper.position = SIMD3<Float>(side * 0.0106, 0.0056, 0.0006)

        let pauldron = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0064, 0.0040, 0.0064), cornerRadius: 0.0012), materials: [armor])
        pauldron.name = side < 0 ? "leftShoulderPad" : "rightShoulderPad"
        pauldron.position = SIMD3<Float>(side * 0.0010, 0.0018, 0)
        upper.addChild(pauldron)

        let stripe = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0056, 0.0011, 0.0056), cornerRadius: 0.0003), materials: [accent])
        stripe.position = SIMD3<Float>(side * 0.0010, 0.0036, 0)
        upper.addChild(stripe)

        let upperMesh = ModelEntity(mesh: MeshFactory.cylinder(height: 0.0084, radius: 0.0025, sides: 10), materials: [cloth])
        upperMesh.position = SIMD3<Float>(0, -0.0042, 0)
        upper.addChild(upperMesh)

        let forearm = Entity()
        forearm.name = side < 0 ? "leftForearm" : "rightForearm"
        forearm.position = SIMD3<Float>(0, -0.0084, 0)
        upper.addChild(forearm)

        let forearmMesh = ModelEntity(mesh: MeshFactory.cylinder(height: 0.0076, radius: 0.0023, sides: 10), materials: [cloth])
        forearmMesh.position = SIMD3<Float>(0, -0.0038, 0)
        forearm.addChild(forearmMesh)

        let hand = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0042, 0.0034, 0.0048), cornerRadius: 0.0008), materials: [glove])
        hand.name = side < 0 ? "leftGlove" : "rightGlove"
        hand.position = SIMD3<Float>(0, -0.0082, 0.0008)
        forearm.addChild(hand)

        upper.orientation = simd_quatf(angle: side < 0 ? 0.62 : 0.78, axis: SIMD3<Float>(1, 0, 0))
            * simd_quatf(angle: side * -0.22, axis: SIMD3<Float>(0, 0, 1))
        forearm.orientation = simd_quatf(angle: side < 0 ? 0.92 : 0.62, axis: SIMD3<Float>(1, 0, 0))
        return upper
    }

    private static func makeRifle(team: Team, metal: PhysicallyBasedMaterial, polymer: PhysicallyBasedMaterial) -> Entity {
        let rifle = Entity()

        let stock = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0028, 0.0046, 0.0084), cornerRadius: 0.0006), materials: [polymer])
        stock.name = "rifleStock"
        stock.position = SIMD3<Float>(0, 0.0002, -0.0086)
        rifle.addChild(stock)

        let receiver = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0034, 0.0044, 0.0124), cornerRadius: 0.0005), materials: [metal])
        receiver.name = "rifleReceiver"
        receiver.position = SIMD3<Float>(0, 0.0006, 0.0012)
        rifle.addChild(receiver)

        let handguard = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0036, 0.0034, 0.0092), cornerRadius: 0.0005), materials: [polymer])
        handguard.name = "rifleHandguard"
        handguard.position = SIMD3<Float>(0, 0.0004, 0.0114)
        rifle.addChild(handguard)

        let barrel = ModelEntity(mesh: MeshFactory.cylinder(height: 0.010, radius: 0.00085, sides: 8), materials: [metal])
        barrel.name = "rifleBarrel"
        barrel.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        barrel.position = SIMD3<Float>(0, 0.0008, 0.0186)
        rifle.addChild(barrel)

        let suppressor = ModelEntity(mesh: MeshFactory.cylinder(height: 0.0064, radius: 0.00135, sides: 10), materials: [metal])
        suppressor.name = "rifleSuppressor"
        suppressor.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        suppressor.position = SIMD3<Float>(0, 0.0008, 0.0254)
        rifle.addChild(suppressor)

        let magazine = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0024, 0.0084, 0.0036), cornerRadius: 0.0005), materials: [polymer])
        magazine.name = "rifleMagazine"
        magazine.position = SIMD3<Float>(0, -0.0052, 0.0016)
        magazine.orientation = simd_quatf(angle: 0.18, axis: SIMD3<Float>(1, 0, 0))
        rifle.addChild(magazine)

        let optic = ModelEntity(mesh: MeshFactory.box(size: SIMD3<Float>(0.0026, 0.0028, 0.0052), cornerRadius: 0.0004), materials: [metal])
        optic.name = "rifleOptic"
        optic.position = SIMD3<Float>(0, 0.0036, 0.0014)
        rifle.addChild(optic)

        let laser = ModelEntity(
            mesh: MeshFactory.box(size: SIMD3<Float>(0.0005, 0.0005, 0.055)),
            materials: [BattleAssetCache.unlit(key: "\(team.cacheKey)-laser", color: team.laser, opacity: 0.55)]
        )
        laser.name = "laser"
        laser.position = SIMD3<Float>(0.0022, -0.0004, 0.038)
        laser.isEnabled = false
        rifle.addChild(laser)

        let muzzle = Entity()
        muzzle.name = "muzzle"
        muzzle.position = SIMD3<Float>(0, 0.0008, 0.0292)
        rifle.addChild(muzzle)

        return rifle
    }
}
