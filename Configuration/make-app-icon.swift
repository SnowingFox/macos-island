// Renders the Island app icon: CodeIsland's standing Clawd pixel mascot
// (rects from PixelCharacterView.swift, alert pose at rest) on a dark
// macOS-style rounded square.
import AppKit
import CoreGraphics

let out = CommandLine.arguments[1]
let S: CGFloat = 1024

let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8,
                    bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.interpolationQuality = .none
ctx.setShouldAntialias(true)

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [r, g, b, a])!
}

// macOS icon grid: 824pt body inside a 1024 canvas, ~185pt corner radius.
let inset: CGFloat = 100
let body = CGRect(x: inset, y: inset, width: S - 2 * inset, height: S - 2 * inset)
let radius: CGFloat = 185

// Soft drop shadow under the tile.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0, 0, 0, 0.35))
ctx.addPath(CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil))
ctx.setFillColor(rgb(0.07, 0.07, 0.08))
ctx.fillPath()
ctx.restoreGState()

// Tile: near-black vertical gradient, like the notch.
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil))
ctx.clip()
let grad = CGGradient(colorsSpace: cs,
                      colors: [rgb(0.17, 0.17, 0.19), rgb(0.05, 0.05, 0.06)] as CFArray,
                      locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: S / 2, y: body.maxY),
                       end: CGPoint(x: S / 2, y: body.minY), options: [])
// Faint top highlight line.
ctx.setFillColor(rgb(1, 1, 1, 0.06))
ctx.fill(CGRect(x: body.minX, y: body.maxY - 6, width: body.width, height: 6))
ctx.restoreGState()

// Clawd in SVG units: 15 wide; standing pose spans y 6...16 (incl. shadow).
let bodyC = rgb(0.871, 0.533, 0.427)   // #DE886D
let eyeC = rgb(0, 0, 0)
let svgW: CGFloat = 15, svgH: CGFloat = 10, y0: CGFloat = 6
let unit = floor((body.width * 0.62) / svgW)          // whole-pixel grid
let ox = round((S - svgW * unit) / 2)
let oy = round((S - svgH * unit) / 2) - unit * 0.3     // optical centring
// SVG y grows downward; CG y grows upward.
func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
    CGRect(x: ox + x * unit, y: S - (oy + (y - y0 + h) * unit), width: w * unit, height: h * unit)
}
ctx.setShouldAntialias(false)
// Ground shadow
ctx.setFillColor(rgb(0, 0, 0, 0.45)); ctx.fill(r(3, 15, 9, 1))
// Legs
ctx.setFillColor(bodyC)
for x: CGFloat in [3, 5, 9, 11] { ctx.fill(r(x, 11, 1, 4)) }
// Torso
ctx.fill(r(2, 6, 11, 7))
// Arms
ctx.fill(r(0, 9, 2, 2)); ctx.fill(r(13, 9, 2, 2))
// Eyes
ctx.setFillColor(eyeC)
ctx.fill(r(4, 8, 1, 2)); ctx.fill(r(10, 8, 1, 2))

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
