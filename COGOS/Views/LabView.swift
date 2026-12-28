import SwiftUI

/// Hardware lab tools that used to be separate tabs: Protocol, Stereo, Surfaces, and Logs.
struct LabView: View {
    private enum Pane: String, CaseIterable, Identifiable {
        case protocolLab = "Protocol"
        case stereo = "Stereo"
        case surfaces = "Surfaces"
        case logs = "Logs"

        var id: String { rawValue }
    }

    @Environment(G1DeviceSession.self) private var session
    @State private var pane: Pane = .protocolLab

    var body: some View {
        VStack(spacing: 0) {
            Picker("Lab tool", selection: $pane) {
                ForEach(Pane.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            if !session.connectionState.isConnected {
                Text("Connect glasses on Home to run hardware tools.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
            }

            Group {
                switch pane {
                case .protocolLab:
                    ConnectView()
                case .stereo:
                    StereoLabView()
                case .surfaces:
                    DisplayHarnessView()
                case .logs:
                    PacketLogsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Lab")
        .navigationBarTitleDisplayMode(.inline)
    }
}
