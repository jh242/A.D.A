import Foundation
import CoreGraphics
import Observation
import SwiftUI
import UIKit

/// Unified controller for all four stock v1.66 display surfaces:
/// 1. Custom 1-bpp BMP (`0x15` / `0x20` / `0x16`)
/// 2. Hybrid Navigation Card (`0x0A`)
/// 3. Tap-Paged Text (`0x4E` `0x31` → `0x51`)
/// 4. Live Word-by-Word Streaming Text (`0x52` + active-only `0x53` keepalive)
@MainActor
@Observable
final class G1DisplayController {
    enum ActiveSurface: Equatable, Sendable {
        case idle
        case customBMP
        case stereoBMP(scene: String)
        case hybridCard
        case pagedText(page: Int, total: Int)
        case liveStream

        var label: String {
            switch self {
            case .idle: "Idle"
            case .customBMP: "Custom BMP (0x15)"
            case .stereoBMP(let scene): "Stereo 3D (\(scene))"
            case .hybridCard: "Hybrid Card (0x0A)"
            case .pagedText(let page, let total): "Paged Text (\(page)/\(total))"
            case .liveStream: "Live Stream (0x52)"
            }
        }
    }

    @ObservationIgnored private let session: G1DeviceSession

    private(set) var activeSurface: ActiveSurface = .idle
    private(set) var isBusy = false
    private(set) var lastPreviewImage: CGImage?
    private(set) var lastPreviewLitPercent: Double?
    private(set) var lastStereoAnaglyphImage: CGImage?
    private(set) var lastStereoLeftImage: CGImage?
    private(set) var lastStereoRightImage: CGImage?
    private(set) var lastStereoReport: G1StereoUploadReport?
    private(set) var lastStereoLitSummary: String?
    private(set) var lastTransferDurationMs: Int?
    private(set) var lastStatusMessage: String?

    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var autoDismissTask: Task<Void, Never>?
    @ObservationIgnored private var pagedTexts: [String] = []
    @ObservationIgnored private var currentPageIndex = 0
    @ObservationIgnored private var suppressCloseUntil: Date = .distantPast

    init(session: G1DeviceSession) {
        self.session = session
        let stream = session.eventStream()
        eventTask = Task { [weak self] in
            for await event in stream {
                self?.handleEvent(event)
            }
        }
    }

    deinit {
        eventTask?.cancel()
        streamTask?.cancel()
        autoDismissTask?.cancel()
    }

    // MARK: - 1. Custom 1-bpp BMP (`0x15` / `0x20` / `0x16`)

    @discardableResult
    func showCustomView<V: View>(
        _ view: V,
        invert: Bool = false,
        frameMode: G1BMPFrameMode = .fullPanel640x200,
        originX: Int = G1CanvasRenderer.defaultSafeOriginX,
        originY: Int = G1CanvasRenderer.defaultSafeOriginY,
        interChunkDelayMs: UInt64 = 14,
        postFinishDelayMs: UInt64 = 250,
        autoDismissAfter: Duration? = nil
    ) async -> Bool {
        cancelActiveTasks()
        guard let cgImage = G1CanvasRenderer.snapshotView(view) else {
            lastStatusMessage = "Failed to render SwiftUI view"
            return false
        }
        let gray = G1CanvasRenderer.extractGrayscale(from: cgImage)
        lastPreviewLitPercent = G1CanvasRenderer.litPixelPercent(grayscaleTopDown: gray)
        if frameMode == .fullPanel640x200 {
            let embedded = G1CanvasRenderer.embedInPanelFrame(gray, originX: originX, originY: originY)
            lastPreviewImage = G1CanvasRenderer.makeMonochromeCGImage(
                grayscaleTopDown: embedded,
                width: G1CanvasRenderer.panelWidth,
                height: G1CanvasRenderer.panelHeight
            ) ?? cgImage
        } else {
            lastPreviewImage = G1CanvasRenderer.makeMonochromeCGImage(grayscaleTopDown: gray) ?? cgImage
        }

        guard session.connectionState.isConnected else {
            lastStatusMessage = "Rendered preview (not connected)"
            return false
        }

        isBusy = true
        defer { isBusy = false }

        var bgTask: UIBackgroundTaskIdentifier = .invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "G1BMPUpload") {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
                bgTask = .invalid
            }
        }
        defer {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
            }
        }

        let maxWriteLen = session.transport.maxWriteLength(for: .both)
        let tEncode = Date()

        // Encode 1-bpp BMP and compute CRC-32 off the main thread.
        let seq = await Task.detached(priority: .userInitiated) {
            let bmp: Data
            if frameMode == .fullPanel640x200 {
                bmp = G1CanvasRenderer.encodePanelBMP(
                    from576x136: gray,
                    originX: originX,
                    originY: originY,
                    invert: invert
                )
            } else {
                bmp = G1CanvasRenderer.encodeBMP(grayscaleTopDown: gray, invert: invert)
            }
            return G1PacketCodec.bmpUploadSequence(bmpData: bmp, maxWriteLength: maxWriteLen)
        }.value
        let encodeMs = Int(Date().timeIntervalSince(tEncode) * 1000)

        suppressCloseEvents(for: 0.4)
        let report = await session.commandQueue.sendStereoBMP(
            left: seq,
            right: seq,
            strategy: .parallel,
            interChunkDelayMs: interChunkDelayMs,
            postFinishDelayMs: postFinishDelayMs,
            encodeMs: encodeMs
        )
        lastTransferDurationMs = report.durationMs
        session.logStore.recordBenchmark(
            G1BenchmarkSample(
                timestamp: Date(),
                operation: frameMode == .fullPanel640x200 ? "2D BMP 640×200" : "2D BMP 576×136",
                strategy: "\(report.strategy.rawValue) (\(interChunkDelayMs)/\(postFinishDelayMs)ms)",
                totalMs: report.durationMs,
                encodeMs: report.encodeMs,
                streamMs: report.streamMs,
                finishAckMs: report.finishAckMs,
                showAckMs: report.showAckMs,
                bytesTransferred: report.bytesTransferred,
                succeeded: report.succeeded,
                detail: String(format: "%d pkts @ %dB · CRC %08X", seq.chunks.count, maxWriteLen, seq.crc32)
            )
        )

        if report.succeeded {
            activeSurface = .customBMP
            lastStatusMessage = "BMP sent: \(report.summary)"
            scheduleAutoDismiss(after: autoDismissAfter)
        } else {
            lastStatusMessage = "BMP failed: \(report.summary)"
        }
        return report.succeeded
    }

    /// Sends the full `640×200` optical X/Y pixel ruler card to measure visible waveguide bounds.
    @discardableResult
    func showFullPanelRuler(
        invert: Bool = false,
        interChunkDelayMs: UInt64 = 14,
        postFinishDelayMs: UInt64 = 250
    ) async -> Bool {
        cancelActiveTasks()
        let pixels = G1CanvasRenderer.makeFullPanelRulerPixels()
        lastPreviewLitPercent = G1CanvasRenderer.litPixelPercent(grayscaleTopDown: pixels)
        lastPreviewImage = G1CanvasRenderer.makeMonochromeCGImage(
            grayscaleTopDown: pixels,
            width: G1CanvasRenderer.panelWidth,
            height: G1CanvasRenderer.panelHeight
        )

        guard session.connectionState.isConnected else {
            lastStatusMessage = "Rendered 640×200 ruler preview (not connected)"
            return false
        }

        isBusy = true
        defer { isBusy = false }

        let maxWriteLen = session.transport.maxWriteLength(for: .both)
        let tEncode = Date()
        let seq = await Task.detached(priority: .userInitiated) {
            let bmp = G1CanvasRenderer.encodeBMP(
                grayscaleTopDown: pixels,
                width: G1CanvasRenderer.panelWidth,
                height: G1CanvasRenderer.panelHeight,
                invert: invert
            )
            return G1PacketCodec.bmpUploadSequence(bmpData: bmp, maxWriteLength: maxWriteLen)
        }.value
        let encodeMs = Int(Date().timeIntervalSince(tEncode) * 1000)

        suppressCloseEvents(for: 0.4)
        let report = await session.commandQueue.sendStereoBMP(
            left: seq,
            right: seq,
            strategy: .parallel,
            interChunkDelayMs: interChunkDelayMs,
            postFinishDelayMs: postFinishDelayMs,
            encodeMs: encodeMs
        )
        lastTransferDurationMs = report.durationMs
        session.logStore.recordBenchmark(
            G1BenchmarkSample(
                timestamp: Date(),
                operation: "640×200 X/Y Ruler",
                strategy: "\(report.strategy.rawValue) (\(interChunkDelayMs)/\(postFinishDelayMs)ms)",
                totalMs: report.durationMs,
                encodeMs: report.encodeMs,
                streamMs: report.streamMs,
                finishAckMs: report.finishAckMs,
                showAckMs: report.showAckMs,
                bytesTransferred: report.bytesTransferred,
                succeeded: report.succeeded,
                detail: String(format: "%d pkts @ %dB · CRC %08X", seq.chunks.count, maxWriteLen, seq.crc32)
            )
        )

        if report.succeeded {
            activeSurface = .customBMP
            lastStatusMessage = "Ruler sent: \(report.summary)"
        } else {
            lastStatusMessage = "Ruler failed: \(report.summary)"
        }
        return report.succeeded
    }

    /// Gate 0 Two-Speed Experiment: fires an instant `<60 ms` `0x4E` text toast and immediately
    /// uploads a `0x15` 1-bpp BMP behind it so hardware testing can verify whether `0x4E` stays
    /// cleanly visible until `0x16` flips the panel.
    @discardableResult
    func showPreToastThenCustomView<V: View>(
        toast: String,
        view: V,
        invert: Bool = false,
        frameMode: G1BMPFrameMode = .fullPanel640x200,
        originX: Int = G1CanvasRenderer.defaultSafeOriginX,
        originY: Int = G1CanvasRenderer.defaultSafeOriginY,
        interChunkDelayMs: UInt64 = 14,
        postFinishDelayMs: UInt64 = 250
    ) async -> Bool {
        cancelActiveTasks()
        guard session.connectionState.isConnected else {
            lastStatusMessage = "Not connected"
            return false
        }
        let maxWriteLen = session.transport.maxWriteLength(for: .both)
        let toastPackets = G1PacketCodec.textSetPackets(
            text: toast,
            seq: session.nextSeq(),
            status: .fullWidth,
            maxWriteLength: maxWriteLen
        )
        for pkt in toastPackets {
            _ = await session.commandQueue.send(pkt, to: .both, waitForAck: false)
        }
        return await showCustomView(
            view,
            invert: invert,
            frameMode: frameMode,
            originX: originX,
            originY: originY,
            interChunkDelayMs: interChunkDelayMs,
            postFinishDelayMs: postFinishDelayMs
        )
    }

    // MARK: - 1B. Stereoscopic Per-Eye 3D (`0x15` / `0x20` / `0x16` L != R)

    /// Renders a `G1StereoScene` into Left & Right 1-bpp previews (works offline and live).
    @discardableResult
    func previewStereoScene(
        _ scene: G1StereoScene,
        calibration: G1StereoCalibration,
        yawDegrees: Double = 28.0,
        pitchDegrees: Double = 16.0
    ) -> G1StereoFramePair {
        let pair = G1StereoRenderer.renderScene(
            scene,
            calibration: calibration,
            yawDegrees: yawDegrees,
            pitchDegrees: pitchDegrees
        )
        updateStereoPreviewImages(from: pair)
        return pair
    }

    @discardableResult
    func sendStereoScene(
        _ scene: G1StereoScene,
        calibration: G1StereoCalibration,
        yawDegrees: Double = 28.0,
        pitchDegrees: Double = 16.0,
        strategy: G1StereoUploadStrategy = .parallel,
        interChunkDelayMs: UInt64 = 14,
        postFinishDelayMs: UInt64 = 250,
        invert: Bool = false
    ) async -> Bool {
        cancelActiveTasks()
        let pair = previewStereoScene(
            scene,
            calibration: calibration,
            yawDegrees: yawDegrees,
            pitchDegrees: pitchDegrees
        )

        guard session.connectionState.isConnected else {
            lastStatusMessage = "Rendered stereo preview (connect G1 to transmit)"
            return false
        }

        isBusy = true
        defer { isBusy = false }

        var bgTask: UIBackgroundTaskIdentifier = .invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "G1StereoBMPUpload") {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
                bgTask = .invalid
            }
        }
        defer {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
            }
        }

        let leftMaxWrite = session.transport.maxWriteLength(for: .left)
        let rightMaxWrite = session.transport.maxWriteLength(for: .right)
        let frameMode = calibration.frameMode
        let originX = calibration.panelOriginX
        let originY = calibration.panelOriginY
        let tEncode = Date()

        let (leftSeq, rightSeq) = await Task.detached(priority: .userInitiated) {
            let leftBMP: Data
            let rightBMP: Data
            if frameMode == .fullPanel640x200 {
                leftBMP = G1CanvasRenderer.encodePanelBMP(
                    from576x136: pair.leftPixels,
                    originX: originX,
                    originY: originY,
                    invert: invert
                )
                rightBMP = G1CanvasRenderer.encodePanelBMP(
                    from576x136: pair.rightPixels,
                    originX: originX,
                    originY: originY,
                    invert: invert
                )
            } else {
                leftBMP = G1CanvasRenderer.encodeBMP(grayscaleTopDown: pair.leftPixels, invert: invert)
                rightBMP = G1CanvasRenderer.encodeBMP(grayscaleTopDown: pair.rightPixels, invert: invert)
            }
            return (
                G1PacketCodec.bmpUploadSequence(bmpData: leftBMP, maxWriteLength: leftMaxWrite),
                G1PacketCodec.bmpUploadSequence(bmpData: rightBMP, maxWriteLength: rightMaxWrite)
            )
        }.value
        let encodeMs = Int(Date().timeIntervalSince(tEncode) * 1000)

        suppressCloseEvents(for: 0.4)
        let report = await session.commandQueue.sendStereoBMP(
            left: leftSeq,
            right: rightSeq,
            strategy: strategy,
            interChunkDelayMs: interChunkDelayMs,
            postFinishDelayMs: postFinishDelayMs,
            encodeMs: encodeMs
        )
        lastStereoReport = report
        lastTransferDurationMs = report.durationMs
        session.logStore.recordBenchmark(
            G1BenchmarkSample(
                timestamp: Date(),
                operation: "Stereo: \(scene.shortName)",
                strategy: "\(strategy.rawValue) (\(interChunkDelayMs)/\(postFinishDelayMs)ms)",
                totalMs: report.durationMs,
                encodeMs: report.encodeMs,
                streamMs: report.streamMs,
                finishAckMs: report.finishAckMs,
                showAckMs: report.showAckMs,
                bytesTransferred: report.bytesTransferred,
                succeeded: report.succeeded,
                detail: String(
                    format: "%@ · L:%@ R:%@",
                    frameMode == .fullPanel640x200 ? "640×200(\(originX),\(originY))" : "576×136",
                    report.leftSucceeded.map { $0 ? String(format: "%08X", report.leftCRC32) : "ERR" } ?? "SKIP",
                    report.rightSucceeded.map { $0 ? String(format: "%08X", report.rightCRC32) : "ERR" } ?? "SKIP"
                )
            )
        )

        if report.succeeded {
            activeSurface = .stereoBMP(scene: scene.shortName)
            lastStatusMessage = "Stereo \(scene.shortName): \(report.summary)"
        } else {
            lastStatusMessage = "Stereo failed: \(report.summary)"
        }
        return report.succeeded
    }

    private func updateStereoPreviewImages(from pair: G1StereoFramePair) {
        lastStereoAnaglyphImage = G1StereoRenderer.makeAnaglyphCGImage(from: pair)
        lastStereoLeftImage = G1CanvasRenderer.makeMonochromeCGImage(grayscaleTopDown: pair.leftPixels)
        lastStereoRightImage = G1CanvasRenderer.makeMonochromeCGImage(grayscaleTopDown: pair.rightPixels)
        lastStereoLitSummary = String(
            format: "L: %.1f%% lit · R: %.1f%% lit",
            pair.leftLitPercent,
            pair.rightLitPercent
        )
    }

    // MARK: - 2. Hybrid Navigation Card (`0x0A`)

    @discardableResult
    func showHybridCard(
        direction: UInt8 = 0x03,
        x: UInt16 = 200,
        y: UInt16 = 18,
        eta: String = "14 min",
        distance: String = "1.8 km",
        road: String = "Broadway",
        turnDistance: String = "60 m",
        speed: String = ""
    ) async -> Bool {
        cancelActiveTasks()
        guard session.connectionState.isConnected else {
            lastStatusMessage = "Not connected"
            return false
        }

        isBusy = true
        defer { isBusy = false }

        suppressCloseEvents(for: 0.4)
        let start = Date()
        let initPkt = G1PacketCodec.navigationInit(seq: session.nextSeq())
        let cardPkt = G1PacketCodec.navigationCardText(
            seq: session.nextSeq(),
            direction: direction,
            x: x,
            y: y,
            eta: eta,
            distance: distance,
            road: road,
            turnDistance: turnDistance,
            speed: speed
        )

        _ = await session.commandQueue.send(initPkt, to: .both, waitForAck: true)
        let ok = await session.commandQueue.send(cardPkt, to: .both, waitForAck: false)
        let elapsed = Int(Date().timeIntervalSince(start) * 1000)
        lastTransferDurationMs = elapsed
        session.logStore.recordBenchmark(
            G1BenchmarkSample(
                timestamp: Date(),
                operation: "Hybrid Card (0x0A)",
                strategy: "Both (L→R)",
                totalMs: elapsed,
                encodeMs: nil,
                streamMs: nil,
                finishAckMs: nil,
                showAckMs: nil,
                bytesTransferred: (initPkt.count + cardPkt.count) * 2,
                succeeded: ok,
                detail: "x=\(x) y=\(y) dir=\(direction)"
            )
        )
        activeSurface = .hybridCard
        lastStatusMessage = ok ? "Hybrid card sent (\(elapsed) ms)" : "Hybrid card failed"
        return ok
    }

    // MARK: - 3. Tap-Paged Text (`0x4E`: `0x31` open → `0x51` pin)

    @discardableResult
    func showPagedText(_ pages: [String]) async -> Bool {
        cancelActiveTasks()
        guard !pages.isEmpty else { return false }
        pagedTexts = pages
        currentPageIndex = 0

        guard session.connectionState.isConnected else {
            lastStatusMessage = "Not connected"
            return false
        }

        isBusy = true
        defer { isBusy = false }

        suppressCloseEvents(for: 0.4)
        let start = Date()
        // Open with 0x31 (type 7), then pin with 0x51 (type 9: no auto-dismiss, forwards F5 01 taps).
        await sendTextPage(index: 0, status: .openTapSurface)
        try? await Task.sleep(for: .milliseconds(80))
        await sendTextPage(index: 0, status: .pinTapSurface)
        let elapsed = Int(Date().timeIntervalSince(start) * 1000)
        lastTransferDurationMs = elapsed
        session.logStore.recordBenchmark(
            G1BenchmarkSample(
                timestamp: Date(),
                operation: "Paged Text (0x4E)",
                strategy: "0x31 → 0x51",
                totalMs: elapsed,
                encodeMs: nil,
                streamMs: nil,
                finishAckMs: nil,
                showAckMs: nil,
                bytesTransferred: nil,
                succeeded: true,
                detail: "\(pages.count) pages pinned"
            )
        )

        activeSurface = .pagedText(page: 1, total: pages.count)
        lastStatusMessage = "Paged text pinned (\(elapsed) ms) — single tap L/R to scroll"
        return true
    }

    // MARK: - 4. Live Word-by-Word Streaming (`0x52` + active-only `0x53`)

    @discardableResult
    func showLiveStreamSample(_ text: String) async -> Bool {
        cancelActiveTasks()
        guard session.connectionState.isConnected else {
            lastStatusMessage = "Not connected"
            return false
        }

        suppressCloseEvents(for: 0.4)
        activeSurface = .liveStream
        lastStatusMessage = "Streaming text via 0x52…"

        streamTask = Task { [weak self] in
            guard let self else { return }
            _ = await self.session.commandQueue.send(G1PacketCodec.liveStreamInit(), to: .both, waitForAck: false)
            try? await Task.sleep(for: .milliseconds(100))

            let keepaliveTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled, let self else { break }
                    let ka = G1PacketCodec.liveStreamKeepalive(seq: self.session.nextSeq())
                    _ = await self.session.commandQueue.send(ka, to: .both, waitForAck: false)
                }
            }
            defer { keepaliveTask.cancel() }

            let words = text.split(separator: " ").map(String.init)
            var displayed: [String] = []
            for word in words {
                if Task.isCancelled { break }
                displayed.append(word)
                let wrapped = Self.wrapTail(displayed.joined(separator: " "), width: 42, maxLines: 3)
                let marker = G1PacketCodec.liveStreamText(seq: self.session.nextSeq(), line: 1, text: "")
                let body = G1PacketCodec.liveStreamText(seq: self.session.nextSeq(), line: 2, text: wrapped)
                _ = await self.session.commandQueue.send(marker, to: .both, waitForAck: false)
                _ = await self.session.commandQueue.send(body, to: .both, waitForAck: false)
                try? await Task.sleep(for: .milliseconds(220))
            }

            if !Task.isCancelled {
                self.lastStatusMessage = "Live stream complete"
            }
        }
        return true
    }

    // MARK: - Clear (`0x18`)

    func clear() async {
        cancelActiveTasks()
        let wasHybrid = activeSurface == .hybridCard
        let wasStream = activeSurface == .liveStream

        suppressCloseEvents(for: 0.4)
        if session.connectionState.isConnected {
            if wasHybrid {
                _ = await session.commandQueue.send(
                    G1PacketCodec.navigationEnd(seq: session.nextSeq()),
                    to: .both,
                    waitForAck: false
                )
            }
            if wasStream {
                _ = await session.commandQueue.send(
                    G1PacketCodec.liveStreamStop(seq: session.nextSeq()),
                    to: .both,
                    waitForAck: false
                )
            }
            await session.exitDisplay()
            // Restore auto-brightness if enabled, since task 0x10 forces auto=0.
            if session.autoBrightness {
                await session.pushBrightness(level: 0, auto: true)
            }
        }
        activeSurface = .idle
        pagedTexts = []
        currentPageIndex = 0
        lastStatusMessage = "Cleared"
    }

    // MARK: - Private

    private func sendTextPage(index: Int, status: G1TextScreenStatus) async {
        guard pagedTexts.indices.contains(index) else { return }
        let maxWriteLen = session.transport.maxWriteLength(for: .both)
        let packets = G1PacketCodec.textSetPackets(
            text: pagedTexts[index],
            seq: session.nextSeq(),
            status: status,
            currentPage: UInt8(index + 1),
            maxPage: UInt8(pagedTexts.count),
            maxWriteLength: maxWriteLen
        )
        for packet in packets {
            _ = await session.commandQueue.send(packet, to: .both, waitForAck: false)
        }
    }

    private func handleEvent(_ event: G1Event) {
        switch event {
        case .singleTap(let arm):
            guard case .pagedText = activeSurface, !pagedTexts.isEmpty else { return }
            let nextIndex = arm == .right
                ? min(currentPageIndex + 1, pagedTexts.count - 1)
                : max(currentPageIndex - 1, 0)
            guard nextIndex != currentPageIndex else { return }
            currentPageIndex = nextIndex
            activeSurface = .pagedText(page: nextIndex + 1, total: pagedTexts.count)
            Task { await sendTextPage(index: nextIndex, status: .pinTapSurface) }

        case .close:
            guard Date() > suppressCloseUntil else { return }
            if activeSurface != .idle {
                cancelActiveTasks()
                activeSurface = .idle
                pagedTexts = []
                lastStatusMessage = "Closed by glasses"
            }
        default:
            break
        }
    }

    private func suppressCloseEvents(for seconds: TimeInterval) {
        suppressCloseUntil = Date().addingTimeInterval(seconds)
    }

    private func cancelActiveTasks() {
        streamTask?.cancel()
        streamTask = nil
        autoDismissTask?.cancel()
        autoDismissTask = nil
    }

    private func scheduleAutoDismiss(after duration: Duration?) {
        guard let duration else { return }
        autoDismissTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            await self?.clear()
        }
    }

    private static func wrapTail(_ text: String, width: Int, maxLines: Int) -> String {
        var lines: [String] = []
        var current = ""
        for word in text.split(separator: " ") {
            let w = String(word)
            if current.isEmpty {
                current = w
            } else if current.count + 1 + w.count <= width {
                current += " " + w
            } else {
                lines.append(current)
                current = w
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines.suffix(maxLines).joined(separator: "\n")
    }
}
