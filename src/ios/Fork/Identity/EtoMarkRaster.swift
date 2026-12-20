//
//  EtoMarkRaster.swift
//  Fork - the gooey blend as pixels.
//
//  Draws a composition's still frame the way the canvas's SVG filter does:
//  circles into an alpha plane, a Gaussian blur, then alpha' = scale * alpha
//  + offset, clamped. Used by scripts/eto-mark.sh to write the icon masks,
//  the launch images and the sprite previews, and by the tests to prove the
//  fillets and the sprite's tethers exist.
//
//  CoreGraphics and ImageIO exist on macOS and iOS and are not in the
//  harness's exclude list.
//

import CoreGraphics
import Foundation
import ImageIO

enum EtoMarkRaster {
    /// What fills the pixel box: the whole design canvas (the icon plate) or
    /// the art alone with a one-sigma margin (launch images).
    enum Fit: Sendable {
        case canvas
        case art
    }

    /// A pixel box and the transform from composition units into it.
    struct Frame: Sendable {
        var width: Int
        var height: Int
        var transform: CGAffineTransform

        var rect: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }
    }

    static func frame(for composition: EtoMarkComposition, pixels: Int, fit: Fit) -> Frame {
        switch fit {
        case .canvas:
            let canvas = composition.canvasSize
            let height = Int((CGFloat(pixels) * canvas.height / canvas.width).rounded())
            let box = CGRect(x: 0, y: 0, width: CGFloat(pixels), height: CGFloat(height))
            let source = CGRect(origin: .zero, size: canvas)
            return Frame(width: pixels, height: height,
                         transform: EtoMarkComposition.fitTransform(from: source, into: box))
        case .art:
            let source = composition.paddedArtRect
            let height = Int((CGFloat(pixels) * source.height / source.width).rounded())
            let box = CGRect(x: 0, y: 0, width: CGFloat(pixels), height: CGFloat(height))
            return Frame(width: pixels, height: height,
                         transform: EtoMarkComposition.fitTransform(from: source, into: box))
        }
    }

    // MARK: - Coverage, blur, threshold

    /// Anti-aliased coverage (0...1) of the still-frame circles of `group`.
    static func coverage(of group: EtoBlobGroup, in frame: Frame) -> [Float] {
        coverage(of: group.circles, in: frame)
    }

    /// Anti-aliased coverage (0...1) of `circles`, in composition units.
    static func coverage(of circles: [EtoCircle], in frame: Frame) -> [Float] {
        let count = frame.width * frame.height
        var bytes = [UInt8](repeating: 0, count: count)
        bytes.withUnsafeMutableBytes { raw in
            // An 8-bit grey plane: white circles on black read back as coverage.
            guard let base = raw.baseAddress,
                  let ctx = CGContext(data: base, width: frame.width, height: frame.height,
                                      bitsPerComponent: 8, bytesPerRow: frame.width,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return }
            // Composition space is y-down; CoreGraphics is y-up.
            ctx.translateBy(x: 0, y: CGFloat(frame.height))
            ctx.scaleBy(x: 1, y: -1)
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setFillColor(gray: 1, alpha: 1)
            for circle in circles {
                ctx.fillEllipse(in: circle.frame.applying(frame.transform))
            }
        }
        return bytes.map { Float($0) / 255 }
    }

    /// Separable Gaussian blur with sigma in pixels. Outside the box is 0.
    static func blurred(_ plane: [Float], width: Int, height: Int, sigma: Float) -> [Float] {
        guard sigma > 0.01 else { return plane }
        let radius = Int((sigma * 3).rounded(.up))
        var kernel = [Float](repeating: 0, count: radius * 2 + 1)
        var sum: Float = 0
        for i in -radius...radius {
            let w = expf(-Float(i * i) / (2 * sigma * sigma))
            kernel[i + radius] = w
            sum += w
        }
        for i in kernel.indices { kernel[i] /= sum }

        var horizontal = [Float](repeating: 0, count: plane.count)
        plane.withUnsafeBufferPointer { src in
            horizontal.withUnsafeMutableBufferPointer { dst in
                for y in 0..<height {
                    let row = y * width
                    for x in 0..<width {
                        var acc: Float = 0
                        let lo = max(-radius, -x), hi = min(radius, width - 1 - x)
                        if lo <= hi {
                            for k in lo...hi {
                                acc += src[row + x + k] * kernel[k + radius]
                            }
                        }
                        dst[row + x] = acc
                    }
                }
            }
        }
        var out = [Float](repeating: 0, count: plane.count)
        horizontal.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for y in 0..<height {
                    let lo = max(-radius, -y), hi = min(radius, height - 1 - y)
                    for x in 0..<width {
                        var acc: Float = 0
                        if lo <= hi {
                            for k in lo...hi {
                                acc += src[(y + k) * width + x] * kernel[k + radius]
                            }
                        }
                        dst[y * width + x] = acc
                    }
                }
            }
        }
        return out
    }

    /// The goo threshold, the feColorMatrix alpha row: alpha' = clamp(scale *
    /// alpha + offset, 0, 1).
    static func thresholded(_ plane: [Float], scale: Double, offset: Double) -> [Float] {
        let scale = Float(scale), offset = Float(offset)
        var out = plane
        for i in out.indices {
            out[i] = min(max(out[i] * scale + offset, 0), 1)
        }
        return out
    }

    /// The field's final alpha plane: blur (unless the group is crisp), then
    /// the goo threshold. The order matters: thresholding first would leave
    /// the notches between circles empty and only soften the edge.
    static func alphaPlane(of group: EtoBlobGroup, composition: EtoMarkComposition, in frame: Frame) -> [Float] {
        alphaPlane(of: group, alphaScale: composition.alphaScale, alphaOffset: composition.alphaOffset, in: frame)
    }

    static func alphaPlane(of group: EtoBlobGroup, alphaScale: Double, alphaOffset: Double, in frame: Frame) -> [Float] {
        var plane = coverage(of: group, in: frame)
        if group.gooey {
            let sigmaPixels = Float(group.sigma * frame.transform.a)
            plane = blurred(plane, width: frame.width, height: frame.height, sigma: sigmaPixels)
            plane = thresholded(plane, scale: alphaScale, offset: alphaOffset)
        }
        return plane
    }

    /// 8-bit alpha mask of one field.
    static func mask(of group: EtoBlobGroup, composition: EtoMarkComposition, in frame: Frame) -> [UInt8] {
        bytes(alphaPlane(of: group, composition: composition, in: frame))
    }

    /// A 0...1 plane as 8-bit values.
    static func bytes(_ plane: [Float]) -> [UInt8] {
        plane.map { UInt8((min(max($0, 0), 1) * 255).rounded()) }
    }

    // MARK: - Images

    /// A black image whose alpha is `mask`, for Icon Composer to recolour.
    static func maskImage(_ mask: [UInt8], width: Int, height: Int) -> CGImage? {
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) {
            rgba[i * 4 + 3] = mask[i]
        }
        return image(fromPremultipliedRGBA: rgba, width: width, height: height)
    }

    /// Every field composited over an optional plate, in paint order.
    static func composite(_ composition: EtoMarkComposition, in frame: Frame, appearance: EtoAppearance,
                          forIcon: Bool, plate: Bool) -> CGImage? {
        let width = frame.width, height = frame.height
        var r = [Float](repeating: 0, count: width * height)
        var g = r, b = r, a = r
        if plate {
            let top = EtoPalette.plateTop(appearance), bottom = EtoPalette.plateBottom(appearance)
            for y in 0..<height {
                let t = height > 1 ? Double(y) / Double(height - 1) : 0
                let c = top.mixed(with: bottom, t: t)
                for x in 0..<width {
                    let i = y * width + x
                    r[i] = Float(c.red); g[i] = Float(c.green); b[i] = Float(c.blue); a[i] = 1
                }
            }
        }
        for group in composition.groups {
            let plane = alphaPlane(of: group, composition: composition, in: frame)
            let c = EtoPalette.rgb(group.paint, appearance, forIcon: forIcon)
            let cr = Float(c.red), cg = Float(c.green), cb = Float(c.blue)
            for i in plane.indices where plane[i] > 0 {
                let sa = plane[i]
                let keep = 1 - sa
                r[i] = cr * sa + r[i] * keep
                g[i] = cg * sa + g[i] * keep
                b[i] = cb * sa + b[i] * keep
                a[i] = sa + a[i] * keep
            }
        }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) {
            rgba[i * 4] = UInt8((min(max(r[i], 0), 1) * 255).rounded())
            rgba[i * 4 + 1] = UInt8((min(max(g[i], 0), 1) * 255).rounded())
            rgba[i * 4 + 2] = UInt8((min(max(b[i], 0), 1) * 255).rounded())
            rgba[i * 4 + 3] = UInt8((min(max(a[i], 0), 1) * 255).rounded())
        }
        return image(fromPremultipliedRGBA: rgba, width: width, height: height)
    }

    static func image(fromPremultipliedRGBA rgba: [UInt8], width: Int, height: Int) -> CGImage? {
        let data = Data(rgba)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: info, provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }

    static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    // MARK: - The Loading Sprite

    /// The sprite's 100-unit box fitted into a square of `pixels`.
    static func spriteFrame(pixels: Int) -> Frame {
        let box = CGRect(x: 0, y: 0, width: CGFloat(pixels), height: CGFloat(pixels))
        return Frame(width: pixels, height: pixels,
                     transform: EtoMarkComposition.fitTransform(from: EtoSpriteGeometry.box, into: box))
    }

    /// The alpha plane of one sprite layer (the sun's is blurred and
    /// thresholded; satellites are crisp).
    static func spriteAlphaPlane(of layer: EtoBlobGroup, in frame: Frame) -> [Float] {
        alphaPlane(of: layer, alphaScale: EtoSpriteGeometry.alphaScale,
                   alphaOffset: EtoSpriteGeometry.alphaOffset, in: frame)
    }

    /// The sprite on a transparent square, every layer multiplied onto the
    /// ones below it (W3C `multiply` with source-over), as the board draws it.
    static func spriteImage(_ pose: EtoSpritePose, pixels: Int) -> CGImage? {
        let frame = spriteFrame(pixels: pixels)
        let count = pixels * pixels
        // Premultiplied.
        var r = [Float](repeating: 0, count: count)
        var g = r, b = r, a = r
        for layer in EtoSpriteGeometry.layers(pose) {
            let plane = spriteAlphaPlane(of: layer, in: frame)
            let c = EtoPalette.rgb(layer.paint, .light)
            let cr = Float(c.red), cg = Float(c.green), cb = Float(c.blue)
            for i in plane.indices where plane[i] > 0 {
                let sa = plane[i], ba = a[i]
                // Over a transparent backdrop multiply is the source colour;
                // over an opaque one it is backdrop * source.
                r[i] = sa * cr * (1 - ba + r[i]) + (1 - sa) * r[i]
                g[i] = sa * cg * (1 - ba + g[i]) + (1 - sa) * g[i]
                b[i] = sa * cb * (1 - ba + b[i]) + (1 - sa) * b[i]
                a[i] = sa + ba * (1 - sa)
            }
        }
        var rgba = [UInt8](repeating: 0, count: count * 4)
        for i in 0..<count {
            rgba[i * 4] = UInt8((min(max(r[i], 0), 1) * 255).rounded())
            rgba[i * 4 + 1] = UInt8((min(max(g[i], 0), 1) * 255).rounded())
            rgba[i * 4 + 2] = UInt8((min(max(b[i], 0), 1) * 255).rounded())
            rgba[i * 4 + 3] = UInt8((min(max(a[i], 0), 1) * 255).rounded())
        }
        return image(fromPremultipliedRGBA: rgba, width: pixels, height: pixels)
    }

    // MARK: - Proof points

    /// For every pair of overlapping circles in a gooey group, a point just
    /// outside the union of the two circles but inside the fillet the
    /// threshold adds: the boundary intersection pushed 0.3 sigma away from
    /// the line between the centres. In composition units.
    static func notchSamples(for composition: EtoMarkComposition) -> [CGPoint] {
        composition.groups.flatMap(notchSamples(for:))
    }

    /// The notch samples of one field (none for a crisp or single circle).
    /// Measured at full size, every fillet of both compositions reaches 0.40
    /// to 0.65 sigma past the rims' crossing, so 0.3 sigma is inside it.
    static func notchSamples(for group: EtoBlobGroup) -> [CGPoint] {
        var points: [CGPoint] = []
        let circles = group.circles
        if group.gooey, circles.count > 1 {
            for i in 0..<(circles.count - 1) {
                for j in (i + 1)..<circles.count {
                    let p = circles[i], q = circles[j]
                    let dx = q.center.x - p.center.x, dy = q.center.y - p.center.y
                    let d = sqrt(dx * dx + dy * dy)
                    guard d > 0, d < p.radius + q.radius, d > abs(p.radius - q.radius) else { continue }
                    // Radical line: distance from p's centre along the centre line.
                    let along = (d * d + p.radius * p.radius - q.radius * q.radius) / (2 * d)
                    let h = sqrt(max(p.radius * p.radius - along * along, 0))
                    let ux = dx / d, uy = dy / d
                    let base = CGPoint(x: p.center.x + ux * along, y: p.center.y + uy * along)
                    let push = h + group.sigma * 0.3
                    points.append(CGPoint(x: base.x - uy * push, y: base.y + ux * push))
                    points.append(CGPoint(x: base.x + uy * push, y: base.y - ux * push))
                }
            }
        }
        return points
    }
}
