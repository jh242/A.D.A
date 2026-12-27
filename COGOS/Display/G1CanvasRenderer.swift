import Foundation
import CoreGraphics
import SwiftUI

/// Renders SwiftUI views or pixel buffers into stock G1 v1.66 1-bpp Windows BMPs.
///
/// Verified against `src/gui/gui.h:16-19`, `src/gui/gui.c:1307-1327`, and `src/notify/demo_image.c:18, 83`:
/// - Logical safe UI window: **576×136** (`9,854 B`), placed by stock UI at **`(x = 32, y = 32)`**.
/// - Full firmware framebuffer: **640×200** (`80` bytes/row, `62 + 16,000 = 16,062 B` == `DEMO_IMAGE_SIZE 0x3EBE`).
/// - `get_demo_image_source_from_flash()` copies rows directly into `panel_buffer[0..height-1]` at `(0, 0)`,
///   so embedding the logical `576×136` canvas inside `640×200` at `(32, 32)` prevents top cutoff
///   and clears the lower rows (`168..199`).
/// - Default polarity matches `pixelto4bithex_for_flash(~buf[i])`: bright pixels emit bit `0` (lit).
enum G1CanvasRenderer {
    // Logical safe HUD window (matches `0x4E` / Dashboard / Notifications content area).
    static let width = 576
    static let height = 136
    static let rowBytes = 72
    static let headerSize = 62
    static let pixelDataSize = rowBytes * height
    static let bmpByteCount = headerSize + pixelDataSize

    // Full JBD013VGA firmware framebuffer (`GUI_SCREEN_WIDTH × PANEL_FB_ROWS`).
    static let panelWidth = 640
    static let panelHeight = 200
    static let panelRowBytes = 80
    static let panelPixelDataSize = panelRowBytes * panelHeight
    static let panelBMPByteCount = headerSize + panelPixelDataSize
    static let defaultSafeOriginX = 32
    static let defaultSafeOriginY = 32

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

    /// Embeds a top-down 576×136 logical raster into a dark 640×200 firmware framebuffer at `(originX, originY)`.
    static func embedInPanelFrame(
        _ logical576x136: [UInt8],
        originX: Int = defaultSafeOriginX,
        originY: Int = defaultSafeOriginY
    ) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: panelWidth * panelHeight)
        let srcCount = logical576x136.count

        for sy in 0..<height {
            let dy = sy + originY
            guard dy >= 0, dy < panelHeight else { continue }
            let srcRow = sy * width
            let dstRow = dy * panelWidth
            for sx in 0..<width {
                let dx = sx + originX
                guard dx >= 0, dx < panelWidth else { continue }
                let sIdx = srcRow + sx
                if sIdx < srcCount {
                    out[dstRow + dx] = logical576x136[sIdx]
                }
            }
        }
        return out
    }

    /// Percentage (`0.0...100.0`) of lit micro-LED pixels in any grayscale buffer.
    static func litPixelPercent(grayscaleTopDown pixels: [UInt8], threshold: UInt8 = 128) -> Double {
        guard !pixels.isEmpty else { return 0 }
        var lit = 0
        for px in pixels where px >= threshold {
            lit += 1
        }
        return (Double(lit) / Double(pixels.count)) * 100.0
    }

    /// Converts a top-down 8-bit buffer of arbitrary dimensions into a crisp 1-bpp thresholded `CGImage`.
    static func makeMonochromeCGImage(
        grayscaleTopDown pixels: [UInt8],
        width: Int,
        height: Int,
        threshold: UInt8 = 128
    ) -> CGImage? {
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

    /// Convenience overload for logical 576×136 buffers.
    static func makeMonochromeCGImage(grayscaleTopDown pixels: [UInt8], threshold: UInt8 = 128) -> CGImage? {
        makeMonochromeCGImage(grayscaleTopDown: pixels, width: width, height: height, threshold: threshold)
    }

    /// Converts any `CGImage` into a 576×136 uncompressed 1-bpp Windows BMP.
    static func renderBMP(
        from cgImage: CGImage,
        threshold: UInt8 = 128,
        invert: Bool = false
    ) -> Data {
        let grayPixels = extractGrayscale(from: cgImage)
        return encodeBMP(grayscaleTopDown: grayPixels, threshold: threshold, invert: invert)
    }

    /// Encodes a top-down 576×136 grayscale buffer inside a full 640×200 (`16,062 B`) 1-bpp BMP
    /// anchored at `(originX, originY)` (default `(32, 32)` matching `gui_screen_x/y_offset()`).
    static func encodePanelBMP(
        from576x136 pixels: [UInt8],
        originX: Int = defaultSafeOriginX,
        originY: Int = defaultSafeOriginY,
        threshold: UInt8 = 128,
        invert: Bool = false
    ) -> Data {
        let embedded = embedInPanelFrame(pixels, originX: originX, originY: originY)
        return encodeBMP(
            grayscaleTopDown: embedded,
            width: panelWidth,
            height: panelHeight,
            threshold: threshold,
            invert: invert
        )
    }

    /// Encodes a top-down 576×136 8-bit grayscale buffer into a bottom-up 1-bpp BMP (`9,854 B`).
    static func encodeBMP(
        grayscaleTopDown pixels: [UInt8],
        threshold: UInt8 = 128,
        invert: Bool = false
    ) -> Data {
        encodeBMP(
            grayscaleTopDown: pixels,
            width: width,
            height: height,
            threshold: threshold,
            invert: invert
        )
    }

    /// Dimension-generalized bottom-up uncompressed 1-bpp Windows BMP encoder.
    static func encodeBMP(
        grayscaleTopDown pixels: [UInt8],
        width: Int,
        height: Int,
        threshold: UInt8 = 128,
        invert: Bool = false
    ) -> Data {
        let stride = ((width + 31) / 32) * 4
        let byteWidth = (width + 7) / 8
        let pixelBytes = stride * height
        let totalSize = headerSize + pixelBytes
        var buffer = [UInt8](repeating: 0, count: totalSize)

        // BITMAPFILEHEADER (14 bytes)
        buffer[0] = 0x42 // 'B'
        buffer[1] = 0x4D // 'M'
        writeLE(UInt32(totalSize), into: &buffer, at: 2)
        writeLE(UInt32(headerSize), into: &buffer, at: 10)

        // BITMAPINFOHEADER (40 bytes)
        writeLE(UInt32(40), into: &buffer, at: 14)
        writeLE(Int32(width), into: &buffer, at: 18)
        writeLE(Int32(height), into: &buffer, at: 22) // positive = bottom-up rows
        writeLE(UInt16(1), into: &buffer, at: 26) // planes
        writeLE(UInt16(1), into: &buffer, at: 28) // bitCount
        writeLE(UInt32(pixelBytes), into: &buffer, at: 34)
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
            let dstRowOffset = headerSize + bmpRow * stride

            for byteIdx in 0..<byteWidth {
                var byte: UInt8 = 0
                let baseX = srcRowOffset + byteIdx * 8
                for bit in 0..<8 {
                    let x = byteIdx * 8 + bit
                    if x >= width {
                        if !invert { byte |= (0x80 >> bit) }
                        continue
                    }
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

    /// Generates a full `640×200` optical bounds ruler card to measure the exact visible pixel
    /// coordinates inside each JBD013VGA waveguide (outer `640×200` box, dashed `(32, 32)` safe
    /// `576×136` box, and `Y=0..192` / `X=0..608` tick labels).
    static func makeFullPanelRulerPixels() -> [UInt8] {
        let w = panelWidth
        let h = panelHeight
        var buf = [UInt8](repeating: 0, count: w * h)

        func plot(_ x: Int, _ y: Int) {
            guard x >= 0, x < w, y >= 0, y < h else { return }
            buf[y * w + x] = 255
        }

        func hLine(_ x0: Int, _ x1: Int, _ y: Int, dash: Int = 0) {
            for x in x0...x1 {
                if dash <= 0 || ((x / dash) % 2 == 0) { plot(x, y) }
            }
        }

        func vLine(_ x: Int, _ y0: Int, _ y1: Int, dash: Int = 0) {
            for y in y0...y1 {
                if dash <= 0 || ((y / dash) % 2 == 0) { plot(x, y) }
            }
        }

        func drawText(_ text: String, x: Int, y: Int) {
            var cx = x
            for ch in text.uppercased() {
                let rows = G1PixelFont5x7.glyph(for: ch)
                for (ry, bits) in rows.enumerated() {
                    for rx in 0..<5 {
                        if (bits & (1 << (4 - rx))) != 0 {
                            plot(cx + rx, y + ry)
                        }
                    }
                }
                cx += 6
            }
        }

        // Full 640×200 panel outer border
        hLine(0, w - 1, 0)
        hLine(0, w - 1, h - 1)
        vLine(0, 0, h - 1)
        vLine(w - 1, 0, h - 1)

        // Dashed stock safe window (32, 32) -> (607, 167) = 576×136
        hLine(32, 607, 32, dash: 4)
        hLine(32, 607, 167, dash: 4)
        vLine(32, 32, 167, dash: 4)
        vLine(607, 32, 167, dash: 4)

        // Horizontal Y scanline ticks every 16 px (0..192) on both edges
        var y = 0
        while y <= 192 {
            hLine(1, 14, y)
            hLine(w - 15, w - 2, y)
            let labelY = min(y + 1, h - 8)
            let label = String(format: "Y%d", y)
            drawText(label, x: 18, y: labelY)
            drawText(label, x: w - 18 - (label.count * 6), y: labelY)
            y += 16
        }

        // Vertical X ticks along top (y=0) and bottom (y=199)
        for x in [0, 32, 160, 320, 480, 608] {
            vLine(x, 1, 10)
            vLine(x, h - 11, h - 2)
            if x >= 32 && x <= 480 {
                let lbl = "X\(x)"
                drawText(lbl, x: x + 2, y: 12)
                drawText(lbl, x: x + 2, y: h - 18)
            }
        }

        // Center reference cross & title inside safe window
        hLine(290, 350, 100)
        vLine(320, 74, 126)
        drawText("640X200 PANEL RULER", x: 263, y: 54)
        drawText("SAFE WINDOW (32,32) 576X136", x: 239, y: 138)
        drawText("CENTER (320,100)", x: 272, y: 150)

        return buf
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
