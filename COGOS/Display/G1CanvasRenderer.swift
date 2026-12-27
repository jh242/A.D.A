import Foundation
import CoreGraphics
import SwiftUI

/// Renders SwiftUI views or `CGImage` frames into stock G1 v1.66 576×136 1-bpp Windows BMPs.
///
/// Format verified against `src/notify/demo_image.c`:
/// - 62-byte header (14-byte BITMAPFILEHEADER + 40-byte BITMAPINFOHEADER + 8-byte palette)
/// - 72 bytes/row (`576 / 8`, already 4-byte aligned), bottom-up row order
/// - Total size: `62 + 72 * 136 = 9854` bytes
/// - Default polarity matches `pixelto4bithex_for_flash(~buf[i])`: bright pixels emit bit `0` (lit).
enum G1CanvasRenderer {
    static let width = 576
    static let height = 136
    static let rowBytes = 72
    static let headerSize = 62
    static let pixelDataSize = rowBytes * height
    static let bmpByteCount = headerSize + pixelDataSize

    private static let grayColorSpace = CGColorSpaceCreateDeviceGray()

    /// Snapshots a SwiftUI view into a 576×136 `CGImage` on the main actor.
    @MainActor
    static func snapshotView<V: View>(_ view: V) -> CGImage? {
        let framed = view
            .frame(width: CGFloat(width), height: CGFloat(height))
            .background(Color.black)
            .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: framed)
        renderer.scale = 1.0
        renderer.isOpaque = true
        return renderer.cgImage
    }

    /// Extracts a top-down 576×136 8-bit grayscale buffer from any `CGImage`.
    static func extractGrayscale(from cgImage: CGImage) -> [UInt8] {
        var grayPixels = [UInt8](repeating: 0, count: width * height)

        grayPixels.withUnsafeMutableBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width,
                    space: grayColorSpace,
                    bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else {
                return
            }
            ctx.setFillColor(gray: 0, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.interpolationQuality = .none
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        return grayPixels
    }

    /// Percentage (`0.0...100.0`) of lit micro-LED pixels in a 576×136 buffer.
    static func litPixelPercent(grayscaleTopDown pixels: [UInt8], threshold: UInt8 = 128) -> Double {
        guard !pixels.isEmpty else { return 0 }
        var lit = 0
        for px in pixels where px >= threshold {
            lit += 1
        }
        return (Double(lit) / Double(pixels.count)) * 100.0
    }

    /// Converts a top-down 576×136 8-bit buffer into a crisp 1-bpp thresholded `CGImage` for UI preview.
    static func makeMonochromeCGImage(grayscaleTopDown pixels: [UInt8], threshold: UInt8 = 128) -> CGImage? {
        guard pixels.count == width * height else { return nil }
        var binary = [UInt8](repeating: 0, count: pixels.count)
        for i in 0..<pixels.count where pixels[i] >= threshold {
            binary[i] = 255
        }
        let data = Data(binary)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 8,
            bytesPerRow: width,
            space: grayColorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    /// Converts any `CGImage` into a 576×136 uncompressed 1-bpp Windows BMP.
    /// Safe to run off the main thread.
    static func renderBMP(
        from cgImage: CGImage,
        threshold: UInt8 = 128,
        invert: Bool = false
    ) -> Data {
        let grayPixels = extractGrayscale(from: cgImage)
        return encodeBMP(grayscaleTopDown: grayPixels, threshold: threshold, invert: invert)
    }

    /// Encodes a top-down 576×136 8-bit grayscale buffer into a bottom-up 1-bpp BMP
    /// using a single pre-allocated byte array (zero per-row `Data.append` overhead).
    static func encodeBMP(
        grayscaleTopDown pixels: [UInt8],
        threshold: UInt8 = 128,
        invert: Bool = false
    ) -> Data {
        var buffer = [UInt8](repeating: 0, count: bmpByteCount)

        // BITMAPFILEHEADER (14 bytes)
        buffer[0] = 0x42 // 'B'
        buffer[1] = 0x4D // 'M'
        writeLE(UInt32(bmpByteCount), into: &buffer, at: 2)
        writeLE(UInt32(headerSize), into: &buffer, at: 10)

        // BITMAPINFOHEADER (40 bytes)
        writeLE(UInt32(40), into: &buffer, at: 14)
        writeLE(Int32(width), into: &buffer, at: 18)
        writeLE(Int32(height), into: &buffer, at: 22) // positive = bottom-up rows
        writeLE(UInt16(1), into: &buffer, at: 26) // planes
        writeLE(UInt16(1), into: &buffer, at: 28) // bitCount
        writeLE(UInt32(pixelDataSize), into: &buffer, at: 34)
        writeLE(Int32(2835), into: &buffer, at: 38) // ~72 DPI X
        writeLE(Int32(2835), into: &buffer, at: 42) // ~72 DPI Y
        writeLE(UInt32(2), into: &buffer, at: 46) // colorsUsed

        // 2-entry RGBQUAD color table (8 bytes): index 0 = black, index 1 = white.
        buffer[58] = 0xFF
        buffer[59] = 0xFF
        buffer[60] = 0xFF

        // Bottom-up 1-bpp pixel rows.
        // With `demo_image.c` inverting every byte (`~buf[i]`), bit 0 = lit, bit 1 = dark.
        let pixelCount = pixels.count
        for bmpRow in 0..<height {
            let srcRowOffset = (height - 1 - bmpRow) * width
            let dstRowOffset = headerSize + bmpRow * rowBytes

            for byteIdx in 0..<rowBytes {
                var byte: UInt8 = 0
                let baseX = srcRowOffset + byteIdx * 8
                for bit in 0..<8 {
                    let pixelIndex = baseX + bit
                    let luma = pixelIndex < pixelCount ? pixels[pixelIndex] : 0
                    let isBright = luma >= threshold
                    if invert ? isBright : !isBright {
                        byte |= (0x80 >> bit)
                    }
                }
                buffer[dstRowOffset + byteIdx] = byte
            }
        }

        return Data(buffer)
    }

    private static func writeLE<T: FixedWidthInteger>(_ value: T, into buffer: inout [UInt8], at offset: Int) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { raw in
            for i in 0..<raw.count {
                buffer[offset + i] = raw[i]
            }
        }
    }
}
