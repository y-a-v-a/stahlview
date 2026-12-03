// Development tools for comparing stills (the native renderer against the web version):
//   --compare a.png b.png      per-cell mean colors and their differences
//   --crop in.png x,y,w,h out.png [--zoom n]
import Foundation
import CoreGraphics
import ImageIO
import StahlRender

enum DevTools {
    struct Bitmap { var w: Int, h: Int, rgba: [UInt8] }

    static func load(_ path: String) -> Bitmap? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? Bitmap(w: w, h: h, rgba: px) : nil
    }

    static func cellMeans(_ b: Bitmap, gx: Int, gy: Int) -> [[SIMD3<Double>]] {
        (0..<gy).map { j in (0..<gx).map { i in
            let x0 = i * b.w / gx, x1 = (i + 1) * b.w / gx, y0 = j * b.h / gy, y1 = (j + 1) * b.h / gy
            var s = SIMD3<Double>(0, 0, 0)
            for y in y0..<y1 { for x in x0..<x1 { let k = (y * b.w + x) * 4; s += SIMD3(Double(b.rgba[k]), Double(b.rgba[k + 1]), Double(b.rgba[k + 2])) } }
            return s / Double(max(1, (x1 - x0) * (y1 - y0)))
        } }
    }

    static func compare(_ pa: String, _ pb: String, gx: Int = 16, gy: Int = 9) -> Int32 {
        guard let a = load(pa), let b = load(pb) else { print("cannot read the images"); return 1 }
        print("A \(a.w)×\(a.h)  B \(b.w)×\(b.h)")
        let ma = cellMeans(a, gx: gx, gy: gy), mb = cellMeans(b, gx: gx, gy: gy)
        func f(_ v: SIMD3<Double>) -> String { String(format: "%3.0f %3.0f %3.0f", v.x, v.y, v.z) }
        var total = SIMD3<Double>(0, 0, 0), worst = 0.0
        for j in 0..<gy {
            var line = ""
            for i in 0..<gx {
                let d = mb[j][i] - ma[j][i]
                total += SIMD3(abs(d.x), abs(d.y), abs(d.z))
                worst = max(worst, max(abs(d.x), max(abs(d.y), abs(d.z))))
                line += String(format: "%+4.0f%+4.0f%+4.0f |", d.x, d.y, d.z)
            }
            print(line)
        }
        total /= Double(gx * gy)
        print("mean |B − A| per cell: \(f(total))   worst channel: \(String(format: "%.1f", worst))")
        print("row means A → B:")
        for j in 0..<gy {
            let ra = ma[j].reduce(SIMD3<Double>(0, 0, 0), +) / Double(gx), rb = mb[j].reduce(SIMD3<Double>(0, 0, 0), +) / Double(gx)
            print("  row \(j): \(f(ra)) → \(f(rb))")
        }
        return 0
    }

    static func crop(_ input: String, _ rect: String, _ output: String, zoom: Int) -> Int32 {
        let r = rect.split(separator: ",").compactMap { Int($0) }
        guard let b = load(input), r.count == 4 else { print("usage: --crop in.png x,y,w,h out.png"); return 1 }
        let x0 = max(0, min(b.w - 1, r[0])), y0 = max(0, min(b.h - 1, r[1]))
        let w = min(r[2], b.w - x0), h = min(r[3], b.h - y0), z = max(1, zoom)
        var out = [UInt8](repeating: 255, count: w * z * h * z * 4)
        for y in 0..<(h * z) { for x in 0..<(w * z) {
            let k = ((y0 + y / z) * b.w + x0 + x / z) * 4, o = (y * w * z + x) * 4
            out[o] = b.rgba[k + 2]; out[o + 1] = b.rgba[k + 1]; out[o + 2] = b.rgba[k]
        } }
        do { try Renderer.writePNG(try Renderer.image(bgra: out, width: w * z, height: h * z), to: URL(fileURLWithPath: output)); return 0 }
        catch { print("\(error)"); return 1 }
    }

    /// A macOS icon from a square picture: the picture in the system's rounded square, on a
    /// 1024 px transparent canvas with the standard margin and a soft shadow.
    static func icon(_ input: String, _ output: String) -> Int32 {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: input) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { print("usage: --icon square.png icon.png"); return 1 }
        let body = CGRect(x: 100, y: 100, width: 824, height: 824)
        let shape = CGPath(roundedRect: body, cornerWidth: 185.4, cornerHeight: 185.4, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.35))
        ctx.addPath(shape); ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(shape); ctx.clip()
        ctx.interpolationQuality = .high
        ctx.draw(image, in: body)
        // a hairline of light on the upper edge
        ctx.addPath(shape); ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.10)); ctx.setLineWidth(3); ctx.strokePath()
        guard let out = ctx.makeImage() else { return 1 }
        do { try Renderer.writePNG(out, to: URL(fileURLWithPath: output)); return 0 } catch { print("\(error)"); return 1 }
    }
}
