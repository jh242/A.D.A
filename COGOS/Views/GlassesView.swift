import SwiftUI

/// Everyday glasses connection, status, and device settings.
struct GlassesView: View {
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
            statusSection
            displaySection
            labSection
        }
        .navigationTitle("Glasses")
        .onAppear(perform: syncLocalControls)
        .onChange(of: session.autoBrightness) { _, value in
            autoBrightness = value
        }
        .onChange(of: session.brightnessLevel) { _, value in
            if !session.autoBrightness {
                manualBrightness = Double(value)
            }
        }
        .onChange(of: session.headUpAngle) { _, value in
            headUpAngle = value
        }
        .onChange(of: session.wearDetectionEnabled) { _, value in
            wearDetection = value
        }
    }

    private var connectionSection: some View {
        Section("Connection") {
            LabeledContent("Status", value: session.connectionState.label)
            LabeledContent("Left", value: session.leftReady ? "Ready" : "Offline")
            LabeledContent("Right", value: session.rightReady ? "Ready" : "Offline")

            switch session.connectionState {
            case .disconnected:
                Button {
                    session.startScan()
                } label: {
                    Label("Scan for Glasses", systemImage: "dot.radiowaves.left.and.right")
                }
            case .scanning:
                HStack {
                    ProgressView()
                    Text("Looking for a matched pair…")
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
            Section("Available Glasses") {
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

    private var statusSection: some View {
        Section("Status") {
            LabeledContent("Left battery", value: formatBattery(session.battery.leftPercent, charging: session.battery.leftCharging))
            LabeledContent("Right battery", value: formatBattery(session.battery.rightPercent, charging: session.battery.rightCharging))
            LabeledContent("Case battery", value: formatBattery(session.battery.casePercent, charging: session.battery.caseCharging))
            LabeledContent("Wear", value: session.wearState.rawValue)
        }
    }

    private var displaySection: some View {
        Section {
            Toggle("Auto brightness", isOn: $autoBrightness)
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
                    LabeledContent("Manual level", value: "\(Int(manualBrightness))")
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

            Stepper("Head-up angle: \(headUpAngle)°", value: $headUpAngle, in: 10...60, step: 5)
                .onChange(of: headUpAngle) { _, newValue in
                    Task { await session.pushHeadUpAngle(newValue) }
                }

            Toggle("Wear detection", isOn: $wearDetection)
                .onChange(of: wearDetection) { _, newValue in
                    Task { await session.pushWearDetection(newValue) }
                }

            Toggle(
                "Show cards on head-up",
                isOn: Binding(
                    get: { session.readbacks.headUpMode == .none },
                    set: { suppress in
                        Task { await session.pushHeadUpMode(suppress ? .none : .dashboard) }
                    }
                )
            )
            .disabled(!session.connectionState.isConnected)

            Button("Clear display", role: .destructive) {
                Task { await display.clear() }
            }
            .disabled(!session.connectionState.isConnected)
        } header: {
            Text("Display")
        } footer: {
            Text("Turn on Show cards on head-up, then enable the same option in Cards. The stock dashboard stays off so A.D.A can draw the card.")
        }
        .disabled(!session.connectionState.isConnected)
    }

    private var labSection: some View {
        Section {
            NavigationLink {
                LabView()
            } label: {
                Label("Lab tools", systemImage: "wrench.and.screwdriver")
            }
        } footer: {
            Text("Protocol probes, stereo, display surfaces, and packet logs live on the Lab page.")
        }
    }

    private func syncLocalControls() {
        autoBrightness = session.autoBrightness
        headUpAngle = session.headUpAngle
        wearDetection = session.wearDetectionEnabled
        if !session.autoBrightness {
            manualBrightness = Double(session.brightnessLevel)
        }
    }

    private func formatBattery(_ percent: Int?, charging: Bool) -> String {
        guard let percent else { return "—" }
        return charging ? "\(percent)% (charging)" : "\(percent)%"
    }
}
