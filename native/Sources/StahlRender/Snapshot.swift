// Offscreen frames: stills, the app icon, and the tests' eyes.
import Foundation
import Metal
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import StahlCore

extension Renderer {
    /// Renders one frame offscreen and returns its pixels as BGRA bytes (row 0 = top).
    public func renderPixels(_ input: FrameInput, width: Int, height: Int, renderScale: Double = 1) throws -> [UInt8] {
        precondition(outputFormat == .bgra8Unorm, "snapshots are taken with a bgra8Unorm renderer")
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: outputFormat, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        guard let target = device.makeTexture(descriptor: d),
              let queue = device.makeCommandQueue(),
              let cb = queue.makeCommandBuffer(),
              let readback = device.makeBuffer(length: width * height * 4, options: .storageModeShared)
        else { throw RenderError.allocation("snapshot target") }
        render(input, to: target, commandBuffer: cb, renderScale: renderScale)
        guard let blit = cb.makeBlitCommandEncoder() else { throw RenderError.allocation("blit encoder") }
        blit.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: readback, destinationOffset: 0, destinationBytesPerRow: width * 4, destinationBytesPerImage: width * height * 4)
        blit.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        if let error = cb.error { throw RenderError.shader("snapshot: \(error)") }
        return [UInt8](UnsafeBufferPointer(start: readback.contents().assumingMemoryBound(to: UInt8.self), count: width * height * 4))
    }

    /// Renders one frame offscreen as an sRGB image.
    public func snapshot(_ input: FrameInput, width: Int, height: Int, renderScale: Double = 1) throws -> CGImage {
        let pixels = try renderPixels(input, width: width, height: height, renderScale: renderScale)
        return try Renderer.image(bgra: pixels, width: width, height: height)
    }

    public static func image(bgra pixels: [UInt8], width: Int, height: Int) throws -> CGImage {
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw RenderError.allocation("image") }
        return image
    }

    public static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw RenderError.allocation("PNG destination at \(url.path)")
        }
        CGImageDestinationAddImage(dest, image, nil)
        if !CGImageDestinationFinalize(dest) { throw RenderError.allocation("PNG at \(url.path)") }
    }
}
