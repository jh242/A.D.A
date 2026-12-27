import SwiftUI

struct ConnectView: View {
    @Environment(G1DeviceSession.self) private var session
    @Environment(G1DisplayController.self) private var display

    @State private var manualBrightness: Double = 18
    @State private var autoBrightness: Bool = true
    @State private var headUpAngle: Int = 25
    @State private var wearDetection: Bool = true

    var body: some View {
        Form {
            connectionSection
            discoveredPairsSection
            telemetrySection
            diagnosticsSection
            controlsSection
        }
        .navigationTitle("A.D.A Connect")
        .onAppear {
            autoBrightness = session.autoBrightness
            headUpAngle = session.headUpAngle
            wearDetection = session.wearDetectionEnabled
            if !session.autoBrightness {
                manualBrightness = Double(session.brightnessLevel)
            }
        }
    }

    private var connectionSection: some View {
        Section("Connection") {
            LabeledContent("Status", value: session.connectionState.label)
            LabeledContent("Left (Slave / ANCS)", value: session.leftReady ? "Ready" : "Offline")
            LabeledContent("Right (Master)", value: session.rightReady ? "Ready" : "Offline")

            switch session.connectionState {
            case .disconnected:
                Button {
                    session.startScan()
                } label: {
                    Label("Scan for Even G1", systemImage: "dot.radiowaves.left.and.right")
                }
            case .scanning:
                HStack {
                    ProgressView()
                    Text("Scanning nearby…")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Stop") { session.stopScan() }
                }
            case .connecting:
                HStack {
                    ProgressView()
                    Text("Connecting both arms…")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel", role: .destructive) { session.disconnect() }
                }
            case .connected:
                Button(role: .destructive) {
                    session.disconnect()
                } label: {
                    Label("Disconnect", systemImage: "xmark.circle")
                }
            }
        }
    }

    @ViewBuilder
    private var discoveredPairsSection: some View {
        if !session.discoveredPairs.isEmpty && !session.connectionState.isConnected {
            Section("Discovered Pairs") {
                ForEach(session.discoveredPairs) { pair in
                    Button {
                        session.connect(pair: pair)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Even G1 #\(pair.channelNumber)")
                                .font(.headline)
                            Text("\(pair.leftName) · \(pair.rightName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var telemetrySection: some View {
        Section {
            LabeledContent("Left Battery", value: formatBattery(session.battery.leftPercent, charging: session.battery.leftCharging))
            LabeledContent("Right Battery", value: formatBattery(session.battery.rightPercent, charging: session.battery.rightCharging))
            LabeledContent("Case Battery", value: formatBattery(session.battery.casePercent, charging: session.battery.caseCharging))
            LabeledContent("Wear State", value: session.wearState.rawValue)
            LabeledContent("Brightness Echo", value: "\(session.brightnessLevel)/42")
            LabeledContent("Last Event", value: session.lastEvent?.summary ?? "None")
        } header: {
            Text("Passive Telemetry")
        } footer: {
            Text("Zero polling: battery, wear, and brightness update solely from firmware 0xF5 pushes. Sending [0x2C, 0x02] disables the 30 s idle disconnect.")
        }
    }

    private var diagnosticsSection: some View {
        Section("iOS & BLE Diagnostics") {
            LabeledContent("iOS Mode (0x2C 0x02)", value: session.iosModeConfirmed ? "Confirmed" : "Pending")
            LabeledContent("Left MTU Write Cap", value: formatBytes(session.leftMaxWriteLength))
            LabeledContent("Right MTU Write Cap", value: formatBytes(session.rightMaxWriteLength))
            LabeledContent("Low Power Mode", value: session.isLowPowerMode ? "On" : "Off")
            LabeledContent("Thermal State", value: formatThermal(session.thermalState))
        }
    }

    private var controlsSection: some View {
        Section("One-Shot Controls") {
            Toggle("Auto Brightness", isOn: $autoBrightness)
                .onChange(of: autoBrightness) { _, newValue in
                    Task {
                        await session.pushBrightness(
                            level: newValue ? 0 : Int(manualBrightness),
                            auto: newValue
                        )
                    }
                }

            if !autoBrightness {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("Manual Level", value: "\(Int(manualBrightness))")
                    Slider(
                        value: $manualBrightness,
                        in: 0...42,
                        step: 1,
                        onEditingChanged: { editing in
                            if !editing {
                                Task { await session.pushBrightness(level: Int(manualBrightness), auto: false) }
                            }
                        }
                    )
                }
            }

            Stepper("Head-Up Angle: \(headUpAngle)°", value: $headUpAngle, in: 10...60, step: 5)
                .onChange(of: headUpAngle) { _, newValue in
                    Task { await session.pushHeadUpAngle(newValue) }
                }

            Toggle("Wear Detection", isOn: $wearDetection)
                .onChange(of: wearDetection) { _, newValue in
                    Task { await session.pushWearDetection(newValue) }
                }

            Button("Sync Clock Once (0x06 0x01)") {
                Task { await session.syncClockOnce() }
            }
            .disabled(!session.connectionState.isConnected)

            Button("Query Status Once (0x22)") {
                Task { await session.queryStatusOnce() }
            }
            .disabled(!session.connectionState.isConnected)

            Button("Clear Active Display (0x18)", role: .destructive) {
                Task { await display.clear() }
            }
            .disabled(!session.connectionState.isConnected)
        }
    }

    private func formatBattery(_ percent: Int?, charging: Bool) -> String {
        guard let percent else { return "—" }
        return charging ? "\(percent)% (charging)" : "\(percent)%"
    }

    private func formatBytes(_ value: Int?) -> String {
        guard let value else { return "—" }
        return "\(value) B"
    }

    private func formatThermal(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "Nominal"
        case .fair: "Fair"
        case .serious: "Serious"
        case .critical: "Critical"
        @unknown default: "Unknown"
        }
    }
}
