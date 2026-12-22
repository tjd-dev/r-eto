import CoreGraphics
import Foundation
import ImageIO

@main
enum EtoBlobsAssets {
    static let resources = URL(fileURLWithPath: "src/ios/Fork/Resources")
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func main() throws {
        try renderSmiley()
        for scale in [2, 3] {
            try render(EtoBlob.all, width: 120 * scale, height: 140 * scale,
                       path: "Eto.xcassets/EtoLaunchMark.imageset/EtoLaunchMark@\(scale)x.png")
        }
    }

    static func renderSmiley() throws {
        let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 512, y: 512)
        ctx.rotate(by: .pi / 24)
        ctx.setFillColor(red: 1, green: 0.835, blue: 0.075, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: -336, y: -336, width: 672, height: 672))

        // Cut through to the navy background so the features follow system tinting.
        ctx.setBlendMode(.clear)
        for x in [-93, 93] {
            ctx.fillEllipse(in: CGRect(x: x - 31, y: 18, width: 62, height: 148))
        }
        ctx.setLineWidth(44)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: -188, y: -65))
        ctx.addCurve(to: CGPoint(x: 188, y: -65), control1: CGPoint(x: -122, y: -247),
                     control2: CGPoint(x: 122, y: -247))
        ctx.strokePath()
        try save(ctx, path: "AppIcon.icon/Assets/Smile.png")
    }

    static func render(_ blobs: [EtoBlob], width: Int, height: Int, path: String) throws {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(height + width) / 2)
        ctx.scaleBy(x: CGFloat(width) / 100, y: -CGFloat(width) / 100)
        for blob in blobs {
            let shape = blob.path(phase: 0, motion: EtoActivity.idle.motion)
            let bounds = shape.boundingBoxOfPath
            let colors = [blob.light, blob.deep].map { CGColor(red: $0.red, green: $0.green, blue: $0.blue, alpha: 1) }
            let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 1])!
            ctx.saveGState()
            ctx.setAlpha(0.91)
            ctx.addPath(shape)
            ctx.clip()
            ctx.drawLinearGradient(gradient, start: CGPoint(x: bounds.midX, y: bounds.minY),
                                   end: CGPoint(x: bounds.midX, y: bounds.maxY), options: [])
            ctx.restoreGState()
        }
        try save(ctx, path: path)
    }

    static func save(_ ctx: CGContext, path: String) throws {
        let url = resources.appendingPathComponent(path)
        let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(file, ctx.makeImage()!, nil)
        guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
    }
}
