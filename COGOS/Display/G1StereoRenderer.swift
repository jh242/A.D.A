import Foundation
import CoreGraphics

/// Optical & geometric calibration parameters for Even Realities G1 stereoscopic rendering.
///
/// Sign convention verified against v1.66 `src/ui/ui_raster_height.c:16-47` (`cal_panel_canvas_coord`):
/// - Positive `disparityPx` (**Near / Pop-Out**, crossed disparity):
///   Left eye shifts **right (`+d` px)**, Right eye shifts **left (`-d` px)**.
/// - Negative `disparityPx` (**Far / Recessed**, uncrossed disparity):
///   Left eye shifts **left (`-|d|` px)**, Right eye shifts **right (`+|d|` px)**.
/// - `flipDepthSign` inverts L/R shifts so optical prism polarity can be A/B-verified live.
struct G1StereoCalibration: Sendable, Equatable {
    var frameMode: G1BMPFrameMode = .fullPanel640x200
    var panelOriginX: Int = G1CanvasRenderer.defaultSafeOriginX
    var panelOriginY: Int = G1CanvasRenderer.defaultSafeOriginY
    var nearDisparityPx: Int = 6
    var farDisparityPx: Int = -3
    var rightVerticalTrimPx: Int = 0
    var stereoScale: Double = 1.0
    var flipDepthSign: Bool = false
    var eyeMask: G1StereoEyeMask = .both
    var safeWindowMarginPx: Int = 8
}

/// Built-in stereoscopic 3D hardware verification scenes for the Protocol & Stereo Lab.
enum G1StereoScene: String, Sendable, Equatable, CaseIterable, Identifiable {
    case calibrationLadder = "1. Eye-ID, Vernier & Depth Ladder"
    case multiPlaneHUD = "2. Multi-Plane Spatial HUD (3 z-Layers)"
    case spatialNavCarpet = "3. 3D Perspective Nav Carpet"
    case wireframePolyhedron = "4. 3D Volumetric Wireframe Cube"

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .calibrationLadder: "Vernier Ladder"
        case .multiPlaneHUD: "Multi-Plane HUD"
        case .spatialNavCarpet: "3D Nav Carpet"
        case .wireframePolyhedron: "3D Wireframe"
        }
    }
}

/// Discrete depth plane for multi-layer spatial HUD composition.
struct G1DepthLayer: Sendable, Equatable {
    let disparityPx: Int
    let luma: [UInt8]
    let occlusionMask: [UInt8]?

    init(disparityPx: Int, luma: [UInt8], occlusionMask: [UInt8]? = nil) {
        self.disparityPx = disparityPx
        self.luma = luma
        self.occlusionMask = occlusionMask
    }
}

/// Synchronized Left (`_L_`) and Right (`_R_`) 576×136 top-down 1-bpp raster pair.
struct G1StereoFramePair: Sendable, Equatable {
    let leftPixels: [UInt8]
    let rightPixels: [UInt8]
    let leftLitPercent: Double
    let rightLitPercent: Double

    init(leftPixels: [UInt8], rightPixels: [UInt8]) {
        self.leftPixels = leftPixels
        self.rightPixels = rightPixels
        self.leftLitPercent = G1CanvasRenderer.litPixelPercent(grayscaleTopDown: leftPixels)
        self.rightLitPercent = G1CanvasRenderer.litPixelPercent(grayscaleTopDown: rightPixels)
    }
}

/// Off-axis parallel-frustum binocular 3D camera rig.
///
/// Parallel optical axes with asymmetric frustum convergence at `convergenceZ` guarantee:
/// - **Zero vertical disparity (`yLeft == yRight`)** for every 3D point (eliminating toe-in keystone strain).
/// - **Zero horizontal disparity (`xLeft == xRight`)** at `z == convergenceZ`.
/// - **Crossed near disparity (`xLeft > xRight`)** for `z < convergenceZ`, and **uncrossed far disparity** for `z > convergenceZ`.
struct G1StereoCameraRig: Sendable, Equatable {
    struct Vec3: Sendable, Equatable {
        var x: Double
        var y: Double
        var z: Double

        func rotatedY(_ degrees: Double) -> Vec3 {
            let r = degrees * .pi / 180.0
            let c = cos(r)
            let s = sin(r)
            return Vec3(x: x * c + z * s, y: y, z: -x * s + z * c)
        }

        func rotatedX(_ degrees: Double) -> Vec3 {
            let r = degrees * .pi / 180.0
            let c = cos(r)
            let s = sin(r)
            return Vec3(x: x, y: y * c - z * s, z: y * s + z * c)
        }

        func translated(dx: Double = 0, dy: Double = 0, dz: Double = 0) -> Vec3 {
            Vec3(x: x + dx, y: y + dy, z: z + dz)
        }
    }

    var focalLengthPx: Double = 360.0
    var eyeHalfSeparation: Double = 0.032 // 64 mm IPD / 2
    var convergenceZ: Double = 2.4
    var nearZ: Double = 0.35
    var flipDepthSign: Bool = false

    func project(_ point: Vec3, arm: G1Arm) -> (x: Int, y: Int)? {
        guard point.z >= nearZ else { return nil }
        let baseEye = arm == .left ? -eyeHalfSeparation : eyeHalfSeparation
        let eyeX = flipDepthSign ? -baseEye : baseEye

        let cx = Double(G1CanvasRenderer.width) * 0.5
        let cy = Double(G1CanvasRenderer.height) * 0.5

        let xProj = cx + focalLengthPx * ((point.x - eyeX) / point.z + (eyeX / convergenceZ))
        let yProj = cy - focalLengthPx * (point.y / point.z)
        return (Int(xProj.rounded()), Int(yProj.rounded()))
    }
}

/// Pure-Swift integer 1-bpp 576×136 pixel canvas with optional per-pixel occlusion mask
/// and crisp 5×7 monospaced bitmap font (zero anti-aliasing halo on micro-LED waveguides).
struct G1PixelCanvas: Sendable, Equatable {
    static let width = G1CanvasRenderer.width
    static let height = G1CanvasRenderer.height

    private(set) var luma: [UInt8]
    private(set) var occlusion: [UInt8]

    init() {
        let count = Self.width * Self.height
        self.luma = [UInt8](repeating: 0, count: count)
        self.occlusion = [UInt8](repeating: 0, count: count)
    }

    func toDepthLayer(disparityPx: Int, includeOcclusion: Bool = true) -> G1DepthLayer {
        G1DepthLayer(
            disparityPx: disparityPx,
            luma: luma,
            occlusionMask: includeOcclusion ? occlusion : nil
        )
    }

    mutating func setPixel(_ x: Int, _ y: Int, lit: Bool = true, occlude: Bool = true) {
        guard x >= 0, x < Self.width, y >= 0, y < Self.height else { return }
        let idx = y * Self.width + x
        luma[idx] = lit ? 255 : 0
        if occlude {
            occlusion[idx] = 255
        }
    }

    mutating func fillRect(x: Int, y: Int, w: Int, h: Int, lit: Bool, occlude: Bool = true) {
        guard w > 0, h > 0 else { return }
        let x0 = max(0, x)
        let y0 = max(0, y)
        let x1 = min(Self.width, x + w)
        let y1 = min(Self.height, y + h)
        guard x0 < x1, y0 < y1 else { return }
        let val: UInt8 = lit ? 255 : 0
        for py in y0..<y1 {
            let row = py * Self.width
            for px in x0..<x1 {
                luma[row + px] = val
                if occlude {
                    occlusion[row + px] = 255
                }
            }
        }
    }

    mutating func strokeRect(x: Int, y: Int, w: Int, h: Int, thickness: Int = 1, lit: Bool = true) {
        guard w > 0, h > 0, thickness > 0 else { return }
        fillRect(x: x, y: y, w: w, h: thickness, lit: lit)
        fillRect(x: x, y: y + h - thickness, w: w, h: thickness, lit: lit)
        fillRect(x: x, y: y, w: thickness, h: h, lit: lit)
        fillRect(x: x + w - thickness, y: y, w: thickness, h: h, lit: lit)
    }

    /// Integer Bresenham line rasterizer.
    mutating func drawLine(
        x0: Int,
        y0: Int,
        x1: Int,
        y1: Int,
        thickness: Int = 1,
        dashPeriod: Int = 0
    ) {
        var cx = x0
        var cy = y0
        let dx = abs(x1 - x0)
        let sx = x0 < x1 ? 1 : -1
        let dy = -abs(y1 - y0)
        let sy = y0 < y1 ? 1 : -1
        var err = dx + dy
        var step = 0
        let half = max(0, (thickness - 1) / 2)

        while true {
            let drawThisStep = dashPeriod <= 0 || ((step / max(1, dashPeriod)) % 2 == 0)
            if drawThisStep {
                if thickness <= 1 {
                    setPixel(cx, cy, lit: true)
                } else {
                    fillRect(x: cx - half, y: cy - half, w: thickness, h: thickness, lit: true)
                }
            }
            if cx == x1 && cy == y1 { break }
            let e2 = 2 * err
            if e2 >= dy {
                err += dy
                cx += sx
            }
            if e2 <= dx {
                err += dx
                cy += sy
            }
            step += 1
        }
    }

    /// Clips a 3D line segment against `rig.nearZ` and projects onto `arm`.
    mutating func drawLine3D(
        _ a: G1StereoCameraRig.Vec3,
        _ b: G1StereoCameraRig.Vec3,
        rig: G1StereoCameraRig,
        arm: G1Arm,
        thickness: Int = 1,
        dashPeriod: Int = 0
    ) {
        var p0 = a
        var p1 = b
        if p0.z < rig.nearZ && p1.z < rig.nearZ { return }
        if p0.z < rig.nearZ {
            let t = (rig.nearZ - p0.z) / (p1.z - p0.z)
            p0 = G1StereoCameraRig.Vec3(
                x: p0.x + t * (p1.x - p0.x),
                y: p0.y + t * (p1.y - p0.y),
                z: rig.nearZ
            )
        } else if p1.z < rig.nearZ {
            let t = (rig.nearZ - p1.z) / (p0.z - p1.z)
            p1 = G1StereoCameraRig.Vec3(
                x: p1.x + t * (p0.x - p1.x),
                y: p1.y + t * (p0.y - p1.y),
                z: rig.nearZ
            )
        }
        guard let s0 = rig.project(p0, arm: arm),
              let s1 = rig.project(p1, arm: arm) else {
            return
        }
        drawLine(x0: s0.x, y0: s0.y, x1: s1.x, y1: s1.y, thickness: thickness, dashPeriod: dashPeriod)
    }

    static func measureTextWidth(_ text: String, scale: Int = 1) -> Int {
        guard !text.isEmpty else { return 0 }
        let s = max(1, scale)
        return text.count * (6 * s) - s
    }

    /// Draws crisp 5×7 uppercase ASCII bitmap text (`scale = 1` → 5×7 px, `scale = 2` → 10×14 px).
    mutating func drawText(
        _ text: String,
        x: Int,
        y: Int,
        scale: Int = 1,
        lit: Bool = true
    ) {
        let s = max(1, scale)
        var cursorX = x
        for ch in text.uppercased() {
            let rows = G1PixelFont5x7.glyph(for: ch)
            for (ry, rowBits) in rows.enumerated() {
                for rx in 0..<5 {
                    if (rowBits & (1 << (4 - rx))) != 0 {
                        fillRect(x: cursorX + rx * s, y: y + ry * s, w: s, h: s, lit: lit)
                    }
                }
            }
            cursorX += 6 * s
        }
    }

    /// Draws a high-contrast badge or floating card with an opaque occlusion apron so foreground
    /// stereo layers cleanly mask background lines behind them.
    mutating func drawBadge(
        _ text: String,
        x: Int,
        y: Int,
        scale: Int = 1,
        inverted: Bool = false,
        padX: Int = 5,
        padY: Int = 4,
        occludeMargin: Int = 2
    ) {
        let s = max(1, scale)
        let textW = Self.measureTextWidth(text, scale: s)
        let textH = 7 * s
        let boxW = textW + padX * 2
        let boxH = textH + padY * 2

        if occludeMargin > 0 {
            fillRect(
                x: x - occludeMargin,
                y: y - occludeMargin,
                w: boxW + occludeMargin * 2,
                h: boxH + occludeMargin * 2,
                lit: false,
                occlude: true
            )
        }

        if inverted {
            fillRect(x: x, y: y, w: boxW, h: boxH, lit: true, occlude: true)
            drawText(text, x: x + padX, y: y + padY, scale: s, lit: false)
        } else {
            fillRect(x: x, y: y, w: boxW, h: boxH, lit: false, occlude: true)
            strokeRect(x: x, y: y, w: boxW, h: boxH, thickness: 1, lit: true)
            drawText(text, x: x + padX, y: y + padY, scale: s, lit: true)
        }
    }
}

// MARK: - Stereoscopic Compositor & Lab Scene Generator

enum G1StereoRenderer {
    private static let rgbColorSpace = CGColorSpaceCreateDeviceRGB()

    /// Composites back-to-front `G1DepthLayer` planes into Left and Right 576×136 buffers
    /// with per-eye horizontal parallax, opaque foreground occlusion, safe window margins,
    /// optional right-eye vertical trim, and eye-isolation masking.
    static func composeLayers(
        _ layers: [G1DepthLayer],
        calibration: G1StereoCalibration = G1StereoCalibration()
    ) -> G1StereoFramePair {
        let w = G1CanvasRenderer.width
        let h = G1CanvasRenderer.height
        var left = [UInt8](repeating: 0, count: w * h)
        var right = [UInt8](repeating: 0, count: w * h)

        for layer in layers {
            guard layer.luma.count == w * h else { continue }
            let signedD = calibration.flipDepthSign ? -layer.disparityPx : layer.disparityPx
            // Per `ui_raster_height.c`: near (+d) shifts Left +d and Right -d.
            blitLayer(layer, shiftX: signedD, shiftY: 0, into: &left)
            blitLayer(layer, shiftX: -signedD, shiftY: calibration.rightVerticalTrimPx, into: &right)
        }

        applyWindowMargin(calibration.safeWindowMarginPx, to: &left)
        applyWindowMargin(calibration.safeWindowMarginPx, to: &right)
        applyEyeMask(calibration.eyeMask, left: &left, right: &right)

        return G1StereoFramePair(leftPixels: left, rightPixels: right)
    }

    /// Generates any of the 4 built-in stereoscopic 3D verification scenes.
    static func renderScene(
        _ scene: G1StereoScene,
        calibration: G1StereoCalibration = G1StereoCalibration(),
        yawDegrees: Double = 28.0,
        pitchDegrees: Double = 16.0
    ) -> G1StereoFramePair {
        switch scene {
        case .calibrationLadder:
            return renderCalibrationLadder(calibration: calibration)
        case .multiPlaneHUD:
            return renderMultiPlaneHUD(calibration: calibration)
        case .spatialNavCarpet:
            return renderSpatialNavCarpet(calibration: calibration)
        case .wireframePolyhedron:
            return renderWireframePolyhedron(
                calibration: calibration,
                yawDegrees: yawDegrees,
                pitchDegrees: pitchDegrees
            )
        }
    }

    /// Renders a Red/Cyan + Green-baseline anaglyph preview `CGImage` (`576×136`) for iPhone UI:
    /// - Both eyes lit (`0 px` baseline overlap): bright waveguide green-white
    /// - Left eye only: warm amber/red
    /// - Right eye only: vivid cyan
    static func makeAnaglyphCGImage(from pair: G1StereoFramePair, threshold: UInt8 = 128) -> CGImage? {
        let w = G1CanvasRenderer.width
        let h = G1CanvasRenderer.height
        let count = w * h
        guard pair.leftPixels.count == count, pair.rightPixels.count == count else { return nil }

        var rgba = [UInt8](repeating: 0, count: count * 4)
        for i in 0..<count {
            let l = pair.leftPixels[i] >= threshold
            let r = pair.rightPixels[i] >= threshold
            let base = i * 4
            if l && r {
                rgba[base] = 150
                rgba[base + 1] = 255
                rgba[base + 2] = 170
                rgba[base + 3] = 255
            } else if l {
                rgba[base] = 255
                rgba[base + 1] = 90
                rgba[base + 2] = 55
                rgba[base + 3] = 255
            } else if r {
                rgba[base] = 45
                rgba[base + 1] = 225
                rgba[base + 2] = 255
                rgba[base + 3] = 255
            } else {
                rgba[base + 3] = 255
            }
        }

        let data = Data(rgba)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: w * 4,
            space: rgbColorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    // MARK: - Scene 1: Eye-ID, Nonius Vernier & 6-Step Depth Ladder

    private static func renderCalibrationLadder(calibration: G1StereoCalibration) -> G1StereoFramePair {
        var baseline = G1PixelCanvas()
        // Zero-disparity stereo window frame (inset by 12 px)
        baseline.strokeRect(x: 12, y: 3, w: 552, h: 130, thickness: 1)
        baseline.drawText("0PX STEREO WINDOW", x: 224, y: 9, scale: 1)

        // Central binocular fusion lock box at (288, 36)
        baseline.strokeRect(x: 278, y: 26, w: 21, h: 21, thickness: 1)
        baseline.setPixel(288, 36, lit: true)

        var layers: [G1DepthLayer] = [baseline.toDepthLayer(disparityPx: 0, includeOcclusion: false)]

        // 6 simultaneous depth rungs across the lower half: -8, -4, 0, +4, +8, +12 px
        let steps = [-8, -4, 0, 4, 8, 12]
        for (idx, d) in steps.enumerated() {
            var rung = G1PixelCanvas()
            let cx = 66 + idx * 88
            let label = d > 0 ? "+\(d)" : "\(d)"
            rung.drawBadge(label, x: cx - 15, y: 74, scale: 1, inverted: d == calibration.nearDisparityPx || d == 4)
            rung.fillRect(x: cx - 18, y: 100, w: 36, h: 4, lit: true)
            rung.drawLine(x0: cx, y0: 96, x1: cx, y1: 112)
            layers.append(rung.toDepthLayer(disparityPx: d))
        }

        // Foreground active slider probe pill at `nearDisparityPx`
        var activeProbe = G1PixelCanvas()
        let nearStr = calibration.nearDisparityPx >= 0 ? "+\(calibration.nearDisparityPx)PX" : "\(calibration.nearDisparityPx)PX"
        activeProbe.drawBadge("NEAR \(nearStr)", x: 244, y: 52, scale: 1, inverted: true)
        layers.append(activeProbe.toDepthLayer(disparityPx: calibration.nearDisparityPx))

        let composed = composeLayers(layers, calibration: calibration)
        var left = composed.leftPixels
        var right = composed.rightPixels

        // Stamp eye-exclusive Eye-ID badges & Nonius vernier half-ticks AFTER shared composition
        // so closing either eye unambiguously proves independent L vs R framebuffer routing.
        var leftOnly = G1PixelCanvas()
        leftOnly.drawBadge("L EYE (SLAVE)", x: 22, y: 12, scale: 1, inverted: true)
        // Left Nonius ticks: top vertical tick + left horizontal tick around (288, 36)
        leftOnly.drawLine(x0: 288, y0: 17, x1: 288, y1: 24)
        leftOnly.drawLine(x0: 266, y0: 36, x1: 276, y1: 36)

        var rightOnly = G1PixelCanvas()
        rightOnly.drawBadge("R EYE (MASTER)", x: 448, y: 12, scale: 1, inverted: true)
        // Right Nonius ticks: bottom vertical tick + right horizontal tick around (288, 36)
        rightOnly.drawLine(x0: 288, y0: 48, x1: 288, y1: 55)
        rightOnly.drawLine(x0: 300, y0: 36, x1: 310, y1: 36)

        overlayDirect(leftOnly, shiftY: 0, into: &left)
        overlayDirect(rightOnly, shiftY: calibration.rightVerticalTrimPx, into: &right)
        applyEyeMask(calibration.eyeMask, left: &left, right: &right)

        return G1StereoFramePair(leftPixels: left, rightPixels: right)
    }

    // MARK: - Scene 2: Multi-Plane Spatial HUD (Far / Mid 0px / Near Pop-Out)

    private static func renderMultiPlaneHUD(calibration: G1StereoCalibration) -> G1StereoFramePair {
        // Layer 0 (Far / Recessed): subtle ambient rail, corner brackets, background horizon grid
        var far = G1PixelCanvas()
        // Corner brackets
        far.drawLine(x0: 24, y0: 8, x1: 44, y1: 8)
        far.drawLine(x0: 24, y0: 8, x1: 24, y1: 24)
        far.drawLine(x0: 551, y0: 8, x1: 531, y1: 8)
        far.drawLine(x0: 551, y0: 8, x1: 551, y1: 24)
        far.drawLine(x0: 24, y0: 127, x1: 44, y1: 127)
        far.drawLine(x0: 24, y0: 127, x1: 24, y1: 111)
        far.drawLine(x0: 551, y0: 127, x1: 531, y1: 127)
        far.drawLine(x0: 551, y0: 127, x1: 551, y1: 111)
        far.drawText("A.D.A SPATIAL DECK  |  FAR \(calibration.farDisparityPx)PX  |  MID 0PX  |  NEAR +\(calibration.nearDisparityPx)PX", x: 54, y: 10, scale: 1)
        far.drawLine(x0: 36, y0: 22, x1: 540, y1: 22, dashPeriod: 4)
        far.drawLine(x0: 36, y0: 96, x1: 540, y1: 96, dashPeriod: 4)

        // Layer 1 (Mid / Focal Baseline 0 px): primary readable transit & calendar rows
        var mid = G1PixelCanvas()
        mid.drawBadge("E", x: 38, y: 32, scale: 2, inverted: true, padX: 5, padY: 3)
        mid.drawText("W 4 ST  UPTOWN", x: 76, y: 33, scale: 1)
        mid.drawText("2 MIN   7 MIN", x: 76, y: 45, scale: 1)

        mid.drawBadge("C", x: 38, y: 62, scale: 2, inverted: false, padX: 5, padY: 3)
        mid.drawText("14 ST   LOCAL", x: 76, y: 63, scale: 1)
        mid.drawText("4 MIN   11 MIN", x: 76, y: 75, scale: 1)

        mid.drawLine(x0: 266, y0: 30, x1: 266, y1: 86)
        mid.drawText("NEXT UP  14:00", x: 284, y: 34, scale: 1)
        mid.drawText("SYSTEMS REVIEW", x: 284, y: 48, scale: 2)
        mid.drawText("CONF RM 4B  T-5M", x: 284, y: 72, scale: 1)

        // Layer 2 (Near / Pop-Out Foreground): floating high-priority action banner with full occlusion mask
        var near = G1PixelCanvas()
        near.drawBadge(">> LEAVE IN 3 MIN  |  NOD TO PIN <<", x: 138, y: 92, scale: 1, inverted: true, padX: 10, padY: 6, occludeMargin: 5)

        return composeLayers(
            [
                far.toDepthLayer(disparityPx: calibration.farDisparityPx, includeOcclusion: false),
                mid.toDepthLayer(disparityPx: 0, includeOcclusion: true),
                near.toDepthLayer(disparityPx: calibration.nearDisparityPx, includeOcclusion: true)
            ],
            calibration: calibration
        )
    }

    // MARK: - Scene 3: 3D Perspective Navigation Carpet (Off-Axis Binocular Frustum)

    private static func renderSpatialNavCarpet(calibration: G1StereoCalibration) -> G1StereoFramePair {
        let rig = G1StereoCameraRig(
            focalLengthPx: 360.0,
            eyeHalfSeparation: 0.034 * max(0.0, calibration.stereoScale),
            convergenceZ: 2.4,
            nearZ: 0.45,
            flipDepthSign: calibration.flipDepthSign
        )

        let leftCanvas = makeNavCarpetEye(arm: .left, rig: rig)
        let rightCanvas = makeNavCarpetEye(arm: .right, rig: rig)

        var left = leftCanvas.luma
        var right = shiftVertical(rightCanvas.luma, dy: calibration.rightVerticalTrimPx)
        applyWindowMargin(calibration.safeWindowMarginPx, to: &left)
        applyWindowMargin(calibration.safeWindowMarginPx, to: &right)
        applyEyeMask(calibration.eyeMask, left: &left, right: &right)
        return G1StereoFramePair(leftPixels: left, rightPixels: right)
    }

    private static func makeNavCarpetEye(arm: G1Arm, rig: G1StereoCameraRig) -> G1PixelCanvas {
        var canvas = G1PixelCanvas()
        let groundY = -0.34
        let laneHalfW = 0.58

        // Receding perspective highway rails from z = 1.15 m (near pop-out) to z = 7.5 m (far horizon)
        let zNear = 1.15
        let zFar = 7.5
        canvas.drawLine3D(
            .init(x: -laneHalfW, y: groundY, z: zNear),
            .init(x: -laneHalfW, y: groundY, z: zFar),
            rig: rig,
            arm: arm,
            thickness: 2
        )
        canvas.drawLine3D(
            .init(x: laneHalfW, y: groundY, z: zNear),
            .init(x: laneHalfW, y: groundY, z: zFar),
            rig: rig,
            arm: arm,
            thickness: 2
        )
        // Center dashed guide line
        canvas.drawLine3D(
            .init(x: 0, y: groundY, z: zNear),
            .init(x: 0, y: groundY, z: zFar),
            rig: rig,
            arm: arm,
            thickness: 1,
            dashPeriod: 5
        )

        // Transverse distance ties at 1.4m, 2.0m, 2.8m, 4.0m, 5.8m
        for z in [1.4, 2.0, 2.8, 4.0, 5.8] {
            canvas.drawLine3D(
                .init(x: -laneHalfW, y: groundY, z: z),
                .init(x: laneHalfW, y: groundY, z: z),
                rig: rig,
                arm: arm,
                thickness: 1
            )
        }

        // Floating 3D extruded right-turn chevron hovering at z = 1.45 m..1.65 m (in front of 2.4 m convergence plane!)
        for z in [1.45, 1.65] {
            let tail = G1StereoCameraRig.Vec3(x: -0.22, y: 0.03, z: z)
            let elbow = G1StereoCameraRig.Vec3(x: 0.14, y: 0.03, z: z)
            let wingTop = G1StereoCameraRig.Vec3(x: 0.02, y: 0.14, z: z)
            let wingBot = G1StereoCameraRig.Vec3(x: 0.02, y: -0.08, z: z)
            canvas.drawLine3D(tail, elbow, rig: rig, arm: arm, thickness: 2)
            canvas.drawLine3D(wingTop, elbow, rig: rig, arm: arm, thickness: 2)
            canvas.drawLine3D(wingBot, elbow, rig: rig, arm: arm, thickness: 2)
        }
        // 3D depth struts connecting front & back faces of the floating turn chevron
        for pt in [
            (-0.22, 0.03),
            (0.14, 0.03),
            (0.02, 0.14),
            (0.02, -0.08)
        ] {
            canvas.drawLine3D(
                .init(x: pt.0, y: pt.1, z: 1.45),
                .init(x: pt.0, y: pt.1, z: 1.65),
                rig: rig,
                arm: arm,
                thickness: 1
            )
        }

        // Zero-disparity HUD banner anchored right at convergence plane (`z = 2.4 m` → identical X on both eyes)
        canvas.drawBadge("60 M  ->  BROADWAY", x: 204, y: 8, scale: 1, inverted: true)
        canvas.drawText("14 MIN ETA  |  1.8 KM", x: 214, y: 124, scale: 1)
        return canvas
    }

    // MARK: - Scene 4: 3D Volumetric Wireframe Cube + Inner Octahedron

    private static func renderWireframePolyhedron(
        calibration: G1StereoCalibration,
        yawDegrees: Double,
        pitchDegrees: Double
    ) -> G1StereoFramePair {
        let rig = G1StereoCameraRig(
            focalLengthPx: 350.0,
            eyeHalfSeparation: 0.036 * max(0.0, calibration.stereoScale),
            convergenceZ: 2.35,
            nearZ: 0.45,
            flipDepthSign: calibration.flipDepthSign
        )

        let leftCanvas = makePolyhedronEye(arm: .left, rig: rig, yaw: yawDegrees, pitch: pitchDegrees)
        let rightCanvas = makePolyhedronEye(arm: .right, rig: rig, yaw: yawDegrees, pitch: pitchDegrees)

        var left = leftCanvas.luma
        var right = shiftVertical(rightCanvas.luma, dy: calibration.rightVerticalTrimPx)
        applyWindowMargin(calibration.safeWindowMarginPx, to: &left)
        applyWindowMargin(calibration.safeWindowMarginPx, to: &right)
        applyEyeMask(calibration.eyeMask, left: &left, right: &right)
        return G1StereoFramePair(leftPixels: left, rightPixels: right)
    }

    private static func makePolyhedronEye(
        arm: G1Arm,
        rig: G1StereoCameraRig,
        yaw: Double,
        pitch: Double
    ) -> G1PixelCanvas {
        var canvas = G1PixelCanvas()
        // Wide rectangular prism proportioned nicely to 576×136 aspect ratio, centered at z = 2.05 m
        let hx = 0.56
        let hy = 0.24
        let hz = 0.42
        let centerZ = 2.05

        let rawVertices: [G1StereoCameraRig.Vec3] = [
            .init(x: -hx, y: -hy, z: -hz),
            .init(x:  hx, y: -hy, z: -hz),
            .init(x:  hx, y:  hy, z: -hz),
            .init(x: -hx, y:  hy, z: -hz),
            .init(x: -hx, y: -hy, z:  hz),
            .init(x:  hx, y: -hy, z:  hz),
            .init(x:  hx, y:  hy, z:  hz),
            .init(x: -hx, y:  hy, z:  hz)
        ]

        let transformed = rawVertices.map {
            $0.rotatedY(yaw).rotatedX(pitch).translated(dz: centerZ)
        }

        let edges: [(Int, Int)] = [
            (0, 1), (1, 2), (2, 3), (3, 0),
            (4, 5), (5, 6), (6, 7), (7, 4),
            (0, 4), (1, 5), (2, 6), (3, 7)
        ]

        for (i, j) in edges {
            let closer = (transformed[i].z + transformed[j].z) * 0.5 < centerZ
            canvas.drawLine3D(
                transformed[i],
                transformed[j],
                rig: rig,
                arm: arm,
                thickness: closer ? 2 : 1
            )
        }

        // Inner octahedron core floating inside the wireframe box
        let octBase: [G1StereoCameraRig.Vec3] = [
            G1StereoCameraRig.Vec3(x: -0.24, y: 0, z: 0),
            G1StereoCameraRig.Vec3(x:  0.24, y: 0, z: 0),
            G1StereoCameraRig.Vec3(x: 0, y: -0.14, z: 0),
            G1StereoCameraRig.Vec3(x: 0, y:  0.14, z: 0),
            G1StereoCameraRig.Vec3(x: 0, y: 0, z: -0.24),
            G1StereoCameraRig.Vec3(x: 0, y: 0, z:  0.24)
        ]
        let octRaw: [G1StereoCameraRig.Vec3] = octBase.map { v in
            v.rotatedY(-yaw * 1.3).rotatedX(pitch * 0.8).translated(dz: centerZ)
        }

        let octEdges: [(Int, Int)] = [
            (3, 0), (3, 1), (3, 4), (3, 5),
            (2, 0), (2, 1), (2, 4), (2, 5),
            (0, 4), (4, 1), (1, 5), (5, 0)
        ]
        for (i, j) in octEdges {
            canvas.drawLine3D(octRaw[i], octRaw[j], rig: rig, arm: arm, thickness: 1)
        }

        // Zero-disparity reference frame markers at convergenceZ
        canvas.drawText("3D VOLUMETRIC LAB", x: 18, y: 10, scale: 1)
        canvas.drawText("YAW \(Int(yaw.rounded()))  PITCH \(Int(pitch.rounded()))", x: 18, y: 120, scale: 1)
        return canvas
    }

    // MARK: - Low-Level Raster Helpers

    private static func blitLayer(
        _ layer: G1DepthLayer,
        shiftX: Int,
        shiftY: Int,
        into dest: inout [UInt8]
    ) {
        let w = G1CanvasRenderer.width
        let h = G1CanvasRenderer.height
        let mask = layer.occlusionMask

        for dstY in 0..<h {
            let srcY = dstY - shiftY
            guard srcY >= 0, srcY < h else { continue }
            let dstRow = dstY * w
            let srcRow = srcY * w

            for dstX in 0..<w {
                let srcX = dstX - shiftX
                guard srcX >= 0, srcX < w else { continue }
                let srcIdx = srcRow + srcX
                let dstIdx = dstRow + dstX

                let isOccluded = (mask?[srcIdx] ?? 0) > 0
                let isLit = layer.luma[srcIdx] >= 128
                if isOccluded {
                    dest[dstIdx] = isLit ? 255 : 0
                } else if isLit {
                    dest[dstIdx] = 255
                }
            }
        }
    }

    private static func overlayDirect(
        _ canvas: G1PixelCanvas,
        shiftY: Int,
        into dest: inout [UInt8]
    ) {
        blitLayer(canvas.toDepthLayer(disparityPx: 0, includeOcclusion: true), shiftX: 0, shiftY: shiftY, into: &dest)
    }

    private static func shiftVertical(_ src: [UInt8], dy: Int) -> [UInt8] {
        guard dy != 0 else { return src }
        let w = G1CanvasRenderer.width
        let h = G1CanvasRenderer.height
        var out = [UInt8](repeating: 0, count: w * h)
        for dstY in 0..<h {
            let srcY = dstY - dy
            guard srcY >= 0, srcY < h else { continue }
            let dstOff = dstY * w
            let srcOff = srcY * w
            for x in 0..<w {
                out[dstOff + x] = src[srcOff + x]
            }
        }
        return out
    }

    private static func applyWindowMargin(_ margin: Int, to buffer: inout [UInt8]) {
        guard margin > 0 else { return }
        let w = G1CanvasRenderer.width
        let h = G1CanvasRenderer.height
        let clamped = min(margin, w / 4)
        for y in 0..<h {
            let row = y * w
            for x in 0..<clamped {
                buffer[row + x] = 0
                buffer[row + (w - 1 - x)] = 0
            }
        }
    }

    private static func applyEyeMask(_ mask: G1StereoEyeMask, left: inout [UInt8], right: inout [UInt8]) {
        switch mask {
        case .both:
            break
        case .leftBlankRight:
            for i in 0..<right.count { right[i] = 0 }
        case .rightBlankLeft:
            for i in 0..<left.count { left[i] = 0 }
        }
    }
}

// MARK: - Compact Crisp 5×7 Monospaced Bitmap Font

enum G1PixelFont5x7 {
    private static let fallbackGlyph: [UInt8] = [0x1F, 0x11, 0x02, 0x04, 0x04, 0x00, 0x04]
    private static let table: [Character: [UInt8]] = [
        "A": [0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        "B": [0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E],
        "C": [0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E],
        "D": [0x1C, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1C],
        "E": [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F],
        "F": [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10],
        "G": [0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F],
        "H": [0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        "I": [0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E],
        "J": [0x07, 0x02, 0x02, 0x02, 0x12, 0x12, 0x0C],
        "K": [0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11],
        "L": [0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F],
        "M": [0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11],
        "N": [0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11],
        "O": [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E],
        "P": [0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10],
        "Q": [0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D],
        "R": [0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11],
        "S": [0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E],
        "T": [0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04],
        "U": [0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E],
        "V": [0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04],
        "W": [0x11, 0x11, 0x11, 0x15, 0x15, 0x1B, 0x11],
        "X": [0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11],
        "Y": [0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04],
        "Z": [0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F],
        "0": [0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E],
        "1": [0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E],
        "2": [0x0E, 0x11, 0x01, 0x06, 0x08, 0x10, 0x1F],
        "3": [0x1F, 0x02, 0x04, 0x06, 0x01, 0x11, 0x0E],
        "4": [0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02],
        "5": [0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E],
        "6": [0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E],
        "7": [0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08],
        "8": [0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E],
        "9": [0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C],
        "+": [0x00, 0x04, 0x04, 0x1F, 0x04, 0x04, 0x00],
        "-": [0x00, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00],
        ":": [0x00, 0x04, 0x04, 0x00, 0x04, 0x04, 0x00],
        ".": [0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x0C],
        ",": [0x00, 0x00, 0x00, 0x00, 0x04, 0x04, 0x08],
        "/": [0x01, 0x02, 0x02, 0x04, 0x08, 0x08, 0x10],
        "|": [0x04, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04],
        "(": [0x06, 0x08, 0x08, 0x08, 0x08, 0x08, 0x06],
        "[": [0x06, 0x08, 0x08, 0x08, 0x08, 0x08, 0x06],
        ")": [0x0C, 0x02, 0x02, 0x02, 0x02, 0x02, 0x0C],
        "]": [0x0C, 0x02, 0x02, 0x02, 0x02, 0x02, 0x0C],
        ">": [0x10, 0x08, 0x04, 0x02, 0x04, 0x08, 0x10],
        "<": [0x01, 0x02, 0x04, 0x08, 0x04, 0x02, 0x01],
        " ": [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
    ]

    static func glyph(for char: Character) -> [UInt8] {
        table[char] ?? fallbackGlyph
    }
}
