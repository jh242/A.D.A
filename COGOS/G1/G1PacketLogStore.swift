import Foundation
import Observation

/// Isolated `@Observable` ring buffer for BLE packet logs, phase-level latency benchmarks,
/// and explicit BLE/firmware errors. Keeping logs separate from `G1DeviceSession` prevents
/// high-frequency TX/RX frames from invalidating `ConnectView` or `DisplayHarnessView`.
@MainActor
@Observable
final class G1PacketLogStore {
    static let maxEntries = 300
    static let maxBenchmarks = 100
    static let maxErrors = 100

    private(set) var entries: [G1PacketLogEntry] = []
    private(set) var benchmarks: [G1BenchmarkSample] = []
    private(set) var errors: [G1DiagnosticError] = []
    private(set) var suppressedBatteryDuplicates: Int = 0

    private var lastGlassesBattery: [G1Arm: Int] = [:]
    private var lastCaseBattery: Int?

    private static let timeFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss.SSS"
        return fmt
    }()

    private static let headerFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return fmt
    }()

    func append(_ entry: G1PacketLogEntry) {
        if entry.direction == .rx {
            if let event = G1Event.parse(arm: entry.arm, data: entry.data) {
                switch event {
                case .glassesBattery(let arm, let pct):
                    if lastGlassesBattery[arm] == pct {
                        suppressedBatteryDuplicates += 1
                        return
                    }
                    lastGlassesBattery[arm] = pct
                case .caseBattery(let pct):
                    if lastCaseBattery == pct {
                        suppressedBatteryDuplicates += 1
                        return
                    }
                    lastCaseBattery = pct
                default:
                    break
                }
            } else if entry.data.first == G1Opcode.fileUpload.rawValue,
                      entry.data.count >= 3,
                      entry.data[entry.data.startIndex + 2] == G1AckStatus.error.rawValue {
                // Unsolicited `0x15` chunk sequence drop (`ble_proto.c:2833`).
                recordError(
                    G1DiagnosticError(
                        timestamp: entry.timestamp,
                        category: .firmware,
                        arm: entry.arm,
                        message: "FILE_UPLOAD sequence drop (firmware expected chunk #\(entry.data[entry.data.startIndex + 1]))"
                    )
                )
            } else if entry.data.first == G1Opcode.runningAppGet.rawValue,
                      entry.data.count >= 6,
                      entry.data[entry.data.startIndex + 5] == 0xFF {
                recordError(
                    G1DiagnosticError(
                        timestamp: entry.timestamp,
                        category: .firmware,
                        arm: entry.arm,
                        message: "RUNNING_APP_GET length error (0x39 returned 0xFF)"
                    )
                )
            }
        }

        // Lab reports are shareable. Keep protocol headers for diagnosis,
        // never a calendar title or a recoverable raster of a private card.
        if entry.direction == .tx, let byte = entry.data.first,
           byte == G1Opcode.textSet.rawValue || byte == G1Opcode.fileUpload.rawValue {
            let header = byte == G1Opcode.textSet.rawValue ? 9 : 2
            entries.append(G1PacketLogEntry(timestamp: entry.timestamp, direction: .tx, arm: entry.arm,
                                            data: Data(entry.data.prefix(header)),
                                            summary: "Display payload hidden (\(entry.data.count)B)"))
        } else {
            entries.append(entry)
        }
        if entries.count > Self.maxEntries {
            entries.removeFirst(entries.count - Self.maxEntries)
        }
    }

    func recordBenchmark(_ sample: G1BenchmarkSample) {
        benchmarks.append(sample)
        if benchmarks.count > Self.maxBenchmarks {
            benchmarks.removeFirst(benchmarks.count - Self.maxBenchmarks)
        }
    }

    func recordError(_ error: G1DiagnosticError) {
        errors.append(error)
        if errors.count > Self.maxErrors {
            errors.removeFirst(errors.count - Self.maxErrors)
        }
    }

    func clear() {
        entries.removeAll()
        benchmarks.removeAll()
        errors.removeAll()
        suppressedBatteryDuplicates = 0
        lastGlassesBattery.removeAll()
        lastCaseBattery = nil
    }

    /// Generates a self-contained Markdown hardware report with device/protocol state,
    /// phase-level latency & throughput benchmarks, explicit errors, and recent BLE frames.
    func makeLabReport(
        session: G1DeviceSession,
        activeSurfaceLabel: String,
        maxFrames: Int = 80
    ) -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "2.1.0"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let now = Self.headerFormatter.string(from: Date())

        let lMTU = session.leftMaxWriteLength.map { "\($0) B" } ?? "—"
        let rMTU = session.rightMaxWriteLength.map { "\($0) B" } ?? "—"
        let fwM = session.readbacks.masterFirmware ?? "—"
        let fwS = session.readbacks.slaveFirmware ?? "—"
        let lBat = session.battery.leftPercent.map { "\($0)%" } ?? "—"
        let rBat = session.battery.rightPercent.map { "\($0)%" } ?? "—"
        let cBat = session.battery.casePercent.map { "\($0)%" } ?? "—"
        let headUpMode = session.readbacks.headUpMode?.label ?? "—"
        let silent = session.readbacks.silentModeEnabled.map { $0 ? "ON(0x0C)" : "OFF(0x0A)" } ?? "—"
        let angle = session.readbacks.reportedHeadUpAngle.map { "\($0)°" } ?? "\(session.headUpAngle)°"
        let raster = if let h = session.readbacks.rasterHeightGear, let d = session.readbacks.canvasDistanceGear {
            "H:\(h)/D:\(d)"
        } else {
            "—"
        }
        let running = session.readbacks.runningAppID.map { "\($0) (0x\(String(format: "%02X", $0)))" } ?? "—"

        var lines: [String] = [
            "# A.D.A v\(version) (\(build)) Hardware Lab Report — \(now)",
            "- Connection: \(session.connectionState.label) | L:\(session.leftReady ? "Ready" : "Off") (\(lMTU)) | R:\(session.rightReady ? "Ready" : "Off") (\(rMTU))",
            "- Firmware: M:\(fwM) / S:\(fwS) | iOS Mode (0x2C 0x02): \(session.iosModeConfirmed ? "Confirmed" : "Pending")",
            "- Telemetry: Bat L:\(lBat) R:\(rBat) C:\(cBat) | Wear: \(session.wearState.rawValue) | Surface: \(activeSurfaceLabel)",
            "- Posture & Config: HeadUp(0x08)=\(headUpMode) | Silent(0x2B)=\(silent) | Angle=\(angle) | Raster=\(raster) | Screen(0x39)=\(running)",
            "- Head Tilts (F5 02/03): ↑\(session.readbacks.headUpEventCount) / ↓\(session.readbacks.headDownEventCount) | LowPower: \(session.isLowPowerMode ? "On" : "Off") | Thermal: \(thermalLabel(session.thermalState))",
            ""
        ]

        // Benchmarks section
        lines.append("## Latency & Throughput Benchmarks (\(benchmarks.count))")
        if benchmarks.isEmpty {
            lines.append("- None recorded yet")
        } else {
            let totals = benchmarks.map(\.totalMs).sorted()
            let avgMs = totals.reduce(0, +) / max(1, totals.count)
            let p95Idx = min(totals.count - 1, Int(Double(totals.count - 1) * 0.95))
            let okCount = benchmarks.filter(\.succeeded).count
            lines.append("- Summary: \(okCount)/\(benchmarks.count) passed | Avg: \(avgMs) ms | P95: \(totals[p95Idx]) ms")
            lines.append("| Time | Operation | Strategy | Total | Enc | Tx | 0x20 | 0x16 | KB/s | Result |")
            lines.append("|---|---|---|---:|---:|---:|---:|---:|---:|---|")
            for b in benchmarks {
                let ts = Self.timeFormatter.string(from: b.timestamp)
                let enc = b.encodeMs.map { "\($0)ms" } ?? "—"
                let tx = b.streamMs.map { "\($0)ms" } ?? "—"
                let fin = b.finishAckMs.map { "\($0)ms" } ?? "—"
                let show = b.showAckMs.map { "\($0)ms" } ?? "—"
                let kbps = b.throughputKBps.map { String(format: "%.1f", $0) } ?? "—"
                let status = b.succeeded ? "OK" : "FAIL"
                lines.append("| \(ts) | \(b.operation) | \(b.strategy) | \(b.totalMs)ms | \(enc) | \(tx) | \(fin) | \(show) | \(kbps) | \(status): \(b.detail) |")
            }
        }
        lines.append("")

        // Errors section
        lines.append("## Errors & Timeouts (\(errors.count))")
        if errors.isEmpty {
            lines.append("- None")
        } else {
            for err in errors {
                let ts = Self.timeFormatter.string(from: err.timestamp)
                let armTag = err.arm?.rawValue ?? "SYS"
                lines.append("- `\(ts)` [\(err.category.rawValue):\(armTag)] \(err.message)")
            }
        }
        lines.append("")

        // Firmware debug logs (0xF4) section when enabled via `#l0`
        let fwLogs = entries.filter { $0.direction == .rx && $0.data.first == G1Opcode.debugReport.rawValue }
        if !fwLogs.isEmpty {
            lines.append("## Firmware Debug Logs (0xF4) (\(fwLogs.count))")
            lines.append("```text")
            for entry in fwLogs {
                let ts = Self.timeFormatter.string(from: entry.timestamp)
                lines.append("\(ts) [FW:\(entry.arm.rawValue)] \(entry.summary)")
            }
            lines.append("```")
            lines.append("")
        }

        // Recent frames section
        let tail = Array(entries.suffix(maxFrames))
        lines.append("## Recent BLE Frames (\(tail.count) of \(entries.count); coalesced \(suppressedBatteryDuplicates) dup battery echoes)")
        if tail.isEmpty {
            lines.append("- None")
        } else {
            lines.append("```text")
            for entry in tail {
                let ts = Self.timeFormatter.string(from: entry.timestamp)
                lines.append("\(ts) [\(entry.direction.rawValue):\(entry.arm.rawValue)] \(entry.summary) | \(G1PacketCodec.hexString(entry.data, maxBytes: 128))")
            }
            lines.append("```")
        }

        return lines.joined(separator: "\n")
    }

    private func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "Nominal"
        case .fair: "Fair"
        case .serious: "Serious"
        case .critical: "Critical"
        @unknown default: "Unknown"
        }
    }
}
