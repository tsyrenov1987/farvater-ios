// Renders the app icon (1024 px, opaque) from the mark: the fairway between a red can and a green
// cone on the deep tile, the same drawing as the Android adaptive icon and the Play listing icon.
// Run: swift scripts/render-icon.swift <out.png>
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024.0
let k = size / 72 // the mark's 72-unit tile (18…90 of the 108-unit adaptive canvas) fills the icon
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func rgb(_ v: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
}
ctx.setFillColor(rgb(0x0B3D4A))
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
// Flip to the mark's y-down coordinates, then move its 18…90 tile to the origin.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: k, y: -k)
ctx.translateBy(x: -18, y: -18)
let route = CGMutablePath()
route.move(to: CGPoint(x: 49, y: 82))
route.addCurve(to: CGPoint(x: 61, y: 52), control1: CGPoint(x: 49, y: 68), control2: CGPoint(x: 61, y: 64))
route.addCurve(to: CGPoint(x: 55, y: 27), control1: CGPoint(x: 61, y: 42), control2: CGPoint(x: 55, y: 36))
ctx.addPath(route)
ctx.setStrokeColor(rgb(0xFFFFFF))
ctx.setLineWidth(5)
ctx.setLineCap(.round)
ctx.strokePath()
ctx.setFillColor(rgb(0xE2574C))
ctx.fill(CGRect(x: 34, y: 42, width: 9, height: 13))
let cone = CGMutablePath()
cone.move(to: CGPoint(x: 66, y: 71))
cone.addLine(to: CGPoint(x: 71.5, y: 60))
cone.addLine(to: CGPoint(x: 77, y: 71))
cone.closeSubpath()
ctx.addPath(cone)
ctx.setFillColor(rgb(0x3DBE7E))
ctx.fillPath()
let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(out, ctx.makeImage()!, nil)
CGImageDestinationFinalize(out)
