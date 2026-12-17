import AppKit
import CoreGraphics
import NothingAudioHubCore
import SwiftUI

/// Native CoreGraphics/SwiftUI vector renderer for the MRSOLDZ.STUDIO brand mark.
/// Matches the official stacked condensed wordmark:
/// - Line 1: MRSOLDZ (in-ear stem earbud inlaid in the upper counter of S; over-ear headphone
///   with dual-layer earcups and a single Nothing Red micro-dot on the right earcup over O)
/// - Line 2: .STUDIO (taller condensed geometric sans, primary-ink square dot)
/// Shared between `MrsoldzLogoView` (SwiftUI UI) and `AppIconRenderer` (.icns generator).
enum MrsoldzLogoGeometry {
    static let canvasWidth: CGFloat = 548.0
    static let canvasHeight: CGFloat = 374.0
    static var aspectRatio: CGFloat { canvasWidth / canvasHeight }

    /// Draws the MRSOLDZ.STUDIO vector mark aspect-fitted and centered into `rect`
    /// using a top-left (y-down) CoreGraphics coordinate system.
    static func draw(
        in ctx: CGContext,
        rect: CGRect,
        primaryColor: CGColor,
        accentRed: CGColor
    ) {
        guard rect.width > 0, rect.height > 0 else { return }

        let scale = min(rect.width / canvasWidth, rect.height / canvasHeight)
        let drawW = canvasWidth * scale
        let drawH = canvasHeight * scale
        let originX = rect.minX + (rect.width - drawW) * 0.5
        let originY = rect.minY + (rect.height - drawH) * 0.5

        ctx.saveGState()
        ctx.translateBy(x: originX, y: originY)
        ctx.scaleBy(x: scale, y: scale)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        // MARK: Line 1 — M R S O L D Z (y: 41..181)

        ctx.setFillColor(primaryColor)
        fillPath(letterM(), in: ctx)
        fillPath(letterR(), in: ctx, evenOdd: true)

        // S + Earbud inlaid in upper counter with transparent cutout halo
        // Using a transparency layer ensures `.clear` punches cleanly through S only,
        // preserving whatever background sits behind the logo (Carbon, Paper, or #0C0C0C icon).
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setFillColor(primaryColor)
        fillPath(letterSLine1(), in: ctx)

        // Punch crisp negative-space halo around the earbud + ear tip
        ctx.saveGState()
        ctx.setBlendMode(.clear)
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)

        let bodyPath = earbudBody()
        let tipPath = earbudTip()

        ctx.setLineWidth(6.8)
        ctx.addPath(bodyPath)
        ctx.strokePath()
        ctx.addPath(bodyPath)
        ctx.fillPath()

        ctx.setLineWidth(5.8)
        ctx.addPath(tipPath)
        ctx.strokePath()
        ctx.addPath(tipPath)
        ctx.fillPath()
        ctx.restoreGState()

        // Draw crisp earbud housing + stem + silicone tip inside the cleared pocket
        ctx.setFillColor(primaryColor)
        fillPath(bodyPath, in: ctx)
        fillPath(tipPath, in: ctx)
        ctx.endTransparencyLayer()

        // O + Over-Ear Headphone (crown arch, slim yokes, dual-layer earcups, 1 red dot)
        ctx.setFillColor(primaryColor)
        fillPath(letterOLine1(), in: ctx, evenOdd: true)
        drawHeadphone(in: ctx, primaryColor: primaryColor, accentRed: accentRed)

        // L, D, Z
        ctx.setFillColor(primaryColor)
        fillPath(letterL(), in: ctx)
        fillPath(letterDLine1(), in: ctx, evenOdd: true)
        fillPath(letterZ(), in: ctx)

        // MARK: Line 2 — . S T U D I O (y: 202..370)

        ctx.setFillColor(primaryColor)
        // Primary-ink square dot sitting cleanly on baseline
        ctx.fill(CGRect(x: 0.0, y: 344.0, width: 26.5, height: 26.5))
        fillPath(letterSLine2(), in: ctx)
        fillPath(letterT(), in: ctx)
        fillPath(letterU(), in: ctx)
        fillPath(letterDLine2(), in: ctx, evenOdd: true)
        ctx.fill(CGRect(x: 422.0, y: 202.0, width: 26.5, height: 168.0))
        fillPath(letterOLine2(), in: ctx, evenOdd: true)

        ctx.restoreGState()
    }

    private static func fillPath(_ path: CGPath, in ctx: CGContext, evenOdd: Bool = false) {
        ctx.addPath(path)
        ctx.fillPath(using: evenOdd ? .evenOdd : .winding)
    }

    // MARK: - Line 1 Glyphs (y: 41..181, stem ~21)

    /// M: x = 0..90, y = 41..181
    private static func letterM() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 0, y: 181))
        p.addLine(to: CGPoint(x: 0, y: 41))
        p.addLine(to: CGPoint(x: 30, y: 41))
        p.addLine(to: CGPoint(x: 45, y: 129))
        p.addLine(to: CGPoint(x: 60, y: 41))
        p.addLine(to: CGPoint(x: 90, y: 41))
        p.addLine(to: CGPoint(x: 90, y: 181))
        p.addLine(to: CGPoint(x: 70, y: 181))
        p.addLine(to: CGPoint(x: 70, y: 74))
        p.addLine(to: CGPoint(x: 52.5, y: 181))
        p.addLine(to: CGPoint(x: 36.5, y: 181))
        p.addLine(to: CGPoint(x: 19, y: 74))
        p.addLine(to: CGPoint(x: 19, y: 181))
        p.closeSubpath()
        return p
    }

    /// R: x = 106..172, y = 41..181 (classic condensed grotesk straight-leg R)
    private static func letterR() -> CGPath {
        let p = CGMutablePath()
        // Outer contour
        p.move(to: CGPoint(x: 106, y: 181))
        p.addLine(to: CGPoint(x: 106, y: 41))
        p.addLine(to: CGPoint(x: 144, y: 41))
        // Upper bowl right outer curve
        p.addCurve(
            to: CGPoint(x: 170, y: 72),
            control1: CGPoint(x: 162, y: 41),
            control2: CGPoint(x: 170, y: 52)
        )
        p.addLine(to: CGPoint(x: 170, y: 84))
        // Curve inward to waist at y=110
        p.addCurve(
            to: CGPoint(x: 155, y: 111),
            control1: CGPoint(x: 170, y: 98),
            control2: CGPoint(x: 164, y: 107)
        )
        // Curve outward from waist into vertical right leg
        p.addCurve(
            to: CGPoint(x: 170, y: 138),
            control1: CGPoint(x: 165, y: 115),
            control2: CGPoint(x: 170, y: 124)
        )
        p.addLine(to: CGPoint(x: 170, y: 166))
        p.addCurve(
            to: CGPoint(x: 172, y: 181),
            control1: CGPoint(x: 170, y: 173),
            control2: CGPoint(x: 171, y: 177)
        )
        p.addLine(to: CGPoint(x: 150, y: 181))
        p.addCurve(
            to: CGPoint(x: 149, y: 164),
            control1: CGPoint(x: 149.2, y: 176),
            control2: CGPoint(x: 149, y: 171)
        )
        p.addLine(to: CGPoint(x: 149, y: 137))
        // Inner arch under waist
        p.addCurve(
            to: CGPoint(x: 136, y: 121),
            control1: CGPoint(x: 149, y: 125),
            control2: CGPoint(x: 144, y: 121)
        )
        p.addLine(to: CGPoint(x: 127, y: 121))
        p.addLine(to: CGPoint(x: 127, y: 181))
        p.closeSubpath()

        // Upper counter hole
        p.move(to: CGPoint(x: 127, y: 61))
        p.addLine(to: CGPoint(x: 138, y: 61))
        p.addCurve(
            to: CGPoint(x: 149, y: 74),
            control1: CGPoint(x: 145.5, y: 61),
            control2: CGPoint(x: 149, y: 65.5)
        )
        p.addLine(to: CGPoint(x: 149, y: 88))
        p.addCurve(
            to: CGPoint(x: 138, y: 101),
            control1: CGPoint(x: 149, y: 96.5),
            control2: CGPoint(x: 145.5, y: 101)
        )
        p.addLine(to: CGPoint(x: 127, y: 101))
        p.closeSubpath()

        return p
    }

    /// S (Line 1): x = 182..245, y = 40..183
    private static func letterSLine1() -> CGPath {
        condensedS(minX: 182.0, maxX: 245.0, minY: 40.0, maxY: 183.0, stem: 21.0)
    }

    /// Earbud main housing + vertical stem nestled inside the upper counter of Line 1 S
    private static func earbudBody() -> CGPath {
        let p = CGMutablePath()
        // Rounded bulbous upper head (x: 208..220.5, y: 66.5..79) flowing smoothly into straight stem (x: 211.5..219, y: 77..97)
        p.move(to: CGPoint(x: 215.0, y: 66.5))
        p.addCurve(
            to: CGPoint(x: 220.6, y: 72.2),
            control1: CGPoint(x: 218.4, y: 66.5),
            control2: CGPoint(x: 220.6, y: 68.8)
        )
        p.addCurve(
            to: CGPoint(x: 219.0, y: 77.6),
            control1: CGPoint(x: 220.6, y: 74.8),
            control2: CGPoint(x: 219.3, y: 76.0)
        )
        // Right side of stem straight down
        p.addLine(to: CGPoint(x: 219.0, y: 93.6))
        // Rounded bottom tip of stem
        p.addCurve(
            to: CGPoint(x: 215.2, y: 97.4),
            control1: CGPoint(x: 219.0, y: 95.8),
            control2: CGPoint(x: 217.4, y: 97.4)
        )
        p.addCurve(
            to: CGPoint(x: 211.5, y: 93.6),
            control1: CGPoint(x: 213.0, y: 97.4),
            control2: CGPoint(x: 211.5, y: 95.8)
        )
        // Left side of stem rising into left acoustic chamber bulb
        p.addLine(to: CGPoint(x: 211.5, y: 79.4))
        p.addCurve(
            to: CGPoint(x: 207.4, y: 74.0),
            control1: CGPoint(x: 208.8, y: 78.6),
            control2: CGPoint(x: 207.4, y: 76.6)
        )
        p.addCurve(
            to: CGPoint(x: 215.0, y: 66.5),
            control1: CGPoint(x: 207.4, y: 69.6),
            control2: CGPoint(x: 210.8, y: 66.5)
        )
        p.closeSubpath()
        return p
    }

    /// Silicone ear tip angled gently on the left side of the earbud housing (solid rounded dome)
    private static func earbudTip() -> CGPath {
        let p = CGMutablePath()
        // Clean solid convex dome cap tilted gently down-left, separated by a crisp ~2.5 unit gap from the earbud body
        p.move(to: CGPoint(x: 203.0, y: 70.6))
        p.addCurve(
            to: CGPoint(x: 206.4, y: 79.6),
            control1: CGPoint(x: 204.5, y: 73.2),
            control2: CGPoint(x: 205.8, y: 76.6)
        )
        p.addCurve(
            to: CGPoint(x: 203.2, y: 82.0),
            control1: CGPoint(x: 206.7, y: 81.0),
            control2: CGPoint(x: 205.0, y: 82.4)
        )
        p.addCurve(
            to: CGPoint(x: 198.2, y: 75.8),
            control1: CGPoint(x: 200.2, y: 81.4),
            control2: CGPoint(x: 198.0, y: 78.8)
        )
        p.addCurve(
            to: CGPoint(x: 203.0, y: 70.6),
            control1: CGPoint(x: 198.4, y: 72.4),
            control2: CGPoint(x: 201.0, y: 70.2)
        )
        p.closeSubpath()
        return p
    }

    /// O (Line 1): x = 264..328, y = 40..183
    private static func letterOLine1() -> CGPath {
        stadiumO(minX: 264.0, maxX: 328.0, minY: 40.0, maxY: 183.0, stemX: 21.0, barY: 20.0)
    }

    /// Over-ear headphone worn on Line 1 O (center x = 296.5):
    /// - Padded crown arch at top (y = 0..21)
    /// - Slim side yokes curving cleanly down into earcups (y = 18..64)
    /// - Dual-layer rounded over-ear earcups flanking O (left: 246..260, right: 333..347, y = 58..107)
    /// - Single Nothing Red micro-dot on the right earcup at (341.3, 71.0)
    private static func drawHeadphone(in ctx: CGContext, primaryColor: CGColor, accentRed: CGColor) {
        let cx: CGFloat = 296.5

        ctx.saveGState()

        // 1. Slim curved headband arms (full continuous arch connecting left & right earcups)
        let yoke = CGMutablePath()
        yoke.move(to: CGPoint(x: 251.5, y: 66.0))
        yoke.addCurve(
            to: CGPoint(x: cx, y: 6.0),
            control1: CGPoint(x: 251.5, y: 24.0),
            control2: CGPoint(x: 268.0, y: 6.0)
        )
        yoke.addCurve(
            to: CGPoint(x: 341.5, y: 66.0),
            control1: CGPoint(x: 325.0, y: 6.0),
            control2: CGPoint(x: 341.5, y: 24.0)
        )
        ctx.setStrokeColor(primaryColor)
        ctx.setLineWidth(4.4)
        ctx.setLineCap(.round)
        ctx.addPath(yoke)
        ctx.strokePath()

        // 2. Padded thicker crown cushion centered on the top of the arch
        let crown = CGMutablePath()
        crown.move(to: CGPoint(x: 266.0, y: 17.5))
        crown.addCurve(
            to: CGPoint(x: cx, y: 5.5),
            control1: CGPoint(x: 274.0, y: 9.2),
            control2: CGPoint(x: 284.5, y: 5.5)
        )
        crown.addCurve(
            to: CGPoint(x: 327.0, y: 17.5),
            control1: CGPoint(x: 308.5, y: 5.5),
            control2: CGPoint(x: 319.0, y: 9.2)
        )
        ctx.setLineWidth(10.0)
        ctx.setLineCap(.round)
        ctx.addPath(crown)
        ctx.strokePath()

        // 3. Left Earcup (inner tall cushion pad x=254..260, y=58..107 + outer curved shell x=246..255.5, y=65..100)
        ctx.setFillColor(primaryColor)
        let leftInner = CGPath(
            roundedRect: CGRect(x: 254.0, y: 58.0, width: 6.2, height: 49.0),
            cornerWidth: 3.1,
            cornerHeight: 3.1,
            transform: nil
        )
        let leftOuter = CGPath(
            roundedRect: CGRect(x: 246.0, y: 65.5, width: 10.5, height: 34.0),
            cornerWidth: 5.2,
            cornerHeight: 7.5,
            transform: nil
        )
        fillPath(leftInner, in: ctx)
        fillPath(leftOuter, in: ctx)

        // 4. Right Earcup (exact mirror around cx = 296.5: inner pad x=332.8..339, outer shell x=336.5..347)
        let rightInner = CGPath(
            roundedRect: CGRect(x: 332.8, y: 58.0, width: 6.2, height: 49.0),
            cornerWidth: 3.1,
            cornerHeight: 3.1,
            transform: nil
        )
        let rightOuter = CGPath(
            roundedRect: CGRect(x: 336.5, y: 65.5, width: 10.5, height: 34.0),
            cornerWidth: 5.2,
            cornerHeight: 7.5,
            transform: nil
        )
        fillPath(rightInner, in: ctx)
        fillPath(rightOuter, in: ctx)

        // 5. Single Nothing Red Micro Dot on Right Earcup (cx = 341.3, cy = 71.0, r = 3.0)
        ctx.setFillColor(accentRed)
        ctx.fillEllipse(in: CGRect(x: 341.3 - 3.0, y: 71.0 - 3.0, width: 6.0, height: 6.0))

        ctx.restoreGState()
    }

    /// L: x = 350..404, y = 41..181
    private static func letterL() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 350, y: 41))
        p.addLine(to: CGPoint(x: 371, y: 41))
        p.addLine(to: CGPoint(x: 371, y: 161))
        p.addLine(to: CGPoint(x: 404, y: 161))
        p.addLine(to: CGPoint(x: 404, y: 181))
        p.addLine(to: CGPoint(x: 350, y: 181))
        p.closeSubpath()
        return p
    }

    /// D (Line 1): x = 415..478, y = 41..181
    private static func letterDLine1() -> CGPath {
        condensedD(minX: 415.0, maxX: 478.0, minY: 41.0, maxY: 181.0, stemX: 21.0, barY: 20.0)
    }

    /// Z: x = 487..547, y = 41..181
    private static func letterZ() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 489, y: 41))
        p.addLine(to: CGPoint(x: 547, y: 41))
        p.addLine(to: CGPoint(x: 547, y: 61))
        p.addLine(to: CGPoint(x: 510, y: 161))
        p.addLine(to: CGPoint(x: 547, y: 161))
        p.addLine(to: CGPoint(x: 547, y: 181))
        p.addLine(to: CGPoint(x: 487, y: 181))
        p.addLine(to: CGPoint(x: 487, y: 161))
        p.addLine(to: CGPoint(x: 524, y: 61))
        p.addLine(to: CGPoint(x: 489, y: 61))
        p.closeSubpath()
        return p
    }

    // MARK: - Line 2 Glyphs (.STUDIO, y: 202..370, stem ~26.5)

    /// S (Line 2): x = 41..120, y = 199..373
    private static func letterSLine2() -> CGPath {
        condensedS(minX: 41.0, maxX: 120.0, minY: 199.0, maxY: 373.0, stem: 26.5)
    }

    /// T: x = 129..211, y = 202..370
    private static func letterT() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 129, y: 202))
        p.addLine(to: CGPoint(x: 211, y: 202))
        p.addLine(to: CGPoint(x: 211, y: 225))
        p.addLine(to: CGPoint(x: 183.25, y: 225))
        p.addLine(to: CGPoint(x: 183.25, y: 370))
        p.addLine(to: CGPoint(x: 156.75, y: 370))
        p.addLine(to: CGPoint(x: 156.75, y: 225))
        p.addLine(to: CGPoint(x: 129, y: 225))
        p.closeSubpath()
        return p
    }

    /// U: x = 224..303, y = 202..373
    private static func letterU() -> CGPath {
        let minX: CGFloat = 224.0
        let maxX: CGFloat = 303.0
        let topY: CGFloat = 202.0
        let botY: CGFloat = 373.0
        let stem: CGFloat = 26.5
        let barY: CGFloat = 24.0
        let midX = (minX + maxX) * 0.5
        let outerR = (maxX - minX) * 0.5
        let innerR = outerR - stem

        let p = CGMutablePath()
        p.move(to: CGPoint(x: minX, y: topY))
        p.addLine(to: CGPoint(x: minX + stem, y: topY))
        p.addLine(to: CGPoint(x: minX + stem, y: botY - barY - innerR))
        p.addCurve(
            to: CGPoint(x: midX, y: botY - barY),
            control1: CGPoint(x: minX + stem, y: botY - barY - innerR * 0.25),
            control2: CGPoint(x: minX + stem + innerR * 0.35, y: botY - barY)
        )
        p.addCurve(
            to: CGPoint(x: maxX - stem, y: botY - barY - innerR),
            control1: CGPoint(x: maxX - stem - innerR * 0.35, y: botY - barY),
            control2: CGPoint(x: maxX - stem, y: botY - barY - innerR * 0.25)
        )
        p.addLine(to: CGPoint(x: maxX - stem, y: topY))
        p.addLine(to: CGPoint(x: maxX, y: topY))
        p.addLine(to: CGPoint(x: maxX, y: botY - outerR))
        p.addCurve(
            to: CGPoint(x: midX, y: botY),
            control1: CGPoint(x: maxX, y: botY - outerR * 0.3),
            control2: CGPoint(x: maxX - outerR * 0.38, y: botY)
        )
        p.addCurve(
            to: CGPoint(x: minX, y: botY - outerR),
            control1: CGPoint(x: minX + outerR * 0.38, y: botY),
            control2: CGPoint(x: minX, y: botY - outerR * 0.3)
        )
        p.closeSubpath()
        return p
    }

    /// D (Line 2): x = 323..403, y = 202..370
    private static func letterDLine2() -> CGPath {
        condensedD(minX: 323.0, maxX: 403.0, minY: 202.0, maxY: 370.0, stemX: 26.5, barY: 23.0)
    }

    /// O (Line 2): x = 466..547, y = 199..373
    private static func letterOLine2() -> CGPath {
        stadiumO(minX: 466.0, maxX: 547.0, minY: 199.0, maxY: 373.0, stemX: 26.5, barY: 24.0)
    }

    // MARK: - Parametric Condensed Grotesk Builders

    /// Builds a smooth stadium-oval condensed `O` with even-odd inner counter.
    private static func stadiumO(
        minX: CGFloat,
        maxX: CGFloat,
        minY: CGFloat,
        maxY: CGFloat,
        stemX: CGFloat,
        barY: CGFloat
    ) -> CGPath {
        let w = maxX - minX
        let h = maxY - minY
        let outerR = w * 0.5
        let innerRect = CGRect(x: minX + stemX, y: minY + barY, width: w - stemX * 2, height: h - barY * 2)
        let innerR = innerRect.width * 0.5

        let p = CGMutablePath()
        p.addPath(CGPath(
            roundedRect: CGRect(x: minX, y: minY, width: w, height: h),
            cornerWidth: outerR,
            cornerHeight: outerR * 1.04,
            transform: nil
        ))
        p.addPath(CGPath(
            roundedRect: innerRect,
            cornerWidth: innerR,
            cornerHeight: innerR * 1.15,
            transform: nil
        ))
        return p
    }

    /// Builds a clean condensed `D` with straight left stem, smooth semicircular right corners, and even-odd counter.
    private static func condensedD(
        minX: CGFloat,
        maxX: CGFloat,
        minY: CGFloat,
        maxY: CGFloat,
        stemX: CGFloat,
        barY: CGFloat
    ) -> CGPath {
        let w = maxX - minX
        let outerR = w * 0.50
        let inLeft = minX + stemX
        let inRight = maxX - stemX
        let inTop = minY + barY
        let inBot = maxY - barY
        let inR = (inRight - inLeft) * 0.56

        let p = CGMutablePath()
        // Outer contour
        p.move(to: CGPoint(x: minX, y: minY))
        p.addLine(to: CGPoint(x: maxX - outerR, y: minY))
        p.addCurve(
            to: CGPoint(x: maxX, y: minY + outerR),
            control1: CGPoint(x: maxX - outerR * 0.25, y: minY),
            control2: CGPoint(x: maxX, y: minY + outerR * 0.35)
        )
        p.addLine(to: CGPoint(x: maxX, y: maxY - outerR))
        p.addCurve(
            to: CGPoint(x: maxX - outerR, y: maxY),
            control1: CGPoint(x: maxX, y: maxY - outerR * 0.35),
            control2: CGPoint(x: maxX - outerR * 0.25, y: maxY)
        )
        p.addLine(to: CGPoint(x: minX, y: maxY))
        p.closeSubpath()

        // Inner counter
        p.move(to: CGPoint(x: inLeft, y: inTop))
        p.addLine(to: CGPoint(x: inRight - inR, y: inTop))
        p.addCurve(
            to: CGPoint(x: inRight, y: inTop + inR * 1.1),
            control1: CGPoint(x: inRight - inR * 0.15, y: inTop),
            control2: CGPoint(x: inRight, y: inTop + inR * 0.35)
        )
        p.addLine(to: CGPoint(x: inRight, y: inBot - inR * 1.1))
        p.addCurve(
            to: CGPoint(x: inRight - inR, y: inBot),
            control1: CGPoint(x: inRight, y: inBot - inR * 0.35),
            control2: CGPoint(x: inRight - inR * 0.15, y: inBot)
        )
        p.addLine(to: CGPoint(x: inLeft, y: inBot))
        p.closeSubpath()

        return p
    }

    /// Builds a bold condensed grotesk `S` matching the exact diagonal spine and oval bowls of the reference wordmark.
    private static func condensedS(
        minX: CGFloat,
        maxX: CGFloat,
        minY: CGFloat,
        maxY: CGFloat,
        stem: CGFloat
    ) -> CGPath {
        let w = maxX - minX
        let h = maxY - minY
        // Normalized helper in [0..1] x [0..1]
        func pt(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint {
            CGPoint(x: minX + nx * w, y: minY + ny * h)
        }
        // Ratio of horizontal bar thickness vs height
        let barH = (stem * 0.92) / h
        let stemW = stem / w

        let p = CGMutablePath()
        // Start at top-right terminal inner corner (facing down at y ~ 0.30)
        p.move(to: pt(1.0, 0.30))
        // Right outer side rising up into top arch
        p.addLine(to: pt(1.0, 0.24))
        p.addCurve(
            to: pt(0.51, 0.0),
            control1: pt(1.0, 0.08),
            control2: pt(0.79, 0.0)
        )
        // Top-left arch descending to left upper side
        p.addCurve(
            to: pt(0.01, 0.24),
            control1: pt(0.22, 0.0),
            control2: pt(0.01, 0.08)
        )
        // Upper-left outer flank curving into diagonal waist toward bottom-right
        p.addCurve(
            to: pt(0.27, 0.50),
            control1: pt(0.01, 0.36),
            control2: pt(0.08, 0.42)
        )
        // Center spine diagonal descending down-right into lower-right bowl inner edge
        p.addCurve(
            to: pt(1.0 - stemW, 0.72),
            control1: pt(0.55, 0.61),
            control2: pt(1.0 - stemW, 0.65)
        )
        p.addLine(to: pt(1.0 - stemW, 0.78))
        // Bottom inner arch
        p.addCurve(
            to: pt(0.50, 1.0 - barH),
            control1: pt(1.0 - stemW, 0.855),
            control2: pt(0.67, 1.0 - barH)
        )
        p.addCurve(
            to: pt(stemW, 0.78),
            control1: pt(0.33, 1.0 - barH),
            control2: pt(stemW, 0.855)
        )
        p.addLine(to: pt(stemW, 0.72))
        // Bottom-left flat horizontal terminal cut
        p.addLine(to: pt(0.0, 0.72))
        p.addLine(to: pt(0.0, 0.78))
        // Bottom outer arch
        p.addCurve(
            to: pt(0.50, 1.0),
            control1: pt(0.0, 0.93),
            control2: pt(0.21, 1.0)
        )
        p.addCurve(
            to: pt(1.0, 0.77),
            control1: pt(0.80, 1.0),
            control2: pt(1.0, 0.92)
        )
        p.addLine(to: pt(1.0, 0.71))
        // Lower-right outer flank sweeping back up-left across diagonal waist
        p.addCurve(
            to: pt(0.71, 0.46),
            control1: pt(1.0, 0.58),
            control2: pt(0.90, 0.53)
        )
        p.addCurve(
            to: pt(stemW, 0.27),
            control1: pt(0.45, 0.36),
            control2: pt(stemW, 0.33)
        )
        p.addLine(to: pt(stemW, 0.22))
        // Top inner arch
        p.addCurve(
            to: pt(0.51, barH),
            control1: pt(stemW, 0.145),
            control2: pt(0.34, barH)
        )
        p.addCurve(
            to: pt(1.0 - stemW, 0.23),
            control1: pt(0.68, barH),
            control2: pt(1.0 - stemW, 0.15)
        )
        p.addLine(to: pt(1.0 - stemW, 0.30))
        p.closeSubpath()
        return p
    }
}

/// SwiftUI view wrapping `MrsoldzLogoGeometry`, automatically adapting to Carbon Dark and Paper Light.
struct MrsoldzLogoView: View {
    let primaryColor: Color
    let accentRed: Color
    var accessibilityText: String = "MRSOLDZ.STUDIO"

    init(
        palette: HubThemePalette,
        accessibilityText: String = "MRSOLDZ.STUDIO"
    ) {
        self.primaryColor = palette.primaryText.color
        self.accentRed = palette.accentRed.color
        self.accessibilityText = accessibilityText
    }

    init(
        primaryColor: Color,
        accentRed: Color = Color(.sRGB, red: 0.878, green: 0.125, blue: 0.125, opacity: 1.0),
        accessibilityText: String = "MRSOLDZ.STUDIO"
    ) {
        self.primaryColor = primaryColor
        self.accentRed = accentRed
        self.accessibilityText = accessibilityText
    }

    var body: some View {
        Canvas { context, size in
            let primaryNS = NSColor(primaryColor)
            let accentNS = NSColor(accentRed)
            context.withCGContext { cg in
                MrsoldzLogoGeometry.draw(
                    in: cg,
                    rect: CGRect(origin: .zero, size: size),
                    primaryColor: primaryNS.cgColor,
                    accentRed: accentNS.cgColor
                )
            }
        }
        .aspectRatio(MrsoldzLogoGeometry.aspectRatio, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}

/// Generates the official macOS App Icon (.iconset PNGs) from `MrsoldzLogoGeometry`:
/// Near-black `#0C0C0C` continuous rounded square following the Apple macOS icon grid
/// (824x824 safe squircle inside 1024x1024 canvas with subtle depth, edge highlight, and drop shadow).
enum AppIconRenderer {
    static let iconsetSizes: [(filename: String, pixels: Int)] = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]

    static func generateIconset(at directoryURL: URL) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        for entry in iconsetSizes {
            let pngData = try renderIconPng(pixelSize: entry.pixels)
            let outURL = directoryURL.appendingPathComponent(entry.filename)
            try pngData.write(to: outURL, options: .atomic)
        }
    }

    static func renderIconPng(pixelSize: Int) throws -> Data {
        let size = CGFloat(pixelSize)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: pixelSize,
                  height: pixelSize,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            throw NSError(domain: "AppIconRenderer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGContext"])
        }

        // Flip to top-left origin (y-down) so geometry matches SwiftUI Canvas 1:1
        ctx.translateBy(x: 0, y: size)
        ctx.scaleBy(x: 1, y: -1)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        // Apple macOS icon grid proportions (on a 1024 canvas: inset 100, body 824x824, radius 185)
        let s = size / 1024.0
        let squircleRect = CGRect(x: 100.0 * s, y: 100.0 * s, width: 824.0 * s, height: 824.0 * s)
        let cornerRadius = 185.0 * s
        let squirclePath = continuousRoundedRectPath(in: squircleRect, radius: cornerRadius)

        // 1. Soft macOS Dock drop shadow beneath the rounded square
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -12.0 * s), // Note: CGContext shadow offset is in device space (negative Y = downward on flipped context? Wait: let's verify!)
            blur: 24.0 * s,
            color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.36])
        )
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.047, 0.047, 0.047, 1.0])!) // #0C0C0C
        ctx.addPath(squirclePath)
        ctx.fillPath()
        ctx.restoreGState()

        // 2. Clipped `#0C0C0C` squircle fill with ultra-subtle architectural surface gradient
        ctx.saveGState()
        ctx.addPath(squirclePath)
        ctx.clip()

        let gradColors = [
            CGColor(colorSpace: colorSpace, components: [0.067, 0.067, 0.072, 1.0])!, // #111112 subtle top sheen
            CGColor(colorSpace: colorSpace, components: [0.047, 0.047, 0.047, 1.0])!, // #0C0C0C core
            CGColor(colorSpace: colorSpace, components: [0.035, 0.035, 0.038, 1.0])!, // #09090A subtle base
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: gradColors, locations: [0.0, 0.48, 1.0]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: size * 0.5, y: squircleRect.minY),
                end: CGPoint(x: size * 0.5, y: squircleRect.maxY),
                options: []
            )
        }

        // 3. MRSOLDZ.STUDIO vector mark centered comfortably inside the #0C0C0C squircle
        // Margin ~96 px on left/right of the 824 px squircle -> 632 px logo width (~76.7%)
        let logoInsetX = 96.0 * s
        let logoRect = CGRect(
            x: squircleRect.minX + logoInsetX,
            y: squircleRect.minY + 120.0 * s,
            width: squircleRect.width - logoInsetX * 2.0,
            height: squircleRect.height - 240.0 * s
        )
        let primaryWhite = CGColor(colorSpace: colorSpace, components: [0.955, 0.955, 0.960, 1.0])!
        let nothingRed = CGColor(colorSpace: colorSpace, components: [0.890, 0.145, 0.165, 1.0])! // #E3252A vivid Nothing Red
        MrsoldzLogoGeometry.draw(in: ctx, rect: logoRect, primaryColor: primaryWhite, accentRed: nothingRed)

        ctx.restoreGState()

        // 4. Delicate 1.5 px architectural inner border so #0C0C0C stays crisp on dark Dock/desktops
        ctx.saveGState()
        let borderInset = max(0.5, 1.0 * s)
        let borderPath = continuousRoundedRectPath(
            in: squircleRect.insetBy(dx: borderInset, dy: borderInset),
            radius: max(1.0, cornerRadius - borderInset)
        )
        ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.11])!)
        ctx.setLineWidth(max(0.75, 2.0 * s))
        ctx.addPath(borderPath)
        ctx.strokePath()
        ctx.restoreGState()

        guard let cgImage = ctx.makeImage() else {
            throw NSError(domain: "AppIconRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to make CGImage"])
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = NSSize(width: pixelSize, height: pixelSize)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "AppIconRenderer", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
        }
        return png
    }

    /// Apple-style continuous-curvature rounded rectangle path (squircle approximation).
    private static func continuousRoundedRectPath(in rect: CGRect, radius: CGFloat) -> CGPath {
        let r = min(radius, min(rect.width, rect.height) * 0.5)
        // Continuous corner handle factor ~1.286 pulls the curve slightly deeper along straight edges
        let ext = min(r * 1.286, min(rect.width, rect.height) * 0.5)
        let ctrl = r * 0.45

        let minX = rect.minX
        let maxX = rect.maxX
        let minY = rect.minY
        let maxY = rect.maxY

        let p = CGMutablePath()
        p.move(to: CGPoint(x: minX + ext, y: minY))
        p.addLine(to: CGPoint(x: maxX - ext, y: minY))
        p.addCurve(
            to: CGPoint(x: maxX, y: minY + ext),
            control1: CGPoint(x: maxX - ctrl, y: minY),
            control2: CGPoint(x: maxX, y: minY + ctrl)
        )
        p.addLine(to: CGPoint(x: maxX, y: maxY - ext))
        p.addCurve(
            to: CGPoint(x: maxX - ext, y: maxY),
            control1: CGPoint(x: maxX, y: maxY - ctrl),
            control2: CGPoint(x: maxX - ctrl, y: maxY)
        )
        p.addLine(to: CGPoint(x: minX + ext, y: maxY))
        p.addCurve(
            to: CGPoint(x: minX, y: maxY - ext),
            control1: CGPoint(x: minX + ctrl, y: maxY),
            control2: CGPoint(x: minX, y: maxY - ctrl)
        )
        p.addLine(to: CGPoint(x: minX, y: minY + ext))
        p.addCurve(
            to: CGPoint(x: minX + ext, y: minY),
            control1: CGPoint(x: minX, y: minY + ctrl),
            control2: CGPoint(x: minX + ctrl, y: minY)
        )
        p.closeSubpath()
        return p
    }
}
