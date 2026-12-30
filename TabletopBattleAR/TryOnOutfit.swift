import CoreGraphics
import UIKit

enum TryOnOutfit: String, CaseIterable, Identifiable {
    case suit
    case hanfu
    case cyber
    case hoodie
    case gown

    var id: String { rawValue }

    var title: String {
        switch self {
        case .suit: return "商务西装"
        case .hanfu: return "古装汉服"
        case .cyber: return "赛博战甲"
        case .hoodie: return "街头潮牌卫衣"
        case .gown: return "酒红礼服"
        }
    }

    var hasSleeves: Bool { self != .gown }
}

struct TryOnGarmentTextures {
    let outfit: TryOnOutfit
    let torso: CGImage
    let leftSleeve: CGImage?
    let rightSleeve: CGImage?

    var torsoSize: CGSize { CGSize(width: torso.width, height: torso.height) }
}

enum TryOnOutfitFactory {
    static let textureSize = 512

    private static var cache: [TryOnOutfit: TryOnGarmentTextures] = [:]

    static func textures(for outfit: TryOnOutfit) -> TryOnGarmentTextures {
        if let cached = cache[outfit] { return cached }
        let made = TryOnGarmentTextures(
            outfit: outfit,
            torso: drawTorso(outfit),
            leftSleeve: outfit.hasSleeves ? drawSleeve(outfit, mirrored: false) : nil,
            rightSleeve: outfit.hasSleeves ? drawSleeve(outfit, mirrored: true) : nil
        )
        cache[outfit] = made
        return made
    }

    static func preloadAll() {
        for outfit in TryOnOutfit.allCases {
            _ = textures(for: outfit)
        }
    }

    static func cachedCount() -> Int { cache.count }

    static func releaseCache() {
        cache.removeAll()
    }

    private static func pixelRenderer(size: CGSize) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format)
    }

    private static func drawTorso(_ outfit: TryOnOutfit) -> CGImage {
        let size = CGSize(width: textureSize, height: textureSize)
        let renderer = pixelRenderer(size: size)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            cg.clear(CGRect(origin: .zero, size: size))
            switch outfit {
            case .suit: drawSuitTorso(cg, size: size)
            case .hanfu: drawHanfuTorso(cg, size: size)
            case .cyber: drawCyberTorso(cg, size: size)
            case .hoodie: drawHoodieTorso(cg, size: size)
            case .gown: drawGownTorso(cg, size: size)
            }
            punchCollar(cg, size: size, outfit: outfit)
        }
        return image.cgImage!
    }

    private static func drawSleeve(_ outfit: TryOnOutfit, mirrored: Bool) -> CGImage {
        let size = CGSize(width: 256, height: 512)
        let renderer = pixelRenderer(size: size)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            cg.clear(CGRect(origin: .zero, size: size))
            if mirrored {
                cg.translateBy(x: size.width, y: 0)
                cg.scaleBy(x: -1, y: 1)
            }
            switch outfit {
            case .suit: drawSuitSleeve(cg, size: size)
            case .hanfu: drawHanfuSleeve(cg, size: size)
            case .cyber: drawCyberSleeve(cg, size: size)
            case .hoodie: drawHoodieSleeve(cg, size: size)
            case .gown: break
            }
        }
        return image.cgImage!
    }

    private static func punchCollar(_ cg: CGContext, size: CGSize, outfit: TryOnOutfit) {
        cg.saveGState()
        cg.setBlendMode(.destinationOut)
        let neck: CGRect
        switch outfit {
        case .suit:
            neck = CGRect(x: size.width * 0.38, y: size.height * 0.02, width: size.width * 0.24, height: size.height * 0.16)
        case .hanfu:
            neck = CGRect(x: size.width * 0.40, y: size.height * 0.01, width: size.width * 0.20, height: size.height * 0.14)
        case .cyber:
            neck = CGRect(x: size.width * 0.39, y: size.height * 0.02, width: size.width * 0.22, height: size.height * 0.13)
        case .hoodie:
            neck = CGRect(x: size.width * 0.37, y: size.height * 0.04, width: size.width * 0.26, height: size.height * 0.15)
        case .gown:
            neck = CGRect(x: size.width * 0.34, y: size.height * 0.00, width: size.width * 0.32, height: size.height * 0.18)
        }
        cg.fillEllipse(in: neck)
        cg.restoreGState()
    }

    private static func drawSuitTorso(_ cg: CGContext, size: CGSize) {
        let navy = UIColor(red: 0.10, green: 0.16, blue: 0.32, alpha: 1)
        let navyDark = UIColor(red: 0.07, green: 0.11, blue: 0.24, alpha: 1)
        let shirt = UIColor(red: 0.96, green: 0.96, blue: 0.94, alpha: 1)
        let tie = UIColor(red: 0.72, green: 0.12, blue: 0.16, alpha: 1)
        fillBody(cg, size: size, color: navy, insetX: 0.04, top: 0.05, bottom: 0.96, waist: 0.10)
        shadeVertical(cg, size: size, color: navyDark, alpha: 0.28)

        let shirtPath = UIBezierPath()
        shirtPath.move(to: CGPoint(x: size.width * 0.42, y: size.height * 0.12))
        shirtPath.addLine(to: CGPoint(x: size.width * 0.50, y: size.height * 0.34))
        shirtPath.addLine(to: CGPoint(x: size.width * 0.58, y: size.height * 0.12))
        shirtPath.close()
        shirt.setFill()
        shirtPath.fill()

        let leftLapel = UIBezierPath()
        leftLapel.move(to: CGPoint(x: size.width * 0.22, y: size.height * 0.12))
        leftLapel.addLine(to: CGPoint(x: size.width * 0.42, y: size.height * 0.12))
        leftLapel.addLine(to: CGPoint(x: size.width * 0.48, y: size.height * 0.40))
        leftLapel.addLine(to: CGPoint(x: size.width * 0.30, y: size.height * 0.28))
        leftLapel.close()
        navyDark.setFill()
        leftLapel.fill()

        let rightLapel = UIBezierPath()
        rightLapel.move(to: CGPoint(x: size.width * 0.78, y: size.height * 0.12))
        rightLapel.addLine(to: CGPoint(x: size.width * 0.58, y: size.height * 0.12))
        rightLapel.addLine(to: CGPoint(x: size.width * 0.52, y: size.height * 0.40))
        rightLapel.addLine(to: CGPoint(x: size.width * 0.70, y: size.height * 0.28))
        rightLapel.close()
        rightLapel.fill()

        let tiePath = UIBezierPath()
        tiePath.move(to: CGPoint(x: size.width * 0.47, y: size.height * 0.18))
        tiePath.addLine(to: CGPoint(x: size.width * 0.53, y: size.height * 0.18))
        tiePath.addLine(to: CGPoint(x: size.width * 0.545, y: size.height * 0.52))
        tiePath.addLine(to: CGPoint(x: size.width * 0.50, y: size.height * 0.58))
        tiePath.addLine(to: CGPoint(x: size.width * 0.455, y: size.height * 0.52))
        tiePath.close()
        tie.setFill()
        tiePath.fill()

        UIColor(red: 0.86, green: 0.78, blue: 0.42, alpha: 1).setFill()
        UIBezierPath(roundedRect: CGRect(x: size.width * 0.62, y: size.height * 0.30, width: size.width * 0.10, height: size.height * 0.035), cornerRadius: 2).fill()

        UIColor.white.withAlphaComponent(0.85).setFill()
        for y in [0.46, 0.56, 0.66] {
            UIBezierPath(ovalIn: CGRect(x: size.width * 0.485, y: size.height * y, width: 10, height: 10)).fill()
        }

        strokeSeam(cg, from: CGPoint(x: size.width * 0.50, y: size.height * 0.60), to: CGPoint(x: size.width * 0.50, y: size.height * 0.92), color: UIColor.white.withAlphaComponent(0.12))
    }

    private static func drawHanfuTorso(_ cg: CGContext, size: CGSize) {
        let celadon = UIColor(red: 0.62, green: 0.78, blue: 0.72, alpha: 1)
        let ivory = UIColor(red: 0.93, green: 0.90, blue: 0.82, alpha: 1)
        let crimson = UIColor(red: 0.72, green: 0.16, blue: 0.20, alpha: 1)
        fillBody(cg, size: size, color: celadon, insetX: 0.03, top: 0.05, bottom: 0.96, waist: 0.08)
        ivory.setFill()
        UIBezierPath(rect: CGRect(x: size.width * 0.18, y: size.height * 0.12, width: size.width * 0.64, height: size.height * 0.10)).fill()

        let collar = UIBezierPath()
        collar.move(to: CGPoint(x: size.width * 0.34, y: size.height * 0.12))
        collar.addLine(to: CGPoint(x: size.width * 0.50, y: size.height * 0.30))
        collar.addLine(to: CGPoint(x: size.width * 0.66, y: size.height * 0.12))
        collar.addLine(to: CGPoint(x: size.width * 0.60, y: size.height * 0.12))
        collar.addLine(to: CGPoint(x: size.width * 0.50, y: size.height * 0.24))
        collar.addLine(to: CGPoint(x: size.width * 0.40, y: size.height * 0.12))
        collar.close()
        crimson.setFill()
        collar.fill()

        crimson.setFill()
        UIBezierPath(roundedRect: CGRect(x: size.width * 0.16, y: size.height * 0.58, width: size.width * 0.68, height: size.height * 0.07), cornerRadius: 8).fill()
        UIColor(red: 0.86, green: 0.70, blue: 0.28, alpha: 1).setFill()
        UIBezierPath(ovalIn: CGRect(x: size.width * 0.46, y: size.height * 0.585, width: size.width * 0.08, height: size.height * 0.06)).fill()

        UIColor(red: 0.78, green: 0.28, blue: 0.32, alpha: 0.55).setStroke()
        for i in 0..<5 {
            let y = size.height * (0.34 + CGFloat(i) * 0.045)
            let path = UIBezierPath()
            path.move(to: CGPoint(x: size.width * 0.28, y: y))
            path.addQuadCurve(to: CGPoint(x: size.width * 0.72, y: y), controlPoint: CGPoint(x: size.width * 0.50, y: y + 10))
            path.lineWidth = 1.4
            path.stroke()
        }
    }

    private static func drawCyberTorso(_ cg: CGContext, size: CGSize) {
        let plate = UIColor(red: 0.12, green: 0.14, blue: 0.16, alpha: 1)
        let bevel = UIColor(red: 0.28, green: 0.32, blue: 0.36, alpha: 1)
        let cyan = UIColor(red: 0.18, green: 0.92, blue: 0.96, alpha: 1)
        fillBody(cg, size: size, color: plate, insetX: 0.05, top: 0.06, bottom: 0.95, waist: 0.12)

        bevel.setStroke()
        for inset in [0.16, 0.22] {
            let rect = CGRect(x: size.width * inset, y: size.height * 0.18, width: size.width * (1 - inset * 2), height: size.height * 0.62)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 16)
            path.lineWidth = 3
            path.stroke()
        }

        cyan.setFill()
        UIBezierPath(ovalIn: CGRect(x: size.width * 0.42, y: size.height * 0.34, width: size.width * 0.16, height: size.width * 0.16)).fill()
        UIColor.white.withAlphaComponent(0.85).setFill()
        UIBezierPath(ovalIn: CGRect(x: size.width * 0.465, y: size.height * 0.385, width: size.width * 0.07, height: size.width * 0.07)).fill()

        UIColor(red: 0.18, green: 0.22, blue: 0.26, alpha: 1).setFill()
        UIBezierPath(roundedRect: CGRect(x: size.width * 0.08, y: size.height * 0.14, width: size.width * 0.22, height: size.height * 0.12), cornerRadius: 10).fill()
        UIBezierPath(roundedRect: CGRect(x: size.width * 0.70, y: size.height * 0.14, width: size.width * 0.22, height: size.height * 0.12), cornerRadius: 10).fill()

        cyan.withAlphaComponent(0.7).setStroke()
        strokeSeam(cg, from: CGPoint(x: size.width * 0.28, y: size.height * 0.62), to: CGPoint(x: size.width * 0.72, y: size.height * 0.62), color: cyan.withAlphaComponent(0.55))
        strokeSeam(cg, from: CGPoint(x: size.width * 0.30, y: size.height * 0.74), to: CGPoint(x: size.width * 0.70, y: size.height * 0.74), color: cyan.withAlphaComponent(0.40))
    }

    private static func drawHoodieTorso(_ cg: CGContext, size: CGSize) {
        let orange = UIColor(red: 0.93, green: 0.46, blue: 0.16, alpha: 1)
        let charcoal = UIColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 1)
        fillBody(cg, size: size, color: orange, insetX: 0.03, top: 0.06, bottom: 0.96, waist: 0.09)
        charcoal.setFill()
        UIBezierPath(rect: CGRect(x: size.width * 0.09, y: size.height * 0.12, width: size.width * 0.28, height: size.height * 0.83)).fill()

        charcoal.setFill()
        let hood = UIBezierPath()
        hood.move(to: CGPoint(x: size.width * 0.30, y: size.height * 0.16))
        hood.addQuadCurve(to: CGPoint(x: size.width * 0.70, y: size.height * 0.16), controlPoint: CGPoint(x: size.width * 0.50, y: size.height * 0.02))
        hood.addLine(to: CGPoint(x: size.width * 0.62, y: size.height * 0.22))
        hood.addQuadCurve(to: CGPoint(x: size.width * 0.38, y: size.height * 0.22), controlPoint: CGPoint(x: size.width * 0.50, y: size.height * 0.12))
        hood.close()
        hood.fill()

        UIColor.white.withAlphaComponent(0.9).setStroke()
        let leftCord = UIBezierPath()
        leftCord.move(to: CGPoint(x: size.width * 0.46, y: size.height * 0.20))
        leftCord.addLine(to: CGPoint(x: size.width * 0.44, y: size.height * 0.38))
        leftCord.lineWidth = 3
        leftCord.stroke()
        let rightCord = UIBezierPath()
        rightCord.move(to: CGPoint(x: size.width * 0.54, y: size.height * 0.20))
        rightCord.addLine(to: CGPoint(x: size.width * 0.56, y: size.height * 0.38))
        rightCord.lineWidth = 3
        rightCord.stroke()

        UIColor.white.setFill()
        let graphic = "潮" as NSString
        graphic.draw(at: CGPoint(x: size.width * 0.42, y: size.height * 0.40), withAttributes: [
            .font: UIFont.systemFont(ofSize: 54, weight: .black),
            .foregroundColor: UIColor.white
        ])

        charcoal.withAlphaComponent(0.55).setFill()
        UIBezierPath(roundedRect: CGRect(x: size.width * 0.28, y: size.height * 0.68, width: size.width * 0.44, height: size.height * 0.16), cornerRadius: 18).fill()
    }

    private static func drawGownTorso(_ cg: CGContext, size: CGSize) {
        let wine = UIColor(red: 0.48, green: 0.08, blue: 0.16, alpha: 1)
        let wineLight = UIColor(red: 0.68, green: 0.16, blue: 0.26, alpha: 1)
        fillBody(cg, size: size, color: wine, insetX: 0.08, top: 0.12, bottom: 0.97, waist: 0.16, shoulders: false)

        let neckline = UIBezierPath()
        neckline.move(to: CGPoint(x: size.width * 0.30, y: size.height * 0.20))
        neckline.addQuadCurve(to: CGPoint(x: size.width * 0.50, y: size.height * 0.30), controlPoint: CGPoint(x: size.width * 0.38, y: size.height * 0.30))
        neckline.addQuadCurve(to: CGPoint(x: size.width * 0.70, y: size.height * 0.20), controlPoint: CGPoint(x: size.width * 0.62, y: size.height * 0.30))
        wineLight.setStroke()
        neckline.lineWidth = 4
        neckline.stroke()

        cg.saveGState()
        cg.setBlendMode(.plusLighter)
        wineLight.withAlphaComponent(0.28).setFill()
        UIBezierPath(ovalIn: CGRect(x: size.width * 0.34, y: size.height * 0.28, width: size.width * 0.18, height: size.height * 0.42)).fill()
        cg.restoreGState()

        wineLight.withAlphaComponent(0.35).setStroke()
        for i in 0..<4 {
            let path = UIBezierPath()
            let x = size.width * (0.34 + CGFloat(i) * 0.08)
            path.move(to: CGPoint(x: x, y: size.height * 0.36))
            path.addQuadCurve(to: CGPoint(x: x + 8, y: size.height * 0.90), controlPoint: CGPoint(x: x - 10, y: size.height * 0.62))
            path.lineWidth = 1.5
            path.stroke()
        }
    }

    private static func drawSuitSleeve(_ cg: CGContext, size: CGSize) {
        UIColor(red: 0.10, green: 0.16, blue: 0.32, alpha: 1).setFill()
        sleevePath(size: size, topWidth: 0.78, bottomWidth: 0.52).fill()
        UIColor(red: 0.96, green: 0.96, blue: 0.94, alpha: 1).setFill()
        UIBezierPath(rect: CGRect(x: size.width * 0.24, y: size.height * 0.86, width: size.width * 0.52, height: size.height * 0.08)).fill()
        UIColor.white.withAlphaComponent(0.8).setFill()
        UIBezierPath(ovalIn: CGRect(x: size.width * 0.46, y: size.height * 0.875, width: 10, height: 10)).fill()
    }

    private static func drawHanfuSleeve(_ cg: CGContext, size: CGSize) {
        UIColor(red: 0.62, green: 0.78, blue: 0.72, alpha: 1).setFill()
        sleevePath(size: size, topWidth: 0.70, bottomWidth: 0.92).fill()
        UIColor(red: 0.72, green: 0.16, blue: 0.20, alpha: 1).setFill()
        UIBezierPath(rect: CGRect(x: size.width * 0.06, y: size.height * 0.88, width: size.width * 0.88, height: size.height * 0.06)).fill()
    }

    private static func drawCyberSleeve(_ cg: CGContext, size: CGSize) {
        UIColor(red: 0.14, green: 0.16, blue: 0.18, alpha: 1).setFill()
        sleevePath(size: size, topWidth: 0.74, bottomWidth: 0.50).fill()
        UIColor(red: 0.18, green: 0.92, blue: 0.96, alpha: 0.85).setStroke()
        for y in [0.28, 0.48, 0.68] {
            let path = UIBezierPath()
            path.move(to: CGPoint(x: size.width * 0.22, y: size.height * y))
            path.addLine(to: CGPoint(x: size.width * 0.78, y: size.height * y))
            path.lineWidth = 3
            path.stroke()
        }
    }

    private static func drawHoodieSleeve(_ cg: CGContext, size: CGSize) {
        UIColor(red: 0.93, green: 0.46, blue: 0.16, alpha: 1).setFill()
        sleevePath(size: size, topWidth: 0.76, bottomWidth: 0.50).fill()
        UIColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 1).setFill()
        UIBezierPath(rect: CGRect(x: size.width * 0.22, y: size.height * 0.86, width: size.width * 0.56, height: size.height * 0.10)).fill()
        UIColor.white.withAlphaComponent(0.25).setStroke()
        for i in 0..<4 {
            let y = size.height * (0.875 + CGFloat(i) * 0.018)
            let path = UIBezierPath()
            path.move(to: CGPoint(x: size.width * 0.26, y: y))
            path.addLine(to: CGPoint(x: size.width * 0.74, y: y))
            path.lineWidth = 1
            path.stroke()
        }
    }

    private static func fillBody(_ cg: CGContext, size: CGSize, color: UIColor, insetX: CGFloat, top: CGFloat, bottom: CGFloat, waist: CGFloat, shoulders: Bool = true) {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: size.width * insetX, y: size.height * top))
        path.addLine(to: CGPoint(x: size.width * (1 - insetX), y: size.height * top))
        path.addLine(to: CGPoint(x: size.width * (1 - waist), y: size.height * 0.58))
        path.addLine(to: CGPoint(x: size.width * (1 - insetX + 0.02), y: size.height * bottom))
        path.addLine(to: CGPoint(x: size.width * (insetX - 0.02), y: size.height * bottom))
        path.addLine(to: CGPoint(x: size.width * waist, y: size.height * 0.58))
        path.close()
        color.setFill()
        path.fill()
        if shoulders {
            let shoulder = size.width * 0.20
            UIBezierPath(ovalIn: CGRect(x: size.width * insetX - shoulder * 0.15, y: size.height * top - shoulder * 0.08, width: shoulder, height: shoulder * 0.72)).fill()
            UIBezierPath(ovalIn: CGRect(x: size.width * (1 - insetX) - shoulder * 0.85, y: size.height * top - shoulder * 0.08, width: shoulder, height: shoulder * 0.72)).fill()
        }
        _ = cg
    }

    private static func shadeVertical(_ cg: CGContext, size: CGSize, color: UIColor, alpha: CGFloat) {
        cg.saveGState()
        cg.setBlendMode(.multiply)
        color.withAlphaComponent(alpha).setFill()
        UIBezierPath(rect: CGRect(x: size.width * 0.50, y: size.height * 0.10, width: size.width * 0.40, height: size.height * 0.84)).fill()
        cg.restoreGState()
    }

    private static func sleevePath(size: CGSize, topWidth: CGFloat, bottomWidth: CGFloat) -> UIBezierPath {
        let path = UIBezierPath()
        let topInset = (1 - topWidth) * 0.5
        let bottomInset = (1 - bottomWidth) * 0.5
        path.move(to: CGPoint(x: size.width * topInset, y: size.height * 0.01))
        path.addLine(to: CGPoint(x: size.width * (1 - topInset), y: size.height * 0.01))
        path.addLine(to: CGPoint(x: size.width * (1 - bottomInset), y: size.height * 0.98))
        path.addLine(to: CGPoint(x: size.width * bottomInset, y: size.height * 0.98))
        path.close()
        return path
    }

    private static func strokeSeam(_ cg: CGContext, from: CGPoint, to: CGPoint, color: UIColor) {
        cg.setStrokeColor(color.cgColor)
        cg.setLineWidth(2)
        cg.move(to: from)
        cg.addLine(to: to)
        cg.strokePath()
    }
}
