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

    func testStereoLayerCompositionAppliesSymmetricHorizontalDisparityAndOcclusion() {
        let w = G1CanvasRenderer.width
        var bg = G1PixelCanvas()
        // Horizontal background line across y = 60
        bg.drawLine(x0: 100, y0: 60, x1: 400, y1: 60)

        var fg = G1PixelCanvas()
        // Opaque dark occluding card at x = 280..<296, y = 55..<65, with single lit center pixel at (288, 60)
        fg.fillRect(x: 280, y: 55, w: 16, h: 10, lit: false, occlude: true)
        fg.setPixel(288, 60, lit: true, occlude: true)

        var cal = G1StereoCalibration()
        cal.safeWindowMarginPx = 0
        cal.flipDepthSign = false

        let pair = G1StereoRenderer.composeLayers(
            [
                bg.toDepthLayer(disparityPx: 0, includeOcclusion: false),
                fg.toDepthLayer(disparityPx: 6, includeOcclusion: true)
            ],
            calibration: cal
        )

        // Near (+6 px) shifts Left +6 (288 -> 294) and Right -6 (288 -> 282).
        XCTAssertEqual(pair.leftPixels[60 * w + 294], 255)
        XCTAssertEqual(pair.rightPixels[60 * w + 282], 255)

        // Occlusion apron clears background line around the shifted foreground card per eye!
        XCTAssertEqual(pair.leftPixels[60 * w + 290], 0)
        XCTAssertEqual(pair.rightPixels[60 * w + 290], 255) // unoccluded in right eye!
        XCTAssertEqual(pair.rightPixels[60 * w + 278], 0)
        XCTAssertEqual(pair.leftPixels[60 * w + 278], 255) // unoccluded in left eye!
    }

    func testOffAxisCameraRigPreservesZeroVerticalDisparityAndExactConvergence() {
        let rig = G1StereoCameraRig(
            focalLengthPx: 360.0,
            eyeHalfSeparation: 0.032,
            convergenceZ: 2.4,
            nearZ: 0.35
        )

        // Point on convergence plane has zero horizontal & zero vertical disparity.
        let onScreen = G1StereoCameraRig.Vec3(x: 0.3, y: 0.12, z: 2.4)
        let l0 = rig.project(onScreen, arm: .left)!
        let r0 = rig.project(onScreen, arm: .right)!
        XCTAssertEqual(l0.x, r0.x)
        XCTAssertEqual(l0.y, r0.y)

        // Closer point (z < convergenceZ) has crossed disparity (xLeft > xRight) and exact yLeft == yRight.
        let nearPt = G1StereoCameraRig.Vec3(x: -0.2, y: 0.15, z: 1.4)
        let lNear = rig.project(nearPt, arm: .left)!
        let rNear = rig.project(nearPt, arm: .right)!
        XCTAssertGreaterThan(lNear.x, rNear.x)
        XCTAssertEqual(lNear.y, rNear.y)

        // Farther point (z > convergenceZ) has uncrossed disparity (xLeft < xRight) and exact yLeft == yRight.
        let farPt = G1StereoCameraRig.Vec3(x: 0.25, y: -0.1, z: 5.0)
        let lFar = rig.project(farPt, arm: .left)!
        let rFar = rig.project(farPt, arm: .right)!
        XCTAssertLessThan(lFar.x, rFar.x)
        XCTAssertEqual(lFar.y, rFar.y)
    }

    func testAllBuiltInStereoScenesProduceDistinctPerEyeCRCsWithinAntiBloomBudget() {
        let cal = G1StereoCalibration()
        for scene in G1StereoScene.allCases {
            let pair = G1StereoRenderer.renderScene(scene, calibration: cal)
            XCTAssertNotEqual(pair.leftPixels, pair.rightPixels, "Scene \(scene) must produce distinct per-eye rasters")
            XCTAssertGreaterThan(pair.leftLitPercent, 0.5)
            XCTAssertGreaterThan(pair.rightLitPercent, 0.5)
            XCTAssertLessThan(pair.leftLitPercent, 20.0, "Scene \(scene) left eye exceeded 20% anti-bloom budget")
            XCTAssertLessThan(pair.rightLitPercent, 20.0, "Scene \(scene) right eye exceeded 20% anti-bloom budget")

            let leftBMP = G1CanvasRenderer.encodeBMP(grayscaleTopDown: pair.leftPixels)
            let rightBMP = G1CanvasRenderer.encodeBMP(grayscaleTopDown: pair.rightPixels)
            let leftSeq = G1PacketCodec.bmpUploadSequence(bmpData: leftBMP, maxWriteLength: 182)
            let rightSeq = G1PacketCodec.bmpUploadSequence(bmpData: rightBMP, maxWriteLength: 182)
            XCTAssertNotEqual(leftSeq.crc32, rightSeq.crc32)
            XCTAssertNotNil(G1StereoRenderer.makeAnaglyphCGImage(from: pair))
        }
    }

    func testEncodePanelBMPEmbeds576x136AtSafe31x56Inside640x200() {
        var logical = [UInt8](repeating: 0, count: G1CanvasRenderer.width * G1CanvasRenderer.height)
        // Light the top-left pixel (0, 0) of the 576×136 logical canvas.
        logical[0] = 255

        let bmp = G1CanvasRenderer.encodePanelBMP(from576x136: logical)
        XCTAssertEqual(bmp.count, 16_062)

        let fileSize = bmp.subdata(in: 2..<6).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
        let offBits = bmp.subdata(in: 10..<14).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
        let width = bmp.subdata(in: 18..<22).withUnsafeBytes { $0.load(as: Int32.self).littleEndian }
        let height = bmp.subdata(in: 22..<26).withUnsafeBytes { $0.load(as: Int32.self).littleEndian }
        let imageSize = bmp.subdata(in: 34..<38).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }

        XCTAssertEqual(fileSize, 16_062)
        XCTAssertEqual(offBits, 62)
        XCTAssertEqual(width, 640)
        XCTAssertEqual(height, 200)
        XCTAssertEqual(imageSize, 16_000)

        let pixelBytes = bmp.subdata(in: 62..<bmp.count)
        // Top row y=0 (BMP row 199) must stay completely dark (0xFF).
        let bmpRowTop = (200 - 1 - 0) * 80
        XCTAssertTrue(pixelBytes[bmpRowTop..<(bmpRowTop + 80)].allSatisfy { $0 == 0xFF })

        // Logical (0, 0) lands at panel (31, 56): BMP row = 199 - 56 = 143, byte = 31 / 8 = 3, bit = 7 (0xFE).
        let bmpRow56 = (200 - 1 - 56) * 80
        XCTAssertEqual(pixelBytes[bmpRow56 + 0], 0xFF) // left margin dark
        XCTAssertEqual(pixelBytes[bmpRow56 + 2], 0xFF) // bytes 0..2 dark
        XCTAssertEqual(pixelBytes[bmpRow56 + 3], 0xFE) // LSB cleared (x=31 lit)
    }

    func testFullPanelRulerEncodesCleanlyWithinAntiBloomBudget() {
        let pixels = G1CanvasRenderer.makeFullPanelRulerPixels()
        XCTAssertEqual(pixels.count, 640 * 200)

        let litPct = G1CanvasRenderer.litPixelPercent(grayscaleTopDown: pixels)
        XCTAssertGreaterThan(litPct, 1.0)
        XCTAssertLessThan(litPct, 20.0)

        let bmp = G1CanvasRenderer.encodeBMP(
            grayscaleTopDown: pixels,
            width: G1CanvasRenderer.panelWidth,
            height: G1CanvasRenderer.panelHeight
        )
        XCTAssertEqual(bmp.count, 16_062)

        let seq = G1PacketCodec.bmpUploadSequence(bmpData: bmp, maxWriteLength: 182)
        XCTAssertLessThan(seq.chunks.count, 255)
        XCTAssertNotNil(
            G1CanvasRenderer.makeMonochromeCGImage(grayscaleTopDown: pixels, width: 640, height: 200)
        )
    }
}
