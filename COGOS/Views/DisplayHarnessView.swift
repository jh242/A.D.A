import SwiftUI

struct DisplayHarnessView: View {
    @Environment(G1DeviceSession.self) private var session
    @Environment(G1DisplayController.self) private var display

    @State private var invertBMP = false
    @State private var customStatusDetail = "Zero-polling v1.66 stack ready."

    private static let timeFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt
    }()

    private static let dateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "EEE MMM d"
        return fmt
    }()

    private func makeHUDCard() -> CustomHUDCard {
        let now = Date()
        return CustomHUDCard(
            timeText: Self.timeFormatter.string(from: now),
            dateText: Self.dateFormatter.string(from: now),
            leftBattery: session.battery.leftPercent,
            rightBattery: session.battery.rightPercent,
            caseBattery: session.battery.casePercent,
            statusTitle: session.wearState == .worn ? "Worn" : "Ready",
            statusDetail: customStatusDetail
        )
    }

    var body: some View {
        Form {
            previewSection
            bmpSection
            nativeSurfacesSection
            statusSection
        }
        .navigationTitle("Display Harness")
    }

    private var previewSection: some View {
        Section {
            ZStack {
                Color.black
                if let cgImage = display.lastPreviewImage {
                    Image(decorative: cgImage, scale: 1.0)
                        .interpolation(.none)
                        .resizable()
                        .aspectRatio(
                            CGFloat(G1CanvasRenderer.width) / CGFloat(G1CanvasRenderer.height),
                            contentMode: .fit
                        )
                        .colorMultiply(Color(red: 0.25, green: 1.0, blue: 0.35))
                } else {
                    Text("No frame rendered yet")
                        .font(.caption.monospaced())
                        .foregroundStyle(.green.opacity(0.6))
                }
            }
            .aspectRatio(
                CGFloat(G1CanvasRenderer.width) / CGFloat(G1CanvasRenderer.height),
                contentMode: .fit
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .listRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
        } header: {
            Text("576×136 Preview")
        } footer: {
            Text("Exact 1-bpp monochrome raster sent over 0x15. Preview tinted green to simulate JBD013VGA waveguide.")
        }
    }

    private var bmpSection: some View {
        Section("Custom 1-bpp BMP (0x15 / 0x20 / 0x16)") {
            TextField("HUD card message", text: $customStatusDetail)
            Toggle("Invert BMP Polarity", isOn: $invertBMP)

            Button {
                let card = makeHUDCard()
                Task { await display.showCustomView(card, invert: invertBMP) }
            } label: {
                Label("Send Custom HUD Card", systemImage: "rectangle.and.text.magnifyingglass")
            }
            .disabled(display.isBusy)

            Button {
                Task { await display.showCustomView(PixelAlignmentCard(), invert: invertBMP) }
            } label: {
                Label("Send 576×136 Alignment Card", systemImage: "viewfinder")
            }
            .disabled(display.isBusy)
        }
    }

    private var nativeSurfacesSection: some View {
        Section("Other Stock v1.66 Surfaces") {
            Button {
                Task { await display.showHybridCard() }
            } label: {
                Label("Hybrid Card Sample (0x0A)", systemImage: "arrow.triangle.turn.up.right.diamond")
            }
            .disabled(display.isBusy || !session.connectionState.isConnected)

            Button {
                Task {
                    await display.showPagedText([
                        "Page 1 of 3\nOpened with 0x31 and pinned with 0x51.\nTap right arm for next page, left for previous.",
                        "Page 2 of 3\nNo 0x22 or 0x25 polling timers run while this screen is displayed.",
                        "Page 3 of 3\nDouble-tap temple or press Clear (0x18) to exit cleanly."
                    ])
                }
            } label: {
                Label("Tap-Paged Text (0x4E 0x31→0x51)", systemImage: "doc.plaintext")
            }
            .disabled(display.isBusy || !session.connectionState.isConnected)

            Button {
                Task {
                    await display.showLiveStreamSample(
                        "Streaming word by word over opcode 0x52 with a 6-byte 0x53 keepalive active only during this stream."
                    )
                }
            } label: {
                Label("Live Stream Sample (0x52)", systemImage: "text.word.spacing")
            }
            .disabled(display.isBusy || !session.connectionState.isConnected)

            Button(role: .destructive) {
                Task { await display.clear() }
            } label: {
                Label("Clear Display (0x18)", systemImage: "xmark.rectangle")
            }
        }
    }

    private var statusSection: some View {
        Section("Surface State") {
            LabeledContent("Active Surface", value: display.activeSurface.label)
            if let ms = display.lastTransferDurationMs {
                LabeledContent("Last Transfer", value: "\(ms) ms")
            }
            if let msg = display.lastStatusMessage {
                Text(msg)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            if display.isBusy {
                HStack {
                    ProgressView()
                    Text("Uploading…")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
