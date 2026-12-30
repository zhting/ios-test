import CoreGraphics
import Foundation
import UIKit
import simd

/// Procedural CoreGraphics renderer that generates the translucent cyan-white
/// holographic HUD texture matching the concept projection aesthetic:
/// - Horizontal light-beam sweep deploy & retract dissolve
/// - 01 // WATCH (live monochrome animated channel preview, right-side queue, bottom filmstrip)
/// - 02 // MOTION (TILT / ROLL / TURN readouts, circular gimbal with live wireframe hand, waveform)
/// - 03 // SCAN (climbing point-cloud counter, live 21-joint hand blueprint, spectrum line)
enum HoloCanvasRenderer {
    static let panelWidth = 768
    static let panelHeight = 432
    static let castWidth = 768
    static let castHeight = 432

    private static let cyanWhite = UIColor(red: 0.86, green: 0.94, blue: 1.0, alpha: 1.0)
    private static let softCyan = UIColor(red: 0.62, green: 0.82, blue: 1.0, alpha: 1.0)
    private static let dimCyan = UIColor(red: 0.45, green: 0.64, blue: 0.86, alpha: 1.0)
    private static let accentGlow = UIColor(red: 0.50, green: 0.88, blue: 1.0, alpha: 1.0)

    static func renderPanel(snapshot: HoloRenderSnapshot) -> CGImage? {
        let w = CGFloat(panelWidth)
        let h = CGFloat(panelHeight)
        let deploy = CGFloat(min(max(snapshot.deployProgress, 0), 1))
        if deploy <= 0.005 {
            return makeEmptyImage(width: panelWidth, height: panelHeight)
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format)

        let image = renderer.image { uiCtx in
            let ctx = uiCtx.cgContext
            ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            let pad: CGFloat = 14
            let fullRect = CGRect(x: pad, y: pad, width: w - pad * 2, height: h - pad * 2)

            // Phase 1 (0..0.45): pure optical beam ribbon shoots out from emitter edge
            // Phase 2 (0.35..1.0): full holographic HUD crystallizes behind the beam front
            let beamReach = min(1.0, deploy * 1.25)
            let uiAlpha = min(max((deploy - 0.28) / 0.62, 0), 1)
            let visibleWidth = max(24, fullRect.width * beamReach)
            let activeRect: CGRect
            if snapshot.attachOnLeftEdge {
                activeRect = CGRect(x: fullRect.minX, y: fullRect.minY, width: visibleWidth, height: fullRect.height)
            } else {
                activeRect = CGRect(x: fullRect.maxX - visibleWidth, y: fullRect.minY, width: visibleWidth, height: fullRect.height)
            }

            // 1. Translucent holographic glass plate & emitter cone glow
            drawBackdrop(ctx: ctx, rect: activeRect, attachLeft: snapshot.attachOnLeftEdge, deploy: deploy, time: snapshot.elapsedTime)

            // 2. Beam streak shimmer during deploy / retract / tab switch
            if deploy < 0.98 || snapshot.tabTransitionFlash > 0.02 {
                let intensity = max(1.0 - uiAlpha, CGFloat(snapshot.tabTransitionFlash))
                drawLightStreaks(ctx: ctx, rect: activeRect, attachLeft: snapshot.attachOnLeftEdge, intensity: intensity, time: snapshot.elapsedTime)
            }

            // 3. Draw HUD content clipped to active sweep rect
            if uiAlpha > 0.02 {
                ctx.saveGState()
                ctx.clip(to: activeRect)
                ctx.setAlpha(uiAlpha)

                drawFrameBrackets(ctx: ctx, rect: fullRect)
                drawHeader(ctx: ctx, rect: fullRect, snapshot: snapshot)

                let contentRect = CGRect(
                    x: fullRect.minX + 18,
                    y: fullRect.minY + 52,
                    width: fullRect.width - 36,
                    height: fullRect.height - 68
                )

                switch snapshot.tab {
                case .watch:
                    drawWatchPage(ctx: ctx, rect: contentRect, snapshot: snapshot)
                case .motion:
                    drawMotionPage(ctx: ctx, rect: contentRect, snapshot: snapshot)
                case .scan:
                    drawScanPage(ctx: ctx, rect: contentRect, snapshot: snapshot)
                }

                // Cast flash ripple overlay
                if snapshot.castPulse > 0.01 {
                    drawCastOverlay(ctx: ctx, rect: fullRect, pulse: CGFloat(snapshot.castPulse))
                }

                ctx.restoreGState()
            }

            // 4. Subtle scanlines across active area
            drawScanlines(ctx: ctx, rect: activeRect, alpha: 0.065)
        }
        return image.cgImage
    }

    /// Renders the larger spatial cast screen floating ahead of the user.
    static func renderCastScreen(channel: HoloVideoChannel, elapsedTime: Float, openProgress: Float) -> CGImage? {
        let w = CGFloat(castWidth)
        let h = CGFloat(castHeight)
        let progress = CGFloat(min(max(openProgress, 0), 1))
        if progress <= 0.005 {
            return makeEmptyImage(width: castWidth, height: castHeight)
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format)

        let image = renderer.image { uiCtx in
            let ctx = uiCtx.cgContext
            ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
            let rect = CGRect(x: 12, y: 12, width: w - 24, height: h - 24)

            // Translucent deep theater holographic backing
            let bgPath = chamferedPath(in: rect, cut: 18)
            ctx.saveGState()
            ctx.addPath(bgPath)
            ctx.setFillColor(UIColor(red: 0.05, green: 0.11, blue: 0.18, alpha: 0.62 * progress).cgColor)
            ctx.fillPath()
            ctx.addPath(bgPath)
            ctx.clip()

            // Animated channel scene across entire theater frame
            drawChannelScene(ctx: ctx, rect: rect, visual: channel.visual, time: elapsedTime, detailed: true)

            // Subtle holographic vignette gradient
            let colors = [
                UIColor(red: 0.03, green: 0.07, blue: 0.14, alpha: 0.45).cgColor,
                UIColor(red: 0.05, green: 0.12, blue: 0.22, alpha: 0.06).cgColor,
                UIColor(red: 0.03, green: 0.06, blue: 0.12, alpha: 0.62).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.45, 1]) {
                ctx.drawLinearGradient(grad, start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
            }

            // Top badges
            drawPill(ctx: ctx, text: "HOLO CAST · \(channel.badge)", origin: CGPoint(x: rect.minX + 18, y: rect.minY + 16), inverted: true, fontSize: 12)
            drawPill(ctx: ctx, text: "4K SPATIAL", origin: CGPoint(x: rect.maxX - 110, y: rect.minY + 16), inverted: false, fontSize: 11)

            // Bottom title bar & progress scrubber
            drawText(channel.title, at: CGPoint(x: rect.minX + 20, y: rect.maxY - 62), size: 28, weight: .bold, color: cyanWhite.withAlphaComponent(0.96))
            drawText("\(channel.category)  /  \(channel.subtitle)", at: CGPoint(x: rect.minX + 22, y: rect.maxY - 30), size: 12, weight: .medium, color: softCyan.withAlphaComponent(0.82))

            let barRect = CGRect(x: rect.minX + 20, y: rect.maxY - 11, width: rect.width - 40, height: 3)
            ctx.setFillColor(cyanWhite.withAlphaComponent(0.22).cgColor)
            ctx.fill(barRect)
            let playPhase = CGFloat((elapsedTime * 0.06).truncatingRemainder(dividingBy: 1.0))
            ctx.setFillColor(cyanWhite.withAlphaComponent(0.92).cgColor)
            ctx.fill(CGRect(x: barRect.minX, y: barRect.minY, width: barRect.width * max(0.12, playPhase), height: barRect.height))

            drawScanlines(ctx: ctx, rect: rect, alpha: 0.055)
            ctx.restoreGState()

            drawFrameBrackets(ctx: ctx, rect: rect)
        }
        return image.cgImage
    }

    // MARK: - Backdrop & Frame

    private static func drawBackdrop(ctx: CGContext, rect: CGRect, attachLeft: Bool, deploy: CGFloat, time: Float) {
        let path = chamferedPath(in: rect, cut: 18)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()

        // Translucent cold-blue holographic wash so real background table/room shines through
        let emitterColor = UIColor(red: 0.72, green: 0.86, blue: 1.0, alpha: 0.44 * deploy).cgColor
        let midColor = UIColor(red: 0.14, green: 0.22, blue: 0.36, alpha: 0.34 * deploy).cgColor
        let farColor = UIColor(red: 0.08, green: 0.13, blue: 0.24, alpha: 0.26 * deploy).cgColor
        let colors = [emitterColor, midColor, farColor] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.26, 1.0]) {
            let start = CGPoint(x: attachLeft ? rect.minX : rect.maxX, y: rect.midY)
            let end = CGPoint(x: attachLeft ? rect.maxX : rect.minX, y: rect.midY)
            ctx.drawLinearGradient(grad, start: start, end: end, options: [])
        }

        // Subtle dual optical-emitter radial flares on attachment side (mimics the two remote lenses)
        let emitterX = attachLeft ? rect.minX + 4 : rect.maxX - 4
        let pulse = 0.88 + 0.12 * CGFloat(sin(time * 4.2))
        for yFrac in [CGFloat(0.18), CGFloat(0.82)] {
            let center = CGPoint(x: emitterX, y: rect.minY + rect.height * yFrac)
            let flareColors = [
                UIColor(red: 0.85, green: 0.96, blue: 1.0, alpha: 0.50 * pulse * deploy).cgColor,
                UIColor(red: 0.55, green: 0.80, blue: 1.0, alpha: 0.0).cgColor
            ] as CFArray
            if let radial = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: flareColors, locations: [0, 1]) {
                ctx.drawRadialGradient(radial, startCenter: center, startRadius: 2, endCenter: center, endRadius: 120, options: [])
            }
        }

        // Faint precision grid
        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.055 * deploy).cgColor)
        ctx.setLineWidth(0.75)
        var x = rect.minX + 36
        while x < rect.maxX {
            ctx.move(to: CGPoint(x: x, y: rect.minY))
            ctx.addLine(to: CGPoint(x: x, y: rect.maxY))
            x += 48
        }
        var y = rect.minY + 36
        while y < rect.maxY {
            ctx.move(to: CGPoint(x: rect.minX, y: y))
            ctx.addLine(to: CGPoint(x: rect.maxX, y: y))
            y += 48
        }
        ctx.strokePath()
        ctx.restoreGState()

        // Outer hairline border
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.28 * deploy).cgColor)
        ctx.setLineWidth(1.2)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawLightStreaks(ctx: CGContext, rect: CGRect, attachLeft: Bool, intensity: CGFloat, time: Float) {
        ctx.saveGState()
        ctx.clip(to: rect)
        let bands = 14
        for i in 0..<bands {
            let frac = (CGFloat(i) + 0.5) / CGFloat(bands)
            let y = rect.minY + rect.height * frac
            let shimmer = 0.45 + 0.55 * CGFloat(abs(sin(Double(time * 9 + Float(i) * 1.3))))
            let h = 2.0 + shimmer * 5.0
            let bandRect = CGRect(x: rect.minX, y: y - h * 0.5, width: rect.width, height: h)
            let c1 = UIColor(red: 0.85, green: 0.96, blue: 1.0, alpha: 0.46 * intensity * shimmer).cgColor
            let c2 = UIColor(red: 0.60, green: 0.85, blue: 1.0, alpha: 0.04 * intensity).cgColor
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [c1, c2] as CFArray, locations: [0, 1]) {
                let start = CGPoint(x: attachLeft ? bandRect.minX : bandRect.maxX, y: bandRect.midY)
                let end = CGPoint(x: attachLeft ? bandRect.maxX : bandRect.minX, y: bandRect.midY)
                ctx.saveGState()
                ctx.clip(to: bandRect)
                ctx.drawLinearGradient(grad, start: start, end: end, options: [])
                ctx.restoreGState()
            }
        }
        // Bright leading scan frontier line
        let edgeX = attachLeft ? rect.maxX - 3 : rect.minX + 3
        ctx.setFillColor(UIColor(red: 0.90, green: 0.98, blue: 1.0, alpha: 0.72 * intensity).cgColor)
        ctx.fill(CGRect(x: edgeX - 2, y: rect.minY, width: 4, height: rect.height))
        ctx.restoreGState()
    }

    private static func drawFrameBrackets(ctx: CGContext, rect: CGRect) {
        let cut: CGFloat = 18
        let leg: CGFloat = 22
        ctx.saveGState()
        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.82).cgColor)
        ctx.setLineWidth(2.0)

        // Top-left
        ctx.move(to: CGPoint(x: rect.minX, y: rect.minY + cut + leg))
        ctx.addLine(to: CGPoint(x: rect.minX, y: rect.minY + cut))
        ctx.addLine(to: CGPoint(x: rect.minX + cut, y: rect.minY))
        ctx.addLine(to: CGPoint(x: rect.minX + cut + leg, y: rect.minY))

        // Top-right
        ctx.move(to: CGPoint(x: rect.maxX - cut - leg, y: rect.minY))
        ctx.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.minY))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + cut))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + cut + leg))

        // Bottom-right
        ctx.move(to: CGPoint(x: rect.maxX, y: rect.maxY - cut - leg))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cut))
        ctx.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
        ctx.addLine(to: CGPoint(x: rect.maxX - cut - leg, y: rect.maxY))

        // Bottom-left
        ctx.move(to: CGPoint(x: rect.minX + cut + leg, y: rect.maxY))
        ctx.addLine(to: CGPoint(x: rect.minX + cut, y: rect.maxY))
        ctx.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - cut))
        ctx.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - cut - leg))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawHeader(ctx: CGContext, rect: CGRect, snapshot: HoloRenderSnapshot) {
        let topY = rect.minY + 14
        // Left: 01 // [WATCH]
        drawText("\(snapshot.tab.indexLabel) //", at: CGPoint(x: rect.minX + 24, y: topY + 2), size: 17, weight: .semibold, color: cyanWhite.withAlphaComponent(0.92), monospaced: true)
        drawPill(ctx: ctx, text: snapshot.tab.title, origin: CGPoint(x: rect.minX + 82, y: topY + 1), inverted: true, fontSize: 13)

        // Subtle tab dots indicator
        for tab in HoloTab.allCases {
            let dotX = rect.minX + 186 + CGFloat(tab.rawValue) * 18
            let isSelected = tab == snapshot.tab
            ctx.setFillColor(cyanWhite.withAlphaComponent(isSelected ? 0.95 : 0.28).cgColor)
            ctx.fill(CGRect(x: dotX, y: topY + 9, width: isSelected ? 12 : 6, height: 3))
        }

        // Right: FRM 00419 + AR LOCK / PINNED
        let frmText = String(format: "FRM %05d", snapshot.frameNumber % 100000)
        drawText(frmText, at: CGPoint(x: rect.maxX - 142, y: topY), size: 11, weight: .bold, color: cyanWhite.withAlphaComponent(0.84), monospaced: true)
        let lockLabel = snapshot.pinnedInSpace ? "AR PINNED" : (snapshot.tracked ? "HAND LOCK" : "STANDBY")
        drawText(lockLabel, at: CGPoint(x: rect.maxX - 142, y: topY + 15), size: 10, weight: .medium, color: softCyan.withAlphaComponent(0.75), monospaced: true)

        // Divider hairline
        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(1.0)
        ctx.move(to: CGPoint(x: rect.minX + 18, y: rect.minY + 46))
        ctx.addLine(to: CGPoint(x: rect.maxX - 18, y: rect.minY + 46))
        ctx.strokePath()
    }

    // MARK: - 01 // WATCH

    private static func drawWatchPage(ctx: CGContext, rect: CGRect, snapshot: HoloRenderSnapshot) {
        let catalog = HoloVideoChannel.catalog
        let selectedIndex = ((snapshot.selectedChannelIndex % catalog.count) + catalog.count) % catalog.count
        let current = catalog[selectedIndex]

        let mainW = rect.width * 0.56
        let mainH = rect.height * 0.68
        let mainRect = CGRect(x: rect.minX, y: rect.minY + 4, width: mainW, height: mainH)

        // Main preview box
        ctx.saveGState()
        ctx.addRect(mainRect)
        ctx.clip()
        ctx.setFillColor(UIColor(red: 0.05, green: 0.09, blue: 0.16, alpha: 0.62).cgColor)
        ctx.fill(mainRect)
        drawChannelScene(ctx: ctx, rect: mainRect, visual: current.visual, time: snapshot.elapsedTime, detailed: true)

        // Bottom readability scrim
        let scrim = [
            UIColor.clear.cgColor,
            UIColor(red: 0.04, green: 0.07, blue: 0.13, alpha: 0.72).cgColor
        ] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: scrim, locations: [0.45, 1.0]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: mainRect.midX, y: mainRect.minY), end: CGPoint(x: mainRect.midX, y: mainRect.maxY), options: [])
        }

        // Preview overlays (• LIVE / PREVIEW + PPV price)
        let leftBadge = current.isLive ? "● LIVE" : current.badge
        drawPill(ctx: ctx, text: leftBadge, origin: CGPoint(x: mainRect.minX + 10, y: mainRect.minY + 10), inverted: current.isLive, fontSize: 10)
        drawPill(ctx: ctx, text: current.tagText, origin: CGPoint(x: mainRect.maxX - 88, y: mainRect.minY + 10), inverted: true, fontSize: 10)

        if snapshot.castedChannelIndex == selectedIndex {
            drawPill(ctx: ctx, text: "CASTING", origin: CGPoint(x: mainRect.minX + 76, y: mainRect.minY + 10), inverted: false, fontSize: 10)
        }

        drawText(current.title, at: CGPoint(x: mainRect.minX + 12, y: mainRect.maxY - 46), size: 22, weight: .bold, color: cyanWhite)
        drawText("\(current.category)  /  \(current.subtitle)", at: CGPoint(x: mainRect.minX + 12, y: mainRect.maxY - 21), size: 10, weight: .semibold, color: softCyan.withAlphaComponent(0.90), monospaced: true)
        ctx.restoreGState()

        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.62).cgColor)
        ctx.setLineWidth(1.4)
        ctx.stroke(mainRect)

        // Right column: NOW LIVE stats + SUGGESTED FOR YOU list
        let rightX = mainRect.maxX + 16
        let rightW = rect.maxX - rightX
        drawText("NOW LIVE", at: CGPoint(x: rightX, y: mainRect.minY + 2), size: 9.5, weight: .medium, color: softCyan.withAlphaComponent(0.70), monospaced: true)
        drawText("27 CHANNELS", at: CGPoint(x: rightX + rightW - 86, y: mainRect.minY + 2), size: 9.5, weight: .bold, color: cyanWhite.withAlphaComponent(0.92), monospaced: true)

        drawText("WATCHING", at: CGPoint(x: rightX, y: mainRect.minY + 18), size: 9.5, weight: .medium, color: softCyan.withAlphaComponent(0.70), monospaced: true)
        drawText("604.1K", at: CGPoint(x: rightX + rightW - 50, y: mainRect.minY + 18), size: 9.5, weight: .bold, color: cyanWhite.withAlphaComponent(0.92), monospaced: true)

        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.22).cgColor)
        ctx.setLineWidth(0.9)
        ctx.move(to: CGPoint(x: rightX, y: mainRect.minY + 38))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: mainRect.minY + 38))
        ctx.strokePath()

        drawText("SUGGESTED FOR YOU", at: CGPoint(x: rightX, y: mainRect.minY + 46), size: 9.5, weight: .bold, color: softCyan.withAlphaComponent(0.78), monospaced: true)

        for row in 0..<3 {
            let ch = catalog[(selectedIndex + row + 1) % catalog.count]
            let rowY = mainRect.minY + 66 + CGFloat(row) * 52
            let thumbRect = CGRect(x: rightX, y: rowY, width: 66, height: 40)
            ctx.saveGState()
            ctx.addRect(thumbRect)
            ctx.clip()
            ctx.setFillColor(UIColor(red: 0.06, green: 0.11, blue: 0.19, alpha: 0.65).cgColor)
            ctx.fill(thumbRect)
            drawChannelScene(ctx: ctx, rect: thumbRect, visual: ch.visual, time: snapshot.elapsedTime + Float(row) * 1.1, detailed: false)
            ctx.restoreGState()
            ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(0.8)
            ctx.stroke(thumbRect)

            drawText(ch.title, at: CGPoint(x: thumbRect.maxX + 8, y: rowY + 3), size: 10.5, weight: .bold, color: cyanWhite.withAlphaComponent(0.92), monospaced: true)
            drawText(ch.category, at: CGPoint(x: thumbRect.maxX + 8, y: rowY + 18), size: 9, weight: .medium, color: softCyan.withAlphaComponent(0.72), monospaced: true)
            drawText(ch.tagText, at: CGPoint(x: rect.maxX - 66, y: rowY + 11), size: 9.5, weight: .bold, color: cyanWhite.withAlphaComponent(0.88), monospaced: true)
        }

        // Bottom horizontal filmstrip (5 cards, active first)
        let stripTop = mainRect.maxY + 14
        let stripH = rect.maxY - stripTop
        let visibleCards = 5
        let gap: CGFloat = 10
        let cardW = (rect.width - gap * CGFloat(visibleCards - 1)) / CGFloat(visibleCards)

        for slot in 0..<visibleCards {
            let idx = (selectedIndex + slot) % catalog.count
            let ch = catalog[idx]
            let isSelected = slot == 0
            let cardX = rect.minX + CGFloat(slot) * (cardW + gap)
            let cardRect = CGRect(x: cardX, y: stripTop, width: cardW, height: stripH)

            let thumbH = max(34, stripH - 30)
            let thumbRect = CGRect(x: cardRect.minX, y: cardRect.minY, width: cardRect.width, height: thumbH)
            ctx.saveGState()
            ctx.addRect(thumbRect)
            ctx.clip()
            ctx.setFillColor(UIColor(red: 0.05, green: 0.09, blue: 0.16, alpha: isSelected ? 0.72 : 0.48).cgColor)
            ctx.fill(thumbRect)
            drawChannelScene(ctx: ctx, rect: thumbRect, visual: ch.visual, time: snapshot.elapsedTime + Float(slot) * 0.7, detailed: false)
            ctx.restoreGState()

            ctx.setStrokeColor(cyanWhite.withAlphaComponent(isSelected ? 0.95 : 0.30).cgColor)
            ctx.setLineWidth(isSelected ? 1.8 : 0.9)
            ctx.stroke(thumbRect)

            if isSelected {
                ctx.setFillColor(cyanWhite.cgColor)
                ctx.fill(CGRect(x: thumbRect.minX, y: thumbRect.minY - 4, width: thumbRect.width, height: 2.5))
            }

            if ch.isLive {
                drawText("● LIVE", at: CGPoint(x: thumbRect.minX + 5, y: thumbRect.minY + 4), size: 8, weight: .bold, color: cyanWhite.withAlphaComponent(0.92), monospaced: true)
            }

            drawText(ch.title, at: CGPoint(x: cardRect.minX + 2, y: thumbRect.maxY + 4), size: 9.5, weight: isSelected ? .bold : .semibold, color: cyanWhite.withAlphaComponent(isSelected ? 0.98 : 0.74), monospaced: true)
            drawText(ch.tagText, at: CGPoint(x: cardRect.minX + 2, y: thumbRect.maxY + 17), size: 8.5, weight: .medium, color: softCyan.withAlphaComponent(0.72), monospaced: true)
        }
    }

    // MARK: - 02 // MOTION

    private static func drawMotionPage(ctx: CGContext, rect: CGRect, snapshot: HoloRenderSnapshot) {
        let t = snapshot.telemetry

        // Left side: huge TILT / ROLL / TURN numeric telemetry
        let metricSpecs: [(String, Float)] = [
            ("TILT", t.tiltDeg),
            ("ROLL", t.rollDeg),
            ("TURN", t.turnDeg)
        ]
        for (i, spec) in metricSpecs.enumerated() {
            let y = rect.minY + 16 + CGFloat(i) * 78
            drawText(spec.0, at: CGPoint(x: rect.minX + 12, y: y), size: 11, weight: .semibold, color: softCyan.withAlphaComponent(0.72), monospaced: true)
            let formatted = String(format: "%+.1f", spec.1)
            drawText(formatted, at: CGPoint(x: rect.minX + 12, y: y + 14), size: 38, weight: .bold, color: cyanWhite.withAlphaComponent(0.96), monospaced: true)
            drawText("DEG", at: CGPoint(x: rect.minX + 150, y: y + 36), size: 13, weight: .semibold, color: softCyan.withAlphaComponent(0.80), monospaced: true)

            // Micro balance bar under each readout
            let barX = rect.minX + 12
            let barY = y + 62
            let barW: CGFloat = 178
            ctx.setFillColor(cyanWhite.withAlphaComponent(0.14).cgColor)
            ctx.fill(CGRect(x: barX, y: barY, width: barW, height: 2.5))
            let ratio = CGFloat(min(max(spec.1 / 60.0, -1), 1))
            let midX = barX + barW * 0.5
            let segW = ratio * (barW * 0.5)
            ctx.setFillColor(cyanWhite.withAlphaComponent(0.88).cgColor)
            ctx.fill(CGRect(x: min(midX, midX + segW), y: barY, width: abs(segW), height: 2.5))
        }

        // Right side: circular holographic attitude gimbal + rotating wireframe hand silhouette
        let center = CGPoint(x: rect.minX + rect.width * 0.67, y: rect.minY + rect.height * 0.44)
        let outerR: CGFloat = min(rect.height * 0.40, 128)
        let innerR: CGFloat = outerR * 0.72

        // Outer compass tick ring
        ctx.saveGState()
        for deg in stride(from: 0, to: 360, by: 6) {
            let rad = CGFloat(deg) * .pi / 180
            let isMajor = deg % 30 == 0
            let r0 = outerR - (isMajor ? 10 : 5)
            let r1 = outerR
            ctx.setStrokeColor(cyanWhite.withAlphaComponent(isMajor ? 0.78 : 0.30).cgColor)
            ctx.setLineWidth(isMajor ? 1.5 : 0.9)
            ctx.move(to: CGPoint(x: center.x + cos(rad) * r0, y: center.y + sin(rad) * r0))
            ctx.addLine(to: CGPoint(x: center.x + cos(rad) * r1, y: center.y + sin(rad) * r1))
            ctx.strokePath()
        }

        // Inner circle + crosshair
        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.32).cgColor)
        ctx.setLineWidth(1.1)
        ctx.strokeEllipse(in: CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2))

        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.18).cgColor)
        ctx.move(to: CGPoint(x: center.x - outerR - 14, y: center.y))
        ctx.addLine(to: CGPoint(x: center.x + outerR + 14, y: center.y))
        ctx.move(to: CGPoint(x: center.x, y: center.y - outerR - 14))
        ctx.addLine(to: CGPoint(x: center.x, y: center.y + outerR + 14))
        ctx.strokePath()

        // Rotating 3D-style wireframe hand inside the compass
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: CGFloat(-t.rollDeg) * .pi / 180)
        let tiltScaleY = max(0.55, cos(CGFloat(t.tiltDeg) * .pi / 180))
        let turnScaleX = max(0.55, cos(CGFloat(t.turnDeg) * .pi / 180))
        ctx.scaleBy(x: turnScaleX, y: tiltScaleY)
        drawWireframeHandIcon(ctx: ctx, radius: innerR * 0.72)
        ctx.restoreGState()
        ctx.restoreGState()

        // Right edge vertical telemetry bar + LEVEL score
        let levelBarX = rect.maxX - 24
        let levelBarTop = rect.minY + 34
        let levelBarH: CGFloat = 148
        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.32).cgColor)
        ctx.setLineWidth(1.2)
        ctx.stroke(CGRect(x: levelBarX, y: levelBarTop, width: 6, height: levelBarH))
        let fillFrac = CGFloat(min(max(t.levelScore / 100.0, 0.1), 1.0))
        ctx.setFillColor(cyanWhite.withAlphaComponent(0.86).cgColor)
        ctx.fill(CGRect(x: levelBarX + 1, y: levelBarTop + levelBarH * (1 - fillFrac), width: 4, height: levelBarH * fillFrac))

        drawText(String(format: "LEVEL %4.1f", t.levelScore), at: CGPoint(x: rect.maxX - 96, y: rect.maxY - 58), size: 11.5, weight: .bold, color: cyanWhite.withAlphaComponent(0.88), monospaced: true)

        // Bottom rolling angular-velocity waveform
        let waveRect = CGRect(x: rect.minX + 12, y: rect.maxY - 54, width: rect.width - 130, height: 42)
        drawWaveform(ctx: ctx, rect: waveRect, samples: t.waveHistory)
        drawText(String(format: "%03.0f DEG/S", t.angularSpeedDegPerSec), at: CGPoint(x: waveRect.minX + 180, y: waveRect.maxY - 16), size: 11, weight: .bold, color: cyanWhite.withAlphaComponent(0.90), monospaced: true)
    }

    // MARK: - 03 // SCAN

    private static func drawScanPage(ctx: CGContext, rect: CGRect, snapshot: HoloRenderSnapshot) {
        // Left-top climbing point cloud counter
        drawText("POINTS", at: CGPoint(x: rect.minX + 12, y: rect.minY + 4), size: 10.5, weight: .semibold, color: softCyan.withAlphaComponent(0.72), monospaced: true)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let ptsStr = formatter.string(from: NSNumber(value: snapshot.scanPointsCount)) ?? "\(snapshot.scanPointsCount)"
        drawText(ptsStr, at: CGPoint(x: rect.minX + 12, y: rect.minY + 18), size: 32, weight: .bold, color: cyanWhite.withAlphaComponent(0.98), monospaced: true)
        drawText("PTS", at: CGPoint(x: rect.minX + 148, y: rect.minY + 34), size: 13, weight: .semibold, color: softCyan.withAlphaComponent(0.82), monospaced: true)

        // Right-top slice/voltage telemetry
        let binVal = 310 + Int(abs(sin(snapshot.elapsedTime * 1.4)) * 28)
        drawText("SLICE   BIN \(binVal)", at: CGPoint(x: rect.maxX - 136, y: rect.minY + 10), size: 10.5, weight: .semibold, color: cyanWhite.withAlphaComponent(0.84), monospaced: true)
        drawText("MEM     0.6V", at: CGPoint(x: rect.maxX - 136, y: rect.minY + 26), size: 10.5, weight: .semibold, color: softCyan.withAlphaComponent(0.76), monospaced: true)

        // Center live 21-joint hand topology blueprint + point cloud dots
        let blueprintRect = CGRect(x: rect.minX + 36, y: rect.minY + 64, width: rect.width - 72, height: rect.height - 122)
        drawHandScanBlueprint(ctx: ctx, rect: blueprintRect, joints: snapshot.liveJoints, sweep: CGFloat(snapshot.scanSweepProgress), time: snapshot.elapsedTime)

        // Bottom scan spectrum line
        let spectrumRect = CGRect(x: rect.minX + 24, y: rect.maxY - 46, width: rect.width - 150, height: 34)
        var spectrum: [Float] = []
        spectrum.reserveCapacity(40)
        for i in 0..<40 {
            let v = 0.22 + 0.65 * abs(sin(snapshot.elapsedTime * 3.8 + Float(i) * 0.42)) * abs(cos(Float(i) * 0.21))
            spectrum.append(v)
        }
        drawWaveform(ctx: ctx, rect: spectrumRect, samples: spectrum)
        drawText("BND 780-220", at: CGPoint(x: rect.maxX - 108, y: rect.maxY - 26), size: 10.5, weight: .bold, color: softCyan.withAlphaComponent(0.82), monospaced: true)
    }

    // MARK: - Procedural Holographic Video Scenes (6 Channels)

    private static func drawChannelScene(ctx: CGContext, rect: CGRect, visual: HoloChannelVisualKind, time: Float, detailed: Bool) {
        ctx.saveGState()
        let t = CGFloat(time)
        switch visual {
        case .circuit:
            // Night racing track perspective + stadium lights + speeding light trails
            let horizonY = rect.minY + rect.height * 0.42
            // Stadium lights matrix
            let cols = detailed ? 18 : 8
            for c in 0..<cols {
                let lx = rect.minX + (CGFloat(c) + 0.5) / CGFloat(cols) * rect.width
                let flicker = 0.35 + 0.55 * CGFloat(abs(sin(Double(time * 2.4 + Float(c) * 0.7))))
                ctx.setFillColor(cyanWhite.withAlphaComponent(flicker * 0.45).cgColor)
                ctx.fill(CGRect(x: lx - 2, y: horizonY - 22 - CGFloat(c % 3) * 6, width: 3.5, height: 3.5))
            }
            // Curved track edges
            let sway = sin(t * 1.1) * rect.width * 0.12
            let apex = CGPoint(x: rect.midX + sway, y: horizonY)
            ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.82).cgColor)
            ctx.setLineWidth(detailed ? 2.2 : 1.2)
            ctx.move(to: CGPoint(x: rect.minX + rect.width * 0.08, y: rect.maxY))
            ctx.addQuadCurve(to: apex, control: CGPoint(x: rect.minX + rect.width * 0.34, y: horizonY + rect.height * 0.28))
            ctx.move(to: CGPoint(x: rect.maxX - rect.width * 0.08, y: rect.maxY))
            ctx.addQuadCurve(to: apex, control: CGPoint(x: rect.maxX - rect.width * 0.34, y: horizonY + rect.height * 0.28))
            ctx.strokePath()
            // Animated center dashes rushing toward viewer
            let dashes = detailed ? 7 : 4
            for i in 0..<dashes {
                let phase = (CGFloat(i) / CGFloat(dashes) + (t * 0.85).truncatingRemainder(dividingBy: 1.0)).truncatingRemainder(dividingBy: 1.0)
                let p = phase * phase
                let y = horizonY + p * (rect.maxY - horizonY)
                let x = apex.x + (rect.midX - apex.x) * p
                let dashH = max(2, p * 18)
                ctx.setFillColor(cyanWhite.withAlphaComponent(0.35 + p * 0.65).cgColor)
                ctx.fill(CGRect(x: x - 1.5, y: y, width: 3, height: dashH))
            }

        case .depths:
            // Deep ocean caustic shafts + glowing jellyfish pulsing smoothly
            for i in 0..<5 {
                let x = rect.minX + rect.width * (0.15 + CGFloat(i) * 0.18) + sin(t * 0.7 + CGFloat(i)) * 12
                ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.16).cgColor)
                ctx.setLineWidth(detailed ? 16 : 6)
                ctx.move(to: CGPoint(x: x - 18, y: rect.minY))
                ctx.addLine(to: CGPoint(x: x + 28, y: rect.maxY))
                ctx.strokePath()
            }
            let pulse = sin(t * 2.2)
            let cx = rect.midX + sin(t * 0.6) * rect.width * 0.08
            let cy = rect.minY + rect.height * 0.42 + pulse * 8
            let bellW = rect.width * (detailed ? 0.22 : 0.28) * (1 + pulse * 0.07)
            let bellH = rect.height * 0.20 * (1 - pulse * 0.06)
            ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.92).cgColor)
            ctx.setFillColor(cyanWhite.withAlphaComponent(0.24).cgColor)
            ctx.setLineWidth(detailed ? 2.0 : 1.1)
            let bellPath = UIBezierPath()
            bellPath.move(to: CGPoint(x: cx - bellW * 0.5, y: cy))
            bellPath.addCurve(
                to: CGPoint(x: cx + bellW * 0.5, y: cy),
                controlPoint1: CGPoint(x: cx - bellW * 0.35, y: cy - bellH * 1.45),
                controlPoint2: CGPoint(x: cx + bellW * 0.35, y: cy - bellH * 1.45)
            )
            bellPath.close()
            ctx.addPath(bellPath.cgPath)
            ctx.drawPath(using: .fillStroke)
            // Flowing tentacles
            let strands = detailed ? 7 : 4
            for s in 0..<strands {
                let frac = (CGFloat(s) / CGFloat(max(strands - 1, 1))) - 0.5
                let sx = cx + frac * bellW * 0.72
                ctx.setStrokeColor(softCyan.withAlphaComponent(0.65).cgColor)
                ctx.setLineWidth(detailed ? 1.3 : 0.8)
                ctx.move(to: CGPoint(x: sx, y: cy))
                let wave = sin(t * 3.0 + CGFloat(s) * 0.9) * 14
                ctx.addCurve(
                    to: CGPoint(x: sx + wave, y: min(rect.maxY - 8, cy + rect.height * 0.42)),
                    controlPoint1: CGPoint(x: sx - wave * 0.7, y: cy + rect.height * 0.14),
                    controlPoint2: CGPoint(x: sx + wave * 0.8, y: cy + rect.height * 0.28)
                )
                ctx.strokePath()
            }

        case .stadium:
            // Overhead perspective football pitch + glowing center circle + moving player dots
            let pitch = rect.insetBy(dx: rect.width * 0.08, dy: rect.height * 0.14)
            ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.68).cgColor)
            ctx.setLineWidth(detailed ? 1.8 : 1.0)
            ctx.stroke(pitch)
            ctx.move(to: CGPoint(x: pitch.midX, y: pitch.minY))
            ctx.addLine(to: CGPoint(x: pitch.midX, y: pitch.maxY))
            ctx.strokePath()
            let r = min(pitch.width, pitch.height) * 0.26
            ctx.strokeEllipse(in: CGRect(x: pitch.midX - r, y: pitch.midY - r * 0.72, width: r * 2, height: r * 1.44))
            // Animated players + ball
            for p in 0..<8 {
                let a = t * (0.9 + CGFloat(p % 3) * 0.25) + CGFloat(p) * 0.9
                let px = pitch.midX + cos(a) * pitch.width * 0.34
                let py = pitch.midY + sin(a * 1.3) * pitch.height * 0.30
                ctx.setFillColor(cyanWhite.withAlphaComponent(0.85).cgColor)
                ctx.fillEllipse(in: CGRect(x: px - 2.5, y: py - 2.5, width: 5, height: 5))
            }

        case .summit:
            // Layered mountain ridges with alpine fly-through parallax
            let layers = detailed ? 4 : 3
            for layer in 0..<layers {
                let baseY = rect.minY + rect.height * (0.45 + CGFloat(layer) * 0.14)
                let amp = rect.height * (0.20 - CGFloat(layer) * 0.03)
                let speed = 0.25 + CGFloat(layer) * 0.18
                let path = CGMutablePath()
                path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                let steps = detailed ? 28 : 14
                for s in 0...steps {
                    let frac = CGFloat(s) / CGFloat(steps)
                    let x = rect.minX + frac * rect.width
                    let h1 = sin(frac * 7.5 + t * speed + CGFloat(layer) * 1.7)
                    let h2 = cos(frac * 15.0 - t * speed * 0.5 + CGFloat(layer))
                    let y = baseY - abs(h1 * 0.65 + h2 * 0.35) * amp
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.closeSubpath()
                ctx.addPath(path)
                ctx.setFillColor(UIColor(red: 0.45, green: 0.65, blue: 0.90, alpha: 0.14 + CGFloat(layer) * 0.05).cgColor)
                ctx.fillPath()
                ctx.addPath(path)
                ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.55 + CGFloat(layer) * 0.12).cgColor)
                ctx.setLineWidth(detailed ? 1.4 : 0.9)
                ctx.strokePath()
            }

        case .concert:
            // Sweeping stage lasers + pulsing crowd floor + audio bars
            let stageY = rect.minY + rect.height * 0.62
            let beams = detailed ? 7 : 4
            for b in 0..<beams {
                let frac = (CGFloat(b) + 0.5) / CGFloat(beams)
                let origin = CGPoint(x: rect.minX + frac * rect.width, y: stageY)
                let angle = -CGFloat.pi * 0.5 + sin(t * 2.1 + CGFloat(b) * 0.8) * 0.55
                let tip = CGPoint(x: origin.x + cos(angle) * rect.height * 0.85, y: origin.y + sin(angle) * rect.height * 0.85)
                ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.42).cgColor)
                ctx.setLineWidth(detailed ? 3.0 : 1.5)
                ctx.move(to: origin)
                ctx.addLine(to: tip)
                ctx.strokePath()
            }
            // Stage glow line
            ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.92).cgColor)
            ctx.setLineWidth(2.0)
            ctx.move(to: CGPoint(x: rect.minX + 14, y: stageY))
            ctx.addLine(to: CGPoint(x: rect.maxX - 14, y: stageY))
            ctx.strokePath()
            // Equalizer bars
            let bars = detailed ? 16 : 8
            let bw = (rect.width - 36) / CGFloat(bars)
            for i in 0..<bars {
                let bh = 6 + CGFloat(abs(sin(Double(time * 6.5 + Float(i) * 0.7)))) * (rect.height * 0.20)
                ctx.setFillColor(softCyan.withAlphaComponent(0.55).cgColor)
                ctx.fill(CGRect(x: rect.minX + 18 + CGFloat(i) * bw, y: stageY - bh, width: max(2, bw - 3), height: bh))
            }

        case .orbit:
            // Curved planetary horizon + orbiting wireframe satellite + drifting stars
            let planetR = rect.width * 0.95
            let planetCenter = CGPoint(x: rect.midX, y: rect.maxY + planetR * 0.74)
            ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.86).cgColor)
            ctx.setLineWidth(detailed ? 2.6 : 1.4)
            ctx.strokeEllipse(in: CGRect(x: planetCenter.x - planetR, y: planetCenter.y - planetR, width: planetR * 2, height: planetR * 2))
            // Orbit arc
            ctx.setStrokeColor(softCyan.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(1.0)
            let orbitR = planetR + rect.height * 0.28
            ctx.strokeEllipse(in: CGRect(x: planetCenter.x - orbitR, y: planetCenter.y - orbitR, width: orbitR * 2, height: orbitR * 2))
            // Drifting satellite
            let satAngle = -CGFloat.pi * 0.5 + sin(t * 0.5) * 0.22
            let sx = planetCenter.x + cos(satAngle) * orbitR
            let sy = planetCenter.y + sin(satAngle) * orbitR
            ctx.setFillColor(cyanWhite.cgColor)
            ctx.fill(CGRect(x: sx - 5, y: sy - 2, width: 10, height: 4))
            ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.88).cgColor)
            ctx.stroke(CGRect(x: sx - 16, y: sy - 5, width: 9, height: 10))
            ctx.stroke(CGRect(x: sx + 7, y: sy - 5, width: 9, height: 10))
        }
        ctx.restoreGState()
    }

    // MARK: - Wireframe Hand & Scan Blueprint

    private static func drawWireframeHandIcon(ctx: CGContext, radius r: CGFloat) {
        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.92).cgColor)
        ctx.setFillColor(cyanWhite.withAlphaComponent(0.12).cgColor)
        ctx.setLineWidth(1.8)

        // Stylized palm capsule + five articulated wireframe fingers
        let palmRect = CGRect(x: -r * 0.42, y: -r * 0.08, width: r * 0.84, height: r * 0.78)
        let palmPath = UIBezierPath(roundedRect: palmRect, cornerRadius: r * 0.26)
        ctx.addPath(palmPath.cgPath)
        ctx.drawPath(using: .fillStroke)

        let fingerSpecs: [(CGFloat, CGFloat, CGFloat)] = [
            (-0.48, -0.10, -0.62), // thumb
            (-0.30, -0.84, -0.34), // index
            (-0.08, -0.96, -0.08), // middle
            (0.14, -0.88, 0.16),   // ring
            (0.35, -0.68, 0.38)    // little
        ]
        for (idx, f) in fingerSpecs.enumerated() {
            let base = CGPoint(x: r * f.0 * 0.75, y: idx == 0 ? r * 0.26 : -r * 0.08)
            let tip = CGPoint(x: r * f.2, y: r * f.1)
            let mid = CGPoint(x: (base.x + tip.x) * 0.5, y: (base.y + tip.y) * 0.5)
            ctx.move(to: base)
            ctx.addLine(to: tip)
            ctx.strokePath()
            for pt in [base, mid, tip] {
                ctx.setFillColor(cyanWhite.cgColor)
                ctx.fillEllipse(in: CGRect(x: pt.x - 3, y: pt.y - 3, width: 6, height: 6))
            }
        }
        // Center IMU reticle dot
        ctx.strokeEllipse(in: CGRect(x: -r * 0.14, y: r * 0.18, width: r * 0.28, height: r * 0.28))
    }

    private static func drawHandScanBlueprint(ctx: CGContext, rect: CGRect, joints: HandJoints2D?, sweep: CGFloat, time: Float) {
        let j = joints ?? HandPoseLibrary.openPalm()

        // Normalize joints to fit cleanly centered inside blueprintRect (horizontally laid out or upright)
        let rawPoints: [SIMD2<Float>] = [
            j.wrist, j.thumbMP, j.thumbIP, j.thumbTip,
            j.indexMCP, j.indexPIP, j.indexTip,
            j.middleMCP, j.middlePIP, j.middleTip,
            j.ringMCP, j.ringPIP, j.ringTip,
            j.littleMCP, j.littlePIP, j.littleTip
        ]
        let minX = rawPoints.map(\.x).min() ?? 0.2
        let maxX = rawPoints.map(\.x).max() ?? 0.8
        let minY = rawPoints.map(\.y).min() ?? 0.2
        let maxY = rawPoints.map(\.y).max() ?? 0.8
        let spanX = max(maxX - minX, 0.08)
        let spanY = max(maxY - minY, 0.08)
        let scale = min((rect.width * 0.62) / CGFloat(spanY), (rect.height * 0.82) / CGFloat(spanX))

        // Map upright hand horizontally (wrist left, fingertips right — echoes the remote blueprint orientation!)
        func mapPoint(_ p: SIMD2<Float>) -> CGPoint {
            let nx = CGFloat((p.y - minY) / spanY) - 0.5
            let ny = CGFloat((p.x - minX) / spanX) - 0.5
            return CGPoint(
                x: rect.midX + nx * CGFloat(spanY) * scale,
                y: rect.midY + ny * CGFloat(spanX) * scale
            )
        }

        let mapped = rawPoints.map(mapPoint)
        let chains: [[Int]] = [
            [0, 1, 2, 3],
            [0, 4, 5, 6],
            [0, 7, 8, 9],
            [0, 10, 11, 12],
            [0, 13, 14, 15],
            [4, 7, 10, 13]
        ]

        // Outer blueprint bounding pill around hand
        let xs = mapped.map(\.x)
        let ys = mapped.map(\.y)
        let hullRect = CGRect(
            x: (xs.min() ?? rect.minX) - 24,
            y: (ys.min() ?? rect.minY) - 18,
            width: ((xs.max() ?? rect.maxX) - (xs.min() ?? rect.minX)) + 48,
            height: ((ys.max() ?? rect.maxY) - (ys.min() ?? rect.minY)) + 36
        )

        ctx.saveGState()
        let outlinePath = UIBezierPath(roundedRect: hullRect, cornerRadius: min(hullRect.height * 0.45, 56))
        ctx.addPath(outlinePath.cgPath)
        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.50).cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokePath()

        // Horizontal scanning beam across blueprint
        let scanX = hullRect.minX + hullRect.width * sweep
        ctx.setFillColor(accentGlow.withAlphaComponent(0.24).cgColor)
        ctx.fill(CGRect(x: scanX - 18, y: hullRect.minY, width: 18, height: hullRect.height))
        ctx.setFillColor(cyanWhite.withAlphaComponent(0.92).cgColor)
        ctx.fill(CGRect(x: scanX - 1.5, y: hullRect.minY - 6, width: 3, height: hullRect.height + 12))

        // Skeleton connections
        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.86).cgColor)
        ctx.setLineWidth(1.7)
        for chain in chains {
            for i in 0..<(chain.count - 1) {
                let a = mapped[chain[i]]
                let b = mapped[chain[i + 1]]
                ctx.move(to: a)
                ctx.addLine(to: b)
                // Interpolated point cloud dots along bones
                for step in 1...4 {
                    let frac = CGFloat(step) / 5.0
                    let px = a.x + (b.x - a.x) * frac
                    let py = a.y + (b.y - a.y) * frac + CGFloat(sin(Double(time * 5 + Float(step)))) * 0.6
                    ctx.setFillColor(softCyan.withAlphaComponent(0.58).cgColor)
                    ctx.fill(CGRect(x: px - 1.2, y: py - 1.2, width: 2.4, height: 2.4))
                }
            }
            ctx.strokePath()
        }

        // Joint rings & glowing nodes
        for (idx, pt) in mapped.enumerated() {
            let isTip = idx == 3 || idx == 6 || idx == 9 || idx == 12 || idx == 15
            let isWrist = idx == 0
            let nodeR: CGFloat = isWrist ? 10 : (isTip ? 7.5 : 5.0)
            ctx.setStrokeColor(cyanWhite.withAlphaComponent(isTip || isWrist ? 0.95 : 0.72).cgColor)
            ctx.setLineWidth(1.4)
            ctx.strokeEllipse(in: CGRect(x: pt.x - nodeR, y: pt.y - nodeR, width: nodeR * 2, height: nodeR * 2))
            ctx.setFillColor(cyanWhite.cgColor)
            ctx.fillEllipse(in: CGRect(x: pt.x - 2.2, y: pt.y - 2.2, width: 4.4, height: 4.4))
        }

        // Callout dimension tags
        let wristPt = mapped[0]
        let indexTipPt = mapped[6]
        drawCallout(ctx: ctx, from: wristPt, offset: CGPoint(x: -10, y: -32), label: "PALM 21J")
        drawCallout(ctx: ctx, from: indexTipPt, offset: CGPoint(x: 12, y: -26), label: "INDEX TIP")
        ctx.restoreGState()
    }

    // MARK: - Helpers

    private static func drawCallout(ctx: CGContext, from pt: CGPoint, offset: CGPoint, label: String) {
        let elbow = CGPoint(x: pt.x + offset.x, y: pt.y + offset.y)
        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.65).cgColor)
        ctx.setLineWidth(1.0)
        ctx.move(to: pt)
        ctx.addLine(to: elbow)
        ctx.strokePath()
        drawPill(ctx: ctx, text: label, origin: CGPoint(x: elbow.x - 24, y: elbow.y - 16), inverted: true, fontSize: 8.5)
    }

    private static func drawWaveform(ctx: CGContext, rect: CGRect, samples: [Float]) {
        guard samples.count >= 2 else { return }
        ctx.saveGState()
        // Baseline
        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.24).cgColor)
        ctx.setLineWidth(0.9)
        ctx.move(to: CGPoint(x: rect.minX, y: rect.maxY - 4))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - 4))
        ctx.strokePath()

        // Ticks along bottom
        var tx = rect.minX
        while tx <= rect.maxX {
            ctx.move(to: CGPoint(x: tx, y: rect.maxY - 4))
            ctx.addLine(to: CGPoint(x: tx, y: rect.maxY))
            tx += 12
        }
        ctx.strokePath()

        // Curve
        let path = CGMutablePath()
        for (i, v) in samples.enumerated() {
            let x = rect.minX + (CGFloat(i) / CGFloat(samples.count - 1)) * rect.width
            let y = (rect.maxY - 6) - CGFloat(min(max(v, 0.02), 1.0)) * (rect.height - 10)
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        ctx.addPath(path)
        ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.92).cgColor)
        ctx.setLineWidth(1.6)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawCastOverlay(ctx: CGContext, rect: CGRect, pulse: CGFloat) {
        ctx.saveGState()
        let ringScale = 0.25 + (1 - pulse) * 0.85
        let rw = rect.width * ringScale
        let rh = rect.height * ringScale
        let r = CGRect(x: rect.midX - rw * 0.5, y: rect.midY - rh * 0.5, width: rw, height: rh)
        ctx.setStrokeColor(accentGlow.withAlphaComponent(pulse * 0.85).cgColor)
        ctx.setLineWidth(3.0 * pulse)
        ctx.stroke(r)
        drawPill(ctx: ctx, text: "CASTING TO SPACE ↗", origin: CGPoint(x: rect.midX - 80, y: rect.midY - 12), inverted: true, fontSize: 13)
        ctx.restoreGState()
    }

    private static func drawScanlines(ctx: CGContext, rect: CGRect, alpha: CGFloat) {
        ctx.saveGState()
        ctx.setFillColor(UIColor(red: 0.80, green: 0.94, blue: 1.0, alpha: alpha).cgColor)
        var y = rect.minY
        while y < rect.maxY {
            ctx.fill(CGRect(x: rect.minX, y: y, width: rect.width, height: 1.0))
            y += 4.0
        }
        ctx.restoreGState()
    }

    private static func drawPill(ctx: CGContext, text: String, origin: CGPoint, inverted: Bool, fontSize: CGFloat) {
        let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: inverted ? UIColor(red: 0.04, green: 0.08, blue: 0.14, alpha: 1) : cyanWhite
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let box = CGRect(x: origin.x, y: origin.y, width: size.width + 12, height: size.height + 4)
        ctx.saveGState()
        if inverted {
            ctx.setFillColor(cyanWhite.withAlphaComponent(0.92).cgColor)
            ctx.fill(box)
        } else {
            ctx.setFillColor(UIColor(red: 0.05, green: 0.10, blue: 0.18, alpha: 0.55).cgColor)
            ctx.fill(box)
            ctx.setStrokeColor(cyanWhite.withAlphaComponent(0.62).cgColor)
            ctx.setLineWidth(1.0)
            ctx.stroke(box)
        }
        (text as NSString).draw(at: CGPoint(x: box.minX + 6, y: box.minY + 2), withAttributes: attrs)
        ctx.restoreGState()
    }

    private static func drawText(
        _ text: String,
        at point: CGPoint,
        size: CGFloat,
        weight: UIFont.Weight,
        color: UIColor,
        monospaced: Bool = false
    ) {
        let font = monospaced
            ? UIFont.monospacedSystemFont(ofSize: size, weight: weight)
            : UIFont.systemFont(ofSize: size, weight: weight)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        (text as NSString).draw(at: point, withAttributes: attrs)
    }

    private static func chamferedPath(in rect: CGRect, cut: CGFloat) -> CGPath {
        let c = min(cut, min(rect.width, rect.height) * 0.25)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + c, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - c, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + c))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - c))
        path.addLine(to: CGPoint(x: rect.maxX - c, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + c, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - c))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + c))
        path.closeSubpath()
        return path
    }

    private static func makeEmptyImage(width: Int, height: Int) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            ctx.cgContext.clear(CGRect(x: 0, y: 0, width: width, height: height))
        }.cgImage
    }
}
