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
        case hybridCard
        case pagedText(page: Int, total: Int)
        case liveStream

        var label: String {
            switch self {
            case .idle: "Idle"
            case .customBMP: "Custom BMP (0x15)"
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
        autoDismissAfter: Duration? = nil
    ) async -> Bool {
        cancelActiveTasks()
        guard let cgImage = G1CanvasRenderer.snapshotView(view) else {
            lastStatusMessage = "Failed to render SwiftUI view"
            return false
        }
        lastPreviewImage = cgImage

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
        let start = Date()

        // Encode 1-bpp BMP and compute CRC-32 off the main thread.
        let seq = await Task.detached(priority: .userInitiated) {
            let bmp = G1CanvasRenderer.renderBMP(from: cgImage, invert: invert)
            return G1PacketCodec.bmpUploadSequence(bmpData: bmp, maxWriteLength: maxWriteLen)
        }.value

        suppressCloseEvents(for: 0.4)
        let ok = await session.commandQueue.sendBMP(seq)
        lastTransferDurationMs = Int(Date().timeIntervalSince(start) * 1000)

        if ok {
            activeSurface = .customBMP
            lastStatusMessage = String(
                format: "BMP sent (%d chunks @ %dB, CRC %08X)",
                seq.chunks.count,
                maxWriteLen,
                seq.crc32
            )
            scheduleAutoDismiss(after: autoDismissAfter)
        } else {
            lastStatusMessage = "BMP transfer failed or CRC mismatch"
        }
        return ok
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
        lastTransferDurationMs = Int(Date().timeIntervalSince(start) * 1000)
        activeSurface = .hybridCard
        lastStatusMessage = ok ? "Hybrid card sent" : "Hybrid card failed"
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
        lastTransferDurationMs = Int(Date().timeIntervalSince(start) * 1000)

        activeSurface = .pagedText(page: 1, total: pages.count)
        lastStatusMessage = "Paged text pinned — single tap L/R to scroll"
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
