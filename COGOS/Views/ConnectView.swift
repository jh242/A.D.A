import SwiftUI

struct ConnectView: View {
    @Environment(G1DeviceSession.self) private var session
    @Environment(G1DisplayController.self) private var display

    @State private var manualBrightness: Double = 18
    @State private var autoBrightness: Bool = true
    @State private var headUpAngle: Int = 25
    @State private var wearDetection: Bool = true
    @State private var labRasterHeightGear: Int = 4
    @State private var labDistanceGear: Int = 3

    var body: some View {
        Form {
            connectionSection
            discoveredPairsSection
            telemetrySection
            protocolGateSection
            rasterHardwareSection
            diagnosticsSection
            controlsSection
        }
        .navigationTitle("A.D.A Protocol Lab")
        .onAppear {
            autoBrightness = session.autoBrightness
            headUpAngle = session.headUpAngle
            wearDetection = session.wearDetectionEnabled
            if !session.autoBrightness {
                manualBrightness = Double(session.brightnessLevel)
            }
            if let h = session.readbacks.rasterHeightGear { labRasterHeightGear = h }
            if let d = session.readbacks.canvasDistanceGear { labDistanceGear = d }
        }
        .onChange(of: session.readbacks.rasterHeightGear) { _, val in
            if let val { labRasterHeightGear = val }
        }
        .onChange(of: session.readbacks.canvasDistanceGear) { _, val in
            if let val { labDistanceGear = val }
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
                    Label("Scan / Adopt Even G1", systemImage: "dot.radiowaves.left.and.right")
                }
            case .scanning:
                HStack {
                    ProgressView()
                    Text("Scanning & checking ANCS…")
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
            HStack {
                Text("Head-Up / Down (F5 02/03)")
                Spacer()
                Text("↑\(session.readbacks.headUpEventCount) · ↓\(session.readbacks.headDownEventCount)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                if session.readbacks.headUpEventCount > 0 || session.readbacks.headDownEventCount > 0 {
                    Button("Reset") {
                        session.resetHeadTiltCounters()
                    }
                    .font(.caption)
                }
            }
            LabeledContent("Last Event", value: session.lastEvent?.summary ?? "None")
        } header: {
            Text("Passive 0xF5 Telemetry")
        } footer: {
            Text("Zero polling: battery and head-tilt update from firmware 0xF5 pushes. Wear is also read once with 0x2B on connect, because firmware does not re-send it after a reconnect.")
        }
    }

    private var protocolGateSection: some View {
        Section {
            LabeledContent("Head-Up Mode (0x08)", value: session.readbacks.headUpMode?.label ?? "—")

            HStack {
                Button("Dashboard (0x00)") {
                    Task { await session.pushHeadUpMode(.dashboard) }
                }
                .buttonStyle(.bordered)

                Spacer()

                Button("Suppress (0x02)") {
                    Task { await session.pushHeadUpMode(.none) }
                }
                .buttonStyle(.borderedProminent)
            }
            .disabled(!session.connectionState.isConnected)

            LabeledContent(
                "Silent Mode (0x2B)",
                value: session.readbacks.silentModeEnabled.map { $0 ? "ON (0x0C · 1Hz IMU)" : "OFF (0x0A)" } ?? "—"
            )

            HStack {
                Button("Silent ON (03 0C)") {
                    Task { await session.pushSilentMode(true) }
                }
                .buttonStyle(.bordered)

                Spacer()

                Button("Silent OFF Quiet (03 0A 01)") {
                    Task { await session.pushSilentMode(false, suppressPopup: true) }
                }
                .buttonStyle(.bordered)
            }
            .disabled(!session.connectionState.isConnected)

            LabeledContent(
                "Running Screen (0x39)",
                value: session.readbacks.runningAppID.map { "\($0) (0x\(String(format: "%02X", $0)))" } ?? "—"
            )

            Button {
                Task { await session.queryAllReadbacksOnce() }
            } label: {
                Label("Probe All Readbacks Once (0x29/2B/2C/32/39/3B)", systemImage: "stethoscope")
            }
            .disabled(!session.connectionState.isConnected)

            Toggle(
                "FW Debug Logs (0xF4 / #l0)",
                isOn: Binding(
                    get: { session.firmwareDebugLogsEnabled },
                    set: { val in Task { await session.setFirmwareDebugLogs(val) } }
                )
            )
            .disabled(!session.connectionState.isConnected)
        } header: {
            Text("Posture & Gate 0 Protocol Probes")
        } footer: {
            Text("Desk-mode test: tap Suppress (0x02), look up at your upper monitor, and verify the lenses stay dark while F5 02 ↑ still increments. Enable FW Debug Logs (#l0) to stream LAST_FILE_CRC & file_msgq logs over 0xF4 into Logs / Lab Report.")
        }
    }

    private var rasterHardwareSection: some View {
        Section {
            LabeledContent(
                "Firmware Raster Config (0x3B)",
                value: formatRasterReadback()
            )

            Stepper("Height Gear: \(labRasterHeightGear) (0..8)", value: $labRasterHeightGear, in: 0...8)
            Stepper("Uniform Depth Gear: \(labDistanceGear) (1..9)", value: $labDistanceGear, in: 1...9)

            HStack {
                Button("Preview Gear (0x26 02)") {
                    Task {
                        await session.pushRasterHeightAndDepth(
                            previewOpen: true,
                            heightGear: labRasterHeightGear,
                            distanceGear: labDistanceGear
                        )
                    }
                }
                .buttonStyle(.bordered)

                Spacer()

                Button("Close Gear Preview") {
                    Task {
                        await session.pushRasterHeightAndDepth(
                            previewOpen: false,
                            heightGear: labRasterHeightGear,
                            distanceGear: labDistanceGear
                        )
                        await session.exitDisplay()
                    }
                }
                .buttonStyle(.bordered)
            }
            .disabled(!session.connectionState.isConnected)
        } header: {
            Text("Hardware Canvas Height & Uniform Depth (0x26 / 0x3B)")
        } footer: {
            Text("Firmware gear 1 (+22/-22 px near) .. gear 9 (-16/+16 px far) shifts the entire mono 576×136 window uniformly. Use the Stereo 3D tab for true multi-plane per-eye depth.")
        }
    }

    private var diagnosticsSection: some View {
        Section("iOS & BLE Diagnostics") {
            LabeledContent("iOS Mode (0x2C 0x02)", value: session.iosModeConfirmed ? "Confirmed" : "Pending")
            LabeledContent(
                "Firmware (M / S)",
                value: "\(session.readbacks.masterFirmware ?? "—") / \(session.readbacks.slaveFirmware ?? "—")"
            )
            LabeledContent("Left MTU Write Cap", value: formatBytes(session.leftMaxWriteLength))
            LabeledContent("Right MTU Write Cap", value: formatBytes(session.rightMaxWriteLength))
            LabeledContent("Low Power Mode", value: session.isLowPowerMode ? "On" : "Off")
            LabeledContent("Thermal State", value: formatThermal(session.thermalState))
        }
    }

    private var controlsSection: some View {
        Section("One-Shot Device Controls") {
            Toggle("Auto Brightness (01 00 01)", isOn: $autoBrightness)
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

            Toggle("Wear Detection (0x27)", isOn: $wearDetection)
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

    private func formatRasterReadback() -> String {
        guard let h = session.readbacks.rasterHeightGear,
              let d = session.readbacks.canvasDistanceGear else {
            return "—"
        }
        return "H:\(h) · D:\(d)"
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
