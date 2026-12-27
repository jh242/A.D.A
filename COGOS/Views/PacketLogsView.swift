import SwiftUI
import UIKit

struct PacketLogsView: View {
    enum DirectionFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case tx = "TX"
        case rx = "RX"

        var id: String { rawValue }
    }

    @Environment(G1PacketLogStore.self) private var logStore
    @State private var filter: DirectionFilter = .all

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
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Direction", selection: $filter) {
                ForEach(DirectionFilter.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding()

            if logStore.suppressedBatteryDuplicates > 0 {
                Text("Coalesced \(logStore.suppressedBatteryDuplicates) duplicate battery echoes")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)
            }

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
        .navigationTitle("Packet Logs")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Copy") {
                    let dump = filteredLogs.map { entry in
                        "\(Self.timeFormatter.string(from: entry.timestamp)) [\(entry.direction.rawValue):\(entry.arm.rawValue)] \(entry.summary) | \(G1PacketCodec.hexString(entry.data, maxBytes: 256))"
                    }.joined(separator: "\n")
                    UIPasteboard.general.string = dump
                }
                .disabled(filteredLogs.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Clear", role: .destructive) {
                    logStore.clear()
                }
                .disabled(logStore.entries.isEmpty && logStore.suppressedBatteryDuplicates == 0)
            }
        }
    }
}
