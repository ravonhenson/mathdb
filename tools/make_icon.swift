// Draws the app icon (light, dark, tinted) into the asset catalog:
//   swift tools/make_icon.swift MyApp/Assets.xcassets/AppIcon.appiconset

import AppKit
import CoreText

enum Look { case light, dark, tinted }

func draw(_ look: Look, to path: String) {
    let S: CGFloat = 1024
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }

    // Background: a deep diagonal gradient.
    let bg: [CGColor] = switch look {
    case .light: [rgb(0.17, 0.42, 1.0), rgb(0.10, 0.16, 0.52)]
    case .dark: [rgb(0.11, 0.13, 0.24), rgb(0.03, 0.04, 0.09)]
    case .tinted: [rgb(0.0, 0.0, 0.0), rgb(0.0, 0.0, 0.0)]
    }
    let grad = CGGradient(colorsSpace: cs, colors: bg as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: S), end: CGPoint(x: S, y: 0), options: [])

    // The database: one cylinder with two bands, right of center, behind the integral.
    let cx: CGFloat = 655, w: CGFloat = 380, eh: CGFloat = 112, top: CGFloat = 770, bottom: CGFloat = 270
    let line: CGColor, fill: CGColor, cap: CGColor
    switch look {
    case .light: (line, fill, cap) = (rgb(1, 1, 1, 0.95), rgb(1, 1, 1, 0.18), rgb(1, 1, 1, 0.40))
    case .dark: (line, fill, cap) = (rgb(0.45, 0.65, 1, 1), rgb(0.35, 0.55, 1, 0.18), rgb(0.40, 0.60, 1, 0.40))
    case .tinted: (line, fill, cap) = (rgb(0.85, 0.85, 0.85), rgb(1, 1, 1, 0.14), rgb(1, 1, 1, 0.32))
    }
    /// The front half of the ellipse at height y, left to right.
    func frontArc(_ path: CGMutablePath, at y: CGFloat, from start: Bool) {
        let t = CGAffineTransform(translationX: cx, y: y).scaledBy(x: w/2, y: eh/2)
        if start { path.move(to: CGPoint(x: -1, y: 0), transform: t) }
        path.addArc(center: .zero, radius: 1, startAngle: .pi, endAngle: 2 * .pi, clockwise: false, transform: t)
    }
    let body = CGMutablePath()
    body.move(to: CGPoint(x: cx - w/2, y: top))
    body.addLine(to: CGPoint(x: cx - w/2, y: bottom))
    frontArc(body, at: bottom, from: false)
    body.addLine(to: CGPoint(x: cx + w/2, y: top))
    // Back over the top along the ellipse's far half, so the fill is the cylinder's outline.
    body.addArc(center: .zero, radius: 1, startAngle: 0, endAngle: .pi, clockwise: false,
                transform: CGAffineTransform(translationX: cx, y: top).scaledBy(x: w/2, y: eh/2))
    body.closeSubpath()
    ctx.addPath(body); ctx.setFillColor(fill); ctx.fillPath()
    ctx.setLineWidth(18); ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.setStrokeColor(line)
    let outline = CGMutablePath()   // sides and bottom only; the cap is drawn on its own
    outline.move(to: CGPoint(x: cx - w/2, y: top))
    outline.addLine(to: CGPoint(x: cx - w/2, y: bottom))
    frontArc(outline, at: bottom, from: false)
    outline.addLine(to: CGPoint(x: cx + w/2, y: top))
    ctx.addPath(outline); ctx.strokePath()
    for band in [top - (top - bottom) / 3, top - 2 * (top - bottom) / 3] {
        let arc = CGMutablePath(); frontArc(arc, at: band, from: true)
        ctx.addPath(arc); ctx.strokePath()
    }
    let capRect = CGRect(x: cx - w/2, y: top - eh/2, width: w, height: eh)
    ctx.setFillColor(cap); ctx.fillEllipse(in: capRect); ctx.strokeEllipse(in: capRect)

    // The integral, in front, with a soft shadow so it lifts off the discs.
    let font = CTFontCreateWithName("STIXTwoMath-Regular" as CFString, 760, nil)
    var ch: UniChar = 0x222B
    var glyph: CGGlyph = 0
    CTFontGetGlyphsForCharacters(font, &ch, &glyph, 1)
    let glyphPath = CTFontCreatePathForGlyph(font, glyph, nil)!
    let b = glyphPath.boundingBoxOfPath
    let scale = 680 / b.height
    var t = CGAffineTransform(translationX: 360, y: S/2).scaledBy(x: scale, y: scale).translatedBy(x: -b.midX, y: -b.midY)
    let integral = glyphPath.copy(using: &t)!
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: rgb(0, 0, 0.1, look == .tinted ? 0 : 0.45))
    ctx.addPath(integral)
    ctx.setFillColor(look == .dark ? rgb(0.96, 0.97, 1) : rgb(1, 1, 1))
    ctx.fillPath()
    ctx.restoreGState()

    let image = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let dir = CommandLine.arguments[1]
draw(.light, to: "\(dir)/AppIcon.png")
draw(.dark, to: "\(dir)/AppIcon-dark.png")
draw(.tinted, to: "\(dir)/AppIcon-tinted.png")
