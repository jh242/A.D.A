import SwiftUI
import UIKit

struct PacketLogsView: View {
    enum LogFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case benchmarks = "Bench"
        case errors = "Errors"
        case tx = "TX"
        case rx = "RX"

        var id: String { rawValue }
    }

    @Environment(G1DeviceSession.self) private var session
    @Environment(G1DisplayController.self) private var display
    @Environment(G1PacketLogStore.self) private var logStore
    @State private var filter: LogFilter = .all
    @State private var copiedFeedback = false

    private static let timeFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss.SSS"
        return fmt
    }()

    private var filteredLogs: [G1PacketLogEntry] {
        let entries = logStore.entries.reversed()
        switch filter {
        case .all: return Array(entries)
        case .tx: return entries.filter { $0.direction == .tx }
        case .rx: return entries.filter { $0.direction == .rx }
        case .benchmarks, .errors: return []
        }
    }

    private var benchmarkSummary: (passed: Int, total: Int, avgMs: Int, p95Ms: Int)? {
        guard !logStore.benchmarks.isEmpty else { return nil }
        let totals = logStore.benchmarks.map(\.totalMs).sorted()
        let avg = totals.reduce(0, +) / max(1, totals.count)
        let p95Idx = min(totals.count - 1, Int(Double(totals.count - 1) * 0.95))
        let passed = logStore.benchmarks.filter(\.succeeded).count
        return (passed, logStore.benchmarks.count, avg, totals[p95Idx])
    }

    private var reportText: String {
        logStore.makeLabReport(
            session: session,
            activeSurfaceLabel: display.activeSurface.label
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Filter", selection: $filter) {
                ForEach(LogFilter.allCases) { item in
                    Text(label(for: item)).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding()

            if logStore.suppressedBatteryDuplicates > 0 && (filter == .all || filter == .rx) {
                Text("Coalesced \(logStore.suppressedBatteryDuplicates) duplicate battery echoes")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)
            }

            switch filter {
            case .benchmarks:
                benchmarksList
            case .errors:
                errorsList
            case .all, .tx, .rx:
                packetsList
            }
        }
        .navigationTitle("Lab Logs")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                HStack(spacing: 12) {
                    Button {
                        copyReport()
                    } label: {
                        Label(
                            copiedFeedback ? "Copied" : "Copy Report",
                            systemImage: copiedFeedback ? "checkmark" : "doc.on.doc"
                        )
                    }

                    Menu {
                        ShareLink(
                            item: reportText,
                            preview: SharePreview("A.D.A Lab Report")
                        ) {
                            Label("Share Markdown Report", systemImage: "square.and.arrow.up")
                        }

                        Button {
                            copyRawFrames()
                        } label: {
                            Label("Copy Raw Frames", systemImage: "list.bullet.rectangle")
                        }
                        .disabled(logStore.entries.isEmpty)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Clear", role: .destructive) {
                    logStore.clear()
                }
                .disabled(
                    logStore.entries.isEmpty &&
                    logStore.benchmarks.isEmpty &&
                    logStore.errors.isEmpty &&
                    logStore.suppressedBatteryDuplicates == 0
                )
            }
        }
    }

    // MARK: - Lists

    @ViewBuilder
    private var benchmarksList: some View {
        if logStore.benchmarks.isEmpty {
            ContentUnavailableView(
                "No Benchmarks Yet",
                systemImage: "speedometer",
                description: Text("Run a Stereo 3D upload, 2D BMP upload, or Probe All Readbacks to capture phase-level latency and throughput.")
            )
        } else {
            List {
                if let summary = benchmarkSummary {
                    Section("Aggregate (\(summary.passed)/\(summary.total) Passed)") {
                        HStack {
                            metricBadge(title: "Avg Latency", value: "\(summary.avgMs) ms")
                            Spacer()
                            metricBadge(title: "P95 Latency", value: "\(summary.p95Ms) ms")
                            Spacer()
                            metricBadge(title: "Errors", value: "\(logStore.errors.count)")
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section("Samples (\(logStore.benchmarks.count))") {
                    ForEach(Array(logStore.benchmarks.reversed())) { sample in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Image(systemName: sample.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(sample.succeeded ? .green : .red)
                                Text(sample.operation)
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Text("\(sample.totalMs) ms")
                                    .font(.caption.monospacedDigit().bold())
                                    .foregroundStyle(sample.succeeded ? Color.primary : Color.red)
                            }

                            HStack(spacing: 8) {
                                Text(sample.strategy)
                                if let kbps = sample.throughputKBps {
                                    Text(String(format: "%.1f KB/s", kbps))
                                        .foregroundStyle(.blue)
                                }
                                Spacer()
                                Text(Self.timeFormatter.string(from: sample.timestamp))
                            }
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)

                            if sample.encodeMs != nil || sample.streamMs != nil || sample.finishAckMs != nil || sample.showAckMs != nil {
                                Text(phaseBreakdown(for: sample))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }

                            Text(sample.detail)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    @ViewBuilder
    private var errorsList: some View {
        if logStore.errors.isEmpty {
            ContentUnavailableView(
                "No Errors",
                systemImage: "checkmark.shield",
                description: Text("BLE disconnects, ACK timeouts, backpressure stalls, and firmware 0x15/0x39 errors will be captured here.")
            )
        } else {
            List(Array(logStore.errors.reversed())) { err in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("[\(err.category.rawValue) · \(err.arm?.rawValue ?? "SYS")]")
                            .font(.caption.monospaced().bold())
                            .foregroundStyle(.red)
                        Spacer()
                        Text(Self.timeFormatter.string(from: err.timestamp))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Text(err.message)
                        .font(.caption.monospaced())
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                }
                .padding(.vertical, 2)
            }
            .listStyle(.plain)
        }
    }

    @ViewBuilder
    private var packetsList: some View {
        if filteredLogs.isEmpty {
            ContentUnavailableView(
                "No Packets",
                systemImage: "waveform.path.ecg",
                description: Text("Connect to your G1 glasses or run a display command to inspect BLE frames.")
            )
        } else {
            List(filteredLogs) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(entry.direction.rawValue) · \(entry.arm.rawValue)")
                            .font(.caption.monospaced().bold())
                            .foregroundStyle(entry.direction == .tx ? .blue : .green)
                        Text(entry.summary)
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text(Self.timeFormatter.string(from: entry.timestamp))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Text(G1PacketCodec.hexString(entry.data))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding(.vertical, 2)
            }
            .listStyle(.plain)
        }
    }

    // MARK: - Helpers

    private func label(for item: LogFilter) -> String {
        switch item {
        case .benchmarks:
            logStore.benchmarks.isEmpty ? "Bench" : "Bench (\(logStore.benchmarks.count))"
        case .errors:
            logStore.errors.isEmpty ? "Errors" : "Err (\(logStore.errors.count))"
        default:
            item.rawValue
        }
    }

    private func metricBadge(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.monospacedDigit().bold())
        }
    }

    private func phaseBreakdown(for sample: G1BenchmarkSample) -> String {
        var parts: [String] = []
        if let enc = sample.encodeMs { parts.append("enc:\(enc)ms") }
        if let tx = sample.streamMs { parts.append("tx:\(tx)ms") }
        if let fin = sample.finishAckMs { parts.append("0x20:\(fin)ms") }
        if let show = sample.showAckMs { parts.append("0x16:\(show)ms") }
        return parts.joined(separator: " · ")
    }

    private func copyReport() {
        UIPasteboard.general.string = reportText
        copiedFeedback = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copiedFeedback = false
        }
    }

    private func copyRawFrames() {
        let source = filteredLogs.isEmpty ? Array(logStore.entries.reversed()) : filteredLogs
        let dump = source.map { entry in
            "\(Self.timeFormatter.string(from: entry.timestamp)) [\(entry.direction.rawValue):\(entry.arm.rawValue)] \(entry.summary) | \(G1PacketCodec.hexString(entry.data, maxBytes: 256))"
        }.joined(separator: "\n")
        UIPasteboard.general.string = dump
    }
}
