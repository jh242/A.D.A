import XCTest
@testable import COGOS

final class G1CanvasRendererTests: XCTestCase {
    func testBMPHeaderMatches576x136OneBitFormat() {
        let black = [UInt8](repeating: 0, count: G1CanvasRenderer.width * G1CanvasRenderer.height)
        let bmp = G1CanvasRenderer.encodeBMP(grayscaleTopDown: black)

        XCTAssertEqual(bmp.count, 9854)
        XCTAssertEqual(bmp[0], 0x42) // 'B'
        XCTAssertEqual(bmp[1], 0x4D) // 'M'

        let fileSize = bmp.subdata(in: 2..<6).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
        let offBits = bmp.subdata(in: 10..<14).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
        let biSize = bmp.subdata(in: 14..<18).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
        let width = bmp.subdata(in: 18..<22).withUnsafeBytes { $0.load(as: Int32.self).littleEndian }
        let height = bmp.subdata(in: 22..<26).withUnsafeBytes { $0.load(as: Int32.self).littleEndian }
        let bitCount = bmp.subdata(in: 28..<30).withUnsafeBytes { $0.load(as: UInt16.self).littleEndian }
        let imageSize = bmp.subdata(in: 34..<38).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }

        XCTAssertEqual(fileSize, 9854)
        XCTAssertEqual(offBits, 62)
        XCTAssertEqual(biSize, 40)
        XCTAssertEqual(width, 576)
        XCTAssertEqual(height, 136)
        XCTAssertEqual(bitCount, 1)
        XCTAssertEqual(imageSize, 9792)
    }

    func testPolarityAndInvertFlag() {
        let count = G1CanvasRenderer.width * G1CanvasRenderer.height
        let allWhite = [UInt8](repeating: 255, count: count)
        let allBlack = [UInt8](repeating: 0, count: count)

        // Default polarity matches `demo_image.c` `~buf[i]`: bright = bit 0, dark = bit 1.
        let whiteBMP = G1CanvasRenderer.encodeBMP(grayscaleTopDown: allWhite, invert: false)
        let blackBMP = G1CanvasRenderer.encodeBMP(grayscaleTopDown: allBlack, invert: false)
        XCTAssertTrue(whiteBMP.subdata(in: 62..<whiteBMP.count).allSatisfy { $0 == 0x00 })
        XCTAssertTrue(blackBMP.subdata(in: 62..<blackBMP.count).allSatisfy { $0 == 0xFF })

        // Inverted flips every pixel byte.
        let whiteInv = G1CanvasRenderer.encodeBMP(grayscaleTopDown: allWhite, invert: true)
        let blackInv = G1CanvasRenderer.encodeBMP(grayscaleTopDown: allBlack, invert: true)
        XCTAssertTrue(whiteInv.subdata(in: 62..<whiteInv.count).allSatisfy { $0 == 0xFF })
        XCTAssertTrue(blackInv.subdata(in: 62..<blackInv.count).allSatisfy { $0 == 0x00 })
    }

    func testRowsAreStoredBottomUp() {
        var pixels = [UInt8](repeating: 0, count: G1CanvasRenderer.width * G1CanvasRenderer.height)
        // Light the top-left 8 pixels (y = 0, x = 0..<8).
        for x in 0..<8 {
            pixels[x] = 255
        }
        let bmp = G1CanvasRenderer.encodeBMP(grayscaleTopDown: pixels, invert: false)
        let pixelBytes = bmp.subdata(in: 62..<bmp.count)

        // BMP row 0 (bottom of image) should stay dark (0xFF).
        XCTAssertEqual(pixelBytes[0], 0xFF)
        // BMP row 135 (top of image) byte 0 should be lit (0x00).
        let topRowStart = (G1CanvasRenderer.height - 1) * G1CanvasRenderer.rowBytes
        XCTAssertEqual(pixelBytes[topRowStart], 0x00)
    }
}
