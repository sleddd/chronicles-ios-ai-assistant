import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Smith's app icon: the Familiar · Shaped avatar with its face, on a dark ground.
// Run in scripts/:  swift make-app-icon.swift   then copy icon-*.png into Smith/Resources/Assets.xcassets/AppIcon.appiconset/
let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func color(_ red: Int, _ green: Int, _ blue: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat(red) / 255, CGFloat(green) / 255, CGFloat(blue) / 255, alpha])!
}

// Ground: deep teal-navy at the top left to violet-navy at the bottom right
let ground = CGGradient(colorsSpace: space, colors: [color(12, 40, 58), color(22, 26, 56), color(30, 22, 64)] as CFArray, locations: [0, 0.55, 1])!
context.drawLinearGradient(ground, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])

// Its light on the floor
func glow(center: CGPoint, radiusX: CGFloat, radiusY: CGFloat, inner: CGColor, outer: CGColor) {
    context.saveGState()
    context.translateBy(x: center.x, y: center.y)
    context.scaleBy(x: 1, y: radiusY / radiusX)
    let gradient = CGGradient(colorsSpace: space, colors: [inner, outer] as CFArray, locations: [0, 1])!
    context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radiusX, options: [])
    context.restoreGState()
}
glow(center: CGPoint(x: 512, y: 212), radiusX: 300, radiusY: 46, inner: color(70, 120, 250, 0.55), outer: color(87, 99, 251, 0))

// The body: the look's own picture, drawn large with the best interpolation
let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: "app-icon-source.png") as CFURL, nil)!
let picture = CGImageSourceCreateImageAtIndex(source, 0, nil)!
let bodyWidth: CGFloat = 640
let bodyHeight = bodyWidth * CGFloat(picture.height) / CGFloat(picture.width)
let body = CGRect(x: (CGFloat(size) - bodyWidth) / 2, y: 512 - bodyHeight / 2 + 10, width: bodyWidth, height: bodyHeight)
context.interpolationQuality = .high
// The picture's glow is cut at its own edges: they are faded out, so no box shows on the ground
let maskWidth = Int(body.width), maskHeight = Int(body.height)
let mask = CGContext(data: nil, width: maskWidth, height: maskHeight, bitsPerComponent: 8, bytesPerRow: 0,
                     space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
mask.setFillColor(gray: 0, alpha: 1)
mask.fill(CGRect(x: 0, y: 0, width: maskWidth, height: maskHeight))
let fadeSteps = 48
for step in 1...fadeSteps {
    let inset = CGFloat(step) * 1.5
    mask.setFillColor(gray: CGFloat(step) / CGFloat(fadeSteps), alpha: 1)
    mask.fill(CGRect(x: 0, y: 0, width: maskWidth, height: maskHeight).insetBy(dx: inset, dy: inset))
}
context.saveGState()
context.clip(to: body, mask: mask.makeImage()!)
context.draw(picture, in: body)
context.restoreGState()

// The face (Familiar · Shaped: oval eyes with cheeks), a little below the middle
let faceY = body.midY - bodyHeight * 0.06
let eyeGap: CGFloat = 92
// Cheeks: soft rose
for side in [-1.0, 1.0] {
    glow(center: CGPoint(x: 512 + CGFloat(side) * (eyeGap + 62), y: faceY - 62), radiusX: 44, radiusY: 26,
         inner: color(255, 130, 190, 0.75), outer: color(255, 130, 190, 0))
}
// Eyes: ink ovals with a small light in each
for side in [-1.0, 1.0] {
    let center = CGPoint(x: 512 + CGFloat(side) * eyeGap, y: faceY)
    context.setFillColor(color(8, 8, 15, 0.9))
    context.fillEllipse(in: CGRect(x: center.x - 19, y: center.y - 30, width: 38, height: 60))
    context.setFillColor(color(255, 255, 255, 0.92))
    context.fillEllipse(in: CGRect(x: center.x - 2, y: center.y + 8, width: 13, height: 13))
}

let image = context.makeImage()!
func write(_ image: CGImage, side: Int, to name: String) {
    let scaled = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                           bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    scaled.interpolationQuality = .high
    scaled.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: name) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, scaled.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
}
write(image, side: 1024, to: "icon-1024.png")
write(image, side: 512, to: "icon-512.png")
write(image, side: 256, to: "icon-256.png")
