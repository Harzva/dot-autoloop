#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Zero-dependency CoreGraphics/AppKit macOS icon generator for DotCrew.app.
// Palette (Editorial Paper — ZERO dark/military green):
//   Linen canvas:  #FAF8F4 -> #F3EFE9
//   Hairline ring: #DFD8CE
//   Terracotta:    #A64222 (daytime 07–24h / primary cadence accent)
//   Slate-Indigo:  #2C547E (night 00–07h / quiet watch accent)
//   Warm Charcoal: #1F1C19

struct RGB {
  let r: CGFloat
  let g: CGFloat
  let b: CGFloat
  let a: CGFloat

  init(hex: UInt32, alpha: CGFloat = 1.0) {
    self.r = CGFloat((hex >> 16) & 0xFF) / 255.0
    self.g = CGFloat((hex >> 8) & 0xFF) / 255.0
    self.b = CGFloat(hex & 0xFF) / 255.0
    self.a = alpha
  }

  var cgColor: CGColor {
    CGColor(
      colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
      components: [r, g, b, a]
    )!
  }
}

func makeSquirclePath(in rect: CGRect, radius: CGFloat) -> CGPath {
  // Continuous superellipse-like rounded rect matching macOS icon silhouette.
  let bezier = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
  let path = CGMutablePath()
  var points = [NSPoint](repeating: .zero, count: 3)
  for i in 0..<bezier.elementCount {
    let type = bezier.element(at: i, associatedPoints: &points)
    switch type {
    case .moveTo:
      path.move(to: points[0])
    case .lineTo:
      path.addLine(to: points[0])
    case .curveTo, .cubicCurveTo:
      path.addCurve(to: points[2], control1: points[0], control2: points[1])
    case .quadraticCurveTo:
      path.addQuadCurve(to: points[1], control: points[0])
    case .closePath:
      path.closeSubpath()
    @unknown default:
      break
    }
  }
  return path
}

func drawDot(
  in ctx: CGContext,
  center: CGPoint,
  radius: CGFloat,
  fill: RGB,
  stroke: RGB? = nil,
  lineWidth: CGFloat = 0
) {
  let rect = CGRect(
    x: center.x - radius,
    y: center.y - radius,
    width: radius * 2,
    height: radius * 2
  )
  ctx.saveGState()
  ctx.setFillColor(fill.cgColor)
  ctx.fillEllipse(in: rect)
  if let stroke, lineWidth > 0 {
    ctx.setStrokeColor(stroke.cgColor)
    ctx.setLineWidth(lineWidth)
    ctx.strokeEllipse(in: rect)
  }
  ctx.restoreGState()
}

func renderDotCrewIcon(to outputPath: String, size: Int = 1024) throws {
  let width = size
  let height = size
  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

  guard
    let ctx = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )
  else {
    throw NSError(domain: "DotCrewIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGContext"])
  }

  let s = CGFloat(size)
  ctx.setAllowsAntialiasing(true)
  ctx.setShouldAntialias(true)
  ctx.interpolationQuality = .high

  // Colors
  let linenTop = RGB(hex: 0xFDFBF7)
  let linenMid = RGB(hex: 0xFAF8F4)
  let linenBot = RGB(hex: 0xF1ECE3)
  let hairline = RGB(hex: 0xDCD5CA)
  let subtleTick = RGB(hex: 0xBDB4A7)
  let terracotta = RGB(hex: 0xA64222)
  let terracottaSoft = RGB(hex: 0xA64222, alpha: 0.14)
  let slateIndigo = RGB(hex: 0x2C547E)
  let slateIndigoSoft = RGB(hex: 0x2C547E, alpha: 0.12)
  let warmStone = RGB(hex: 0x6E635B)
  let paperInnerGlow = RGB(hex: 0xFFFFFF, alpha: 0.85)
  let dropShadow = RGB(hex: 0x1F1C19, alpha: 0.22)

  // Standard macOS icon canvas: 824x824 inset inside 1024x1024 (100px margin)
  let inset = s * (100.0 / 1024.0)
  let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
  let cornerRadius = cardRect.width * 0.2237
  let squircle = makeSquirclePath(in: cardRect, radius: cornerRadius)

  // 1. Soft grounding shadow under squircle
  ctx.saveGState()
  ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.016), blur: s * 0.032, color: dropShadow.cgColor)
  ctx.addPath(squircle)
  ctx.setFillColor(linenMid.cgColor)
  ctx.fillPath()
  ctx.restoreGState()

  // 2. Editorial warm paper gradient inside squircle
  ctx.saveGState()
  ctx.addPath(squircle)
  ctx.clip()

  let bgColors = [linenTop.cgColor, linenMid.cgColor, linenBot.cgColor] as CFArray
  let bgLocations: [CGFloat] = [0.0, 0.55, 1.0]
  if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: bgLocations) {
    ctx.drawLinearGradient(
      grad,
      start: CGPoint(x: s * 0.5, y: cardRect.maxY),
      end: CGPoint(x: s * 0.5, y: cardRect.minY),
      options: []
    )
  }

  let center = CGPoint(x: s * 0.5, y: s * 0.5)
  let outerRadius = cardRect.width * 0.348
  let innerRadius = cardRect.width * 0.218

  // 3. Crisp annular night sector arc (00h..07h: top 90deg clockwise to -15deg in CG coords)
  // Kept strictly along the orbital track so the central emblem sits on pure warm linen.
  let angle00 = CGFloat.pi / 2.0
  let angle07 = angle00 - 7.0 * (CGFloat.pi / 12.0)

  ctx.saveGState()
  ctx.setStrokeColor(slateIndigoSoft.cgColor)
  ctx.setLineWidth(s * 0.076)
  ctx.setLineCap(.round)
  ctx.addArc(center: center, radius: outerRadius, startAngle: angle00, endAngle: angle07, clockwise: true)
  ctx.strokePath()
  ctx.restoreGState()

  // 4. Concentric editorial hairline tracks
  ctx.saveGState()
  ctx.setStrokeColor(hairline.cgColor)
  ctx.setLineWidth(s * 0.005)
  ctx.strokeEllipse(
    in: CGRect(
      x: center.x - outerRadius,
      y: center.y - outerRadius,
      width: outerRadius * 2,
      height: outerRadius * 2
    )
  )
  ctx.setLineWidth(s * 0.0038)
  ctx.setLineDash(phase: 0, lengths: [s * 0.011, s * 0.011])
  ctx.strokeEllipse(
    in: CGRect(
      x: center.x - innerRadius,
      y: center.y - innerRadius,
      width: innerRadius * 2,
      height: innerRadius * 2
    )
  )
  ctx.restoreGState()

  // 5. Cardinal 00 / 06 / 12 / 18 precision ticks
  ctx.saveGState()
  ctx.setStrokeColor(subtleTick.cgColor)
  ctx.setLineWidth(s * 0.005)
  ctx.setLineCap(.round)
  for h in [0, 6, 12, 18] {
    let a = angle00 - CGFloat(h) * (CGFloat.pi / 12.0)
    let r1 = outerRadius + s * 0.056
    let r2 = outerRadius + s * 0.078
    ctx.move(to: CGPoint(x: center.x + cos(a) * r1, y: center.y + sin(a) * r1))
    ctx.addLine(to: CGPoint(x: center.x + cos(a) * r2, y: center.y + sin(a) * r2))
  }
  ctx.strokePath()
  ctx.restoreGState()

  // 6. 12 Orbital Cadence Dots (2h rhythm: 00, 02, 04, 06 = Night Slate-Indigo; 08..22 = Day Terracotta)
  for slot in 0..<12 {
    let hour = slot * 2
    let a = angle00 - CGFloat(hour) * (CGFloat.pi / 12.0)
    let pt = CGPoint(x: center.x + cos(a) * outerRadius, y: center.y + sin(a) * outerRadius)
    let isNight = hour < 7
    let dotColor = isNight ? slateIndigo : terracotta
    let isMilestone = (hour == 0 || hour == 12 || hour == 18)
    let radius = isMilestone ? s * 0.030 : s * 0.022

    // Subtle paper ring cutout around each orbital dot so track meets dot cleanly
    drawDot(in: ctx, center: pt, radius: radius + s * 0.010, fill: linenMid)
    if hour == 18 {
      // Handoff highlight halo at 18:00
      drawDot(in: ctx, center: pt, radius: radius + s * 0.018, fill: terracottaSoft)
    }
    drawDot(in: ctx, center: pt, radius: radius, fill: dotColor)
  }

  // 7. Central DotCrew Emblem: Dual-dot Relay Pair (Terracotta primary + Slate-Indigo companion + dotted bridge)
  let leftCenter = CGPoint(x: center.x - s * 0.070, y: center.y)
  let rightCenter = CGPoint(x: center.x + s * 0.082, y: center.y)

  // Dashed handoff connector line between the two crew dots
  ctx.saveGState()
  ctx.setStrokeColor(warmStone.cgColor)
  ctx.setLineWidth(s * 0.0085)
  ctx.setLineCap(.round)
  ctx.setLineDash(phase: 0, lengths: [s * 0.008, s * 0.018])
  ctx.move(to: CGPoint(x: leftCenter.x + s * 0.062, y: center.y))
  ctx.addLine(to: CGPoint(x: rightCenter.x - s * 0.044, y: center.y))
  ctx.strokePath()
  ctx.restoreGState()

  // Primary Terracotta Core Dot (with subtle warm ring)
  drawDot(in: ctx, center: leftCenter, radius: s * 0.078, fill: terracottaSoft)
  drawDot(in: ctx, center: leftCenter, radius: s * 0.060, fill: terracotta)

  // Companion Slate-Indigo Relay Dot
  drawDot(in: ctx, center: rightCenter, radius: s * 0.054, fill: slateIndigoSoft)
  drawDot(in: ctx, center: rightCenter, radius: s * 0.040, fill: slateIndigo)

  // Subtle top-edge inner glass highlight for Apple HIG crispness
  ctx.saveGState()
  let innerRect = cardRect.insetBy(dx: s * 0.004, dy: s * 0.004)
  let innerSquircle = makeSquirclePath(in: innerRect, radius: cornerRadius - s * 0.004)
  ctx.addPath(innerSquircle)
  ctx.setStrokeColor(paperInnerGlow.cgColor)
  ctx.setLineWidth(s * 0.004)
  ctx.strokePath()
  ctx.restoreGState()

  ctx.restoreGState()  // end squircle clip

  // 8. Crisp 1.5px warm editorial hairline border around squircle
  ctx.saveGState()
  ctx.addPath(squircle)
  ctx.setStrokeColor(RGB(hex: 0xD7CFC3, alpha: 0.95).cgColor)
  ctx.setLineWidth(s * 0.0035)
  ctx.strokePath()
  ctx.restoreGState()

  guard let cgImage = ctx.makeImage() else {
    throw NSError(domain: "DotCrewIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to materialize CGImage"])
  }

  let rep = NSBitmapImageRep(cgImage: cgImage)
  rep.size = NSSize(width: width, height: height)
  guard let pngData = rep.representation(using: .png, properties: [:]) else {
    throw NSError(domain: "DotCrewIcon", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
  }

  let outURL = URL(fileURLWithPath: outputPath)
  try FileManager.default.createDirectory(
    at: outURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
  )
  try pngData.write(to: outURL, options: .atomic)
}

// Entrypoint
let args = CommandLine.arguments.dropFirst()
guard let outPath = args.first, !outPath.isEmpty else {
  fputs("Usage: swift generate-icon.swift <output.png>\n", stderr)
  exit(2)
}

do {
  try renderDotCrewIcon(to: outPath)
} catch {
  fputs("Icon generation failed: \(error.localizedDescription)\n", stderr)
  exit(1)
}
