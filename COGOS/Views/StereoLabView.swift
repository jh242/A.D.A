import SwiftUI
import UIKit

struct StereoLabView: View {
    private enum PreviewStyle: String, CaseIterable, Identifiable {
        case anaglyph = "Anaglyph"
        case stackedEyes = "Stacked L / R"
        var id: String { rawValue }
    }

    @Environment(G1DeviceSession.self) private var session
    @Environment(G1DisplayController.self) private var display

    @State private var selectedScene: G1StereoScene = .calibrationLadder
    @State private var previewStyle: PreviewStyle = .anaglyph
    @State private var calibration = G1StereoCalibration()
    @State private var yawDegrees: Double = 28
    @State private var pitchDegrees: Double = 16
    @State private var uploadStrategy: G1StereoUploadStrategy = .parallel
    @State private var interChunkDelayMs = Int(G1BMPTransferPolicy.standard.paces[0].chunkIntervalMs)
    @State private var postFinishDelayMs = Int(G1BMPTransferPolicy.standard.paces[0].settleMs)
    @State private var invertBMP = false
    @State private var autoSendOnAdjust = false
    @State private var copiedReportFeedback = false

    var body: some View {
        Form {
            previewSection
            sceneAndActionsSection
            if selectedScene == .wireframePolyhedron {
                polyhedronPoseSection
            }
            opticalCalibrationSection
            transportProtocolSection
            telemetrySection
        }
        .navigationTitle("Stereo 3D Lab")
        .onAppear {
            refreshPreview()
        }
        .onChange(of: selectedScene) { _, _ in handleParameterChange() }
        .onChange(of: calibration) { _, _ in handleParameterChange() }
        .onChange(of: yawDegrees) { _, _ in handleParameterChange() }
        .onChange(of: pitchDegrees) { _, _ in handleParameterChange() }
    }

    // MARK: - Sections

    private var previewSection: some View {
        Section {
            Picker("Preview Mode", selection: $previewStyle) {
                ForEach(PreviewStyle.allCases) { style in
                    Text(style.rawValue).tag(style)
                }
            }
            .pickerStyle(.segmented)

            Group {
                switch previewStyle {
                case .anaglyph:
                    waveguideFrame(
                        image: display.lastStereoAnaglyphImage,
                        tint: .white,
                        badge: "ANAGLYPH (GREEN=0PX · AMBER=L · CYAN=R)"
                    )
                case .stackedEyes:
                    VStack(spacing: 8) {
                        waveguideFrame(
                            image: display.lastStereoLeftImage,
                            tint: Color(red: 0.25, green: 1.0, blue: 0.35),
                            badge: "LEFT EYE (_L_ SLAVE)"
                        )
                        waveguideFrame(
                            image: display.lastStereoRightImage,
                            tint: Color(red: 0.25, green: 1.0, blue: 0.35),
                            badge: "RIGHT EYE (_R_ MASTER)"
                        )
                    }
                }
            }
        } header: {
            HStack {
                Text("Binocular 576×136 Raster")
                Spacer()
                if let lit = display.lastStereoLitSummary {
                    Text(lit)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text("Stock v1.66 stores distinct 0x001C0000 BMPs per arm, validates CRC-32 locally on 0x16, and frame-locks both JBD013VGA panels via ESB status 0x0c/0x0d → 0x0e.")
        }
    }

    private var sceneAndActionsSection: some View {
        Section("Test Scene & Actions") {
            Picker("Scene", selection: $selectedScene) {
                ForEach(G1StereoScene.allCases) { scene in
                    Text(scene.rawValue).tag(scene)
                }
            }

            Button {
                sendCurrentScene(calibrationOverride: nil)
            } label: {
                Label("Send Stereo 3D Frame", systemImage: "view.3d")
                    .fontWeight(.semibold)
            }
            .disabled(display.isBusy)

            Button {
                var mono = calibration
                mono.nearDisparityPx = 0
                mono.farDisparityPx = 0
                mono.stereoScale = 0.0
                sendCurrentScene(calibrationOverride: mono)
            } label: {
                Label("A/B Compare: Send Flat 2D (0 px)", systemImage: "square.split.2x1")
            }
            .disabled(display.isBusy)

            Button(role: .destructive) {
                Task { await display.clear() }
            } label: {
                Label("Clear Glasses Display (0x18)", systemImage: "xmark.rectangle")
            }
        }
    }

    private var polyhedronPoseSection: some View {
        Section("3D Volumetric Pose") {
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Yaw", value: "\(Int(yawDegrees.rounded()))°")
                Slider(value: $yawDegrees, in: 0...360, step: 5)
            }

            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Pitch", value: "\(Int(pitchDegrees.rounded()))°")
                Slider(value: $pitchDegrees, in: -45...45, step: 5)
            }

            Button {
                yawDegrees = Double((Int(yawDegrees.rounded()) + 20) % 360)
                if !autoSendOnAdjust {
                    sendCurrentScene(calibrationOverride: nil)
                }
            } label: {
                Label("Rotate Yaw +20° & Send", systemImage: "rotate.3d")
            }
            .disabled(display.isBusy)
        }
    }

    private var opticalCalibrationSection: some View {
        Section {
            Picker("BMP Frame", selection: $calibration.frameMode) {
                ForEach(G1BMPFrameMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }

            if calibration.frameMode == .fullPanel640x200 {
                Stepper("Panel Y Offset: \(calibration.panelOriginY) px", value: $calibration.panelOriginY, in: 0...64, step: 2)
                Stepper("Panel X Offset: \(calibration.panelOriginX) px", value: $calibration.panelOriginX, in: 0...64, step: 1)
            }

            Stepper(
                "Near / Pop Disparity: \(signedPx(calibration.nearDisparityPx))",
                value: $calibration.nearDisparityPx,
                in: -16...24
            )

            Stepper(
                "Far / Recessed Disparity: \(signedPx(calibration.farDisparityPx))",
                value: $calibration.farDisparityPx,
                in: -16...8
            )

            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("3D Camera IPD Scale", value: String(format: "%.2f×", calibration.stereoScale))
                Slider(value: $calibration.stereoScale, in: 0.0...2.5, step: 0.1)
            }

            Stepper(
                "Right-Eye Vertical Trim (Δy): \(signedPx(calibration.rightVerticalTrimPx))",
                value: $calibration.rightVerticalTrimPx,
                in: -6...6
            )

            Picker("Eye Isolation", selection: $calibration.eyeMask) {
                ForEach(G1StereoEyeMask.allCases) { mask in
                    Text(mask.rawValue).tag(mask)
                }
            }

            Toggle("Flip Depth Sign (Swap L/R Shift)", isOn: $calibration.flipDepthSign)
            Toggle("Invert BMP Polarity", isOn: $invertBMP)
            Toggle("Auto-Send on Adjust", isOn: $autoSendOnAdjust)

            Button("Reset Optical Defaults") {
                calibration = G1StereoCalibration()
                yawDegrees = 28
                pitchDegrees = 16
            }
        } header: {
            Text("Optical & Disparity Calibration")
        } footer: {
            Text("Default sign matches ui_raster_height.c: positive Δx shifts Left +Δx and Right -Δx (near convergence). Keep Δy = 0 unless compensating nose-bridge vertical tilt.")
        }
    }

    private var uploadPolicy: G1BMPTransferPolicy {
        .starting(at: G1BMPPace(chunkIntervalMs: UInt64(interChunkDelayMs), settleMs: UInt64(postFinishDelayMs)))
    }

    private var transportProtocolSection: some View {
        Section {
            Picker("Upload Strategy", selection: $uploadStrategy) {
                ForEach(G1StereoUploadStrategy.allCases) { strat in
                    Text(strat.rawValue).tag(strat)
                }
            }

            Stepper("Inter-Chunk Pacing: \(interChunkDelayMs) ms", value: $interChunkDelayMs, in: 0...24, step: 2)
            Stepper("Post-0x20 Flash Settle: \(postFinishDelayMs) ms", value: $postFinishDelayMs, in: 0...600, step: 50)
        } header: {
            Text("BLE Protocol & ESB Barrier Lab")
        } footer: {
            Text("Settle is the wait between 0x20 and 0x16. Uploads that fail are resent at slower standard paces. Turn firmware debug logs off first: they make uploads fail.")
        }
    }

    private var telemetrySection: some View {
        Section("Last Stereo Upload") {
            LabeledContent("Active Surface", value: display.activeSurface.label)
            if let report = display.lastStereoReport {
                LabeledContent("Strategy", value: report.strategy.rawValue)
                LabeledContent("Wall-Clock Total", value: "\(report.durationMs) ms")
                LabeledContent("Encode (BMP + CRC)", value: "\(report.encodeMs) ms")
                LabeledContent("Stream (0x15)", value: "\(report.streamMs) ms")
                LabeledContent("Flush ACK (0x20)", value: "\(report.finishAckMs) ms")
                LabeledContent("Show ACK (0x16)", value: "\(report.showAckMs) ms")
                LabeledContent("Throughput", value: String(format: "%.1f KB/s (%d B)", report.throughputKBps, report.bytesTransferred))
                LabeledContent("Left Arm (0x16)", value: formatArmOutcome(ok: report.leftSucceeded, crc: report.leftCRC32, chunks: report.leftChunks))
                LabeledContent("Right Arm (0x16)", value: formatArmOutcome(ok: report.rightSucceeded, crc: report.rightCRC32, chunks: report.rightChunks))
            }
            if let msg = display.lastStatusMessage {
                Text(msg)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Button {
                UIPasteboard.general.string = session.logStore.makeLabReport(
                    session: session,
                    activeSurfaceLabel: display.activeSurface.label
                )
                copiedReportFeedback = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copiedReportFeedback = false
                }
            } label: {
                Label(
                    copiedReportFeedback ? "Copied Full Lab Report!" : "Copy Full Lab Report",
                    systemImage: copiedReportFeedback ? "checkmark.circle.fill" : "doc.on.doc"
                )
            }
            if display.isBusy {
                HStack {
                    ProgressView()
                    Text("Streaming per-eye 1-bpp BMPs…")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Helpers

    @ViewBuilder
    private func waveguideFrame(image: CGImage?, tint: Color, badge: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(badge)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)

            ZStack {
                Color.black
                if let image {
                    Image(decorative: image, scale: 1.0)
                        .interpolation(.none)
                        .resizable()
                        .aspectRatio(
                            CGFloat(G1CanvasRenderer.width) / CGFloat(G1CanvasRenderer.height),
                            contentMode: .fit
                        )
                        .colorMultiply(tint)
                } else {
                    Text("Rendering…")
                        .font(.caption.monospaced())
                        .foregroundStyle(.green.opacity(0.6))
                }
            }
            .aspectRatio(
                CGFloat(G1CanvasRenderer.width) / CGFloat(G1CanvasRenderer.height),
                contentMode: .fit
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(.white.opacity(0.15), lineWidth: 1)
            )
        }
    }

    private func refreshPreview() {
        display.previewStereoScene(
            selectedScene,
            calibration: calibration,
            yawDegrees: yawDegrees,
            pitchDegrees: pitchDegrees
        )
    }

    private func handleParameterChange() {
        refreshPreview()
        if autoSendOnAdjust && session.connectionState.isConnected && !display.isBusy {
            sendCurrentScene(calibrationOverride: nil)
        }
    }

    private func sendCurrentScene(calibrationOverride: G1StereoCalibration?) {
        let activeCal = calibrationOverride ?? calibration
        Task {
            await display.sendStereoScene(
                selectedScene,
                calibration: activeCal,
                yawDegrees: yawDegrees,
                pitchDegrees: pitchDegrees,
                strategy: uploadStrategy,
                policy: uploadPolicy,
                invert: invertBMP
            )
        }
    }

    private func signedPx(_ value: Int) -> String {
        value > 0 ? "+\(value) px" : "\(value) px"
    }

    private func formatArmOutcome(ok: Bool?, crc: UInt32, chunks: Int) -> String {
        guard let ok else { return "Skipped" }
        return String(format: "%@ · CRC %08X (%d pkts)", ok ? "ACK 0xC9" : "ERR/TIMEOUT", crc, chunks)
    }
}
