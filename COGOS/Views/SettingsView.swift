import SwiftUI

/// Product settings that are not everyday Home controls or Lab probes.
struct SettingsView: View {
    @Environment(G1DeviceSession.self) private var session
    @Environment(G1DisplayController.self) private var display

    @State private var headUpAngle: Int = 25
    @State private var wearDetection: Bool = true

    private var connected: Bool { session.connectionState.isConnected }

    var body: some View {
        Form {
            glassesSection
            fitSection
            displaySection
            aboutSection
        }
        .navigationTitle("Settings")
        .onAppear(perform: syncLocalControls)
        .onChange(of: session.headUpAngle) { _, value in
            headUpAngle = value
        }
        .onChange(of: session.readbacks.reportedHeadUpAngle) { _, value in
            if let value { headUpAngle = value }
        }
        .onChange(of: session.wearDetectionEnabled) { _, value in
            wearDetection = value
        }
    }

    private var glassesSection: some View {
        Section {
            LabeledContent("Status", value: session.connectionState.label)
            LabeledContent("Left arm", value: session.leftReady ? "Ready" : "Offline")
            LabeledContent("Right arm", value: session.rightReady ? "Ready" : "Offline")
            LabeledContent("Wear", value: session.wearState.rawValue)
            LabeledContent(
                "Firmware",
                value: "\(session.readbacks.masterFirmware ?? "—") / \(session.readbacks.slaveFirmware ?? "—")"
            )

            if connected {
                Button("Disconnect", role: .destructive) {
                    session.disconnect()
                }
            }
        } header: {
            Text("Glasses")
        } footer: {
            Text("Connect from Home. Firmware versions come from the existing connect handshake.")
        }
    }

    private var fitSection: some View {
        Section {
            Stepper(
                "Head-up angle: \(headUpAngle)°",
                value: Binding(
                    get: { headUpAngle },
                    set: { newValue in
                        headUpAngle = newValue
                        Task { await session.pushHeadUpAngle(newValue) }
                    }
                ),
                in: 10...60,
                step: 5
            )

            Toggle(
                "Wear detection",
                isOn: Binding(
                    get: { wearDetection },
                    set: { newValue in
                        wearDetection = newValue
                        Task { await session.pushWearDetection(newValue) }
                    }
                )
            )
        } header: {
            Text("Fit")
        } footer: {
            Text("The glasses do not report head-up angle or wear detection on connect, so these start from the last value this app sent. Changing either writes the new setting.")
        }
        .disabled(!connected)
    }

    private var displaySection: some View {
        Section {
            Button("Clear display", role: .destructive) {
                Task { await display.clear() }
            }
            .disabled(!connected)
        } header: {
            Text("Display")
        } footer: {
            Text("Look-up, brightness, silent mode, card style and sources stay on Home. Protocol probes, stereo, surfaces and logs stay on Lab.")
        }
    }

    private var aboutSection: some View {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "2.1.0"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return Section("About") {
            LabeledContent("App", value: "A.D.A \(version) (\(build))")
            LabeledContent("Glasses firmware", value: "Even G1 stock v1.66")
        }
    }

    private func syncLocalControls() {
        headUpAngle = session.readbacks.reportedHeadUpAngle ?? session.headUpAngle
        wearDetection = session.wearDetectionEnabled
    }
}
