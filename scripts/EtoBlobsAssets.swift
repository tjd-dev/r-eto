import CoreGraphics
import Foundation
import ImageIO

@main
enum EtoBlobsAssets {
    static let resources = URL(fileURLWithPath: "src/ios/Fork/Resources")
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func main() throws {
        for blob in EtoBlob.all {
            try render([blob], width: 1024, height: 1024, path: "AppIcon.icon/Assets/\(blob.name).png")
        }
        for scale in [2, 3] {
            try render(EtoBlob.all, width: 120 * scale, height: 140 * scale,
                       path: "Eto.xcassets/EtoLaunchMark.imageset/EtoLaunchMark@\(scale)x.png")
        }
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
        let url = resources.appendingPathComponent(path)
        let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(file, ctx.makeImage()!, nil)
        guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
    }
}
