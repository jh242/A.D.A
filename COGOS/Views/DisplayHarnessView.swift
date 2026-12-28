import SwiftUI

struct DisplayHarnessView: View {
    @Environment(AppState.self) private var app
    @Environment(G1DeviceSession.self) private var session
    @Environment(G1DisplayController.self) private var display

    @State private var invertBMP = false
    @State private var frameMode: G1BMPFrameMode = .fullPanel640x200
    @State private var panelOriginY: Int = G1CanvasRenderer.defaultSafeOriginY
    @State private var interChunkDelayMs: Int = 14
    @State private var postFinishDelayMs: Int = 250
    @State private var customStatusDetail = "Zero-polling v1.66 stack ready."
    @State private var navX: Int = 200
    @State private var navY: Int = 18
    @State private var navDirection: Int = 3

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
            interactionSection
            previewSection
            bmpSection
            hybridNavSection
            nativeSurfacesSection
            statusSection
        }
    }

    private var interactionSection: some View {
        @Bindable var glance = app.glance
        return Section {
            LabeledContent("Session", value: glance.status)
            if let selection = glance.selection {
                Text(selection.text).font(.callout.monospaced())
            }
            Button("Load two sample cards") {
                let expiry = Date().addingTimeInterval(600)
                glance.publish(GlanceCard(id: "lab.intro", pages: [
                    "A.D.A   1/2\nAmbient card\nNext to expand",
                    "A.D.A   2/2\nDetail page\nNext for another card"
                ], expiresAt: expiry))
                glance.publish(GlanceCard(id: "lab.second", pages: ["Second card\nPrevious to go back"], expiresAt: expiry))
            }
            .disabled(glance.isOpen)
            HStack {
                Button("Show") { glance.submit(.show) }
                Spacer()
                Button("Previous") { glance.submit(.previous) }
                Spacer()
                Button("Next") { glance.submit(.next) }
                Spacer()
                Button("Close") { glance.submit(.dismiss) }
            }
            .buttonStyle(.borderless)
            Toggle("Show on head-up", isOn: $glance.tiltEnabled)
            Toggle("Headphone gestures", isOn: $glance.gesturesEnabled)
                .disabled(glance.isOpen)
        } header: {
            Text("Shared interaction lab")
        } footer: {
            Text("Samples stay in memory for 10 minutes. Wear G1 and set When I look up to Cards on Home, or suppress the stock dashboard on the Protocol pane. Nod for next, shake to close. Compatible headphones and motion access required. Cards close automatically.")
        }
    }

    private var previewAspectRatio: CGFloat {
        if let cgImage = display.lastPreviewImage, cgImage.height > 0 {
            return CGFloat(cgImage.width) / CGFloat(cgImage.height)
        }
        return frameMode == .fullPanel640x200
            ? CGFloat(G1CanvasRenderer.panelWidth) / CGFloat(G1CanvasRenderer.panelHeight)
            : CGFloat(G1CanvasRenderer.width) / CGFloat(G1CanvasRenderer.height)
    }

    private var previewSection: some View {
        Section {
            ZStack {
                Color.black
                if let cgImage = display.lastPreviewImage {
                    Image(decorative: cgImage, scale: 1.0)
                        .interpolation(.none)
                        .resizable()
                        .aspectRatio(previewAspectRatio, contentMode: .fit)
                        .colorMultiply(Color(red: 0.25, green: 1.0, blue: 0.35))
                } else {
                    Text("No frame rendered yet")
                        .font(.caption.monospaced())
                        .foregroundStyle(.green.opacity(0.6))
                }
            }
            .aspectRatio(previewAspectRatio, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .listRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
        } header: {
            HStack {
                if let cgImage = display.lastPreviewImage {
                    Text("\(cgImage.width)×\(cgImage.height) Preview")
                } else {
                    Text("BMP Preview")
                }
                Spacer()
                if let pct = display.lastPreviewLitPercent {
                    Text(String(format: "%.1f%% lit", pct))
                        .font(.caption2.monospaced())
                        .foregroundStyle(pct <= 20.0 ? .green : .orange)
                }
            }
        } footer: {
            Text("Hardware-verified G1 #57 visible area is 638×152 (x=0..637, y=48..199). Embedding 576×136 at (31, 56) avoids both top cutoff and the 2-px right SPI drop. Target <15–20% lit pixels.")
        }
    }

    private var bmpSection: some View {
        Section("Custom 1-bpp BMP (0x15 / 0x20 / 0x16)") {
            TextField("HUD card message", text: $customStatusDetail)
            Picker("BMP Frame", selection: $frameMode) {
                ForEach(G1BMPFrameMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            if frameMode == .fullPanel640x200 {
                Stepper("Top Y Offset: \(panelOriginY) px", value: $panelOriginY, in: 0...64, step: 2)
            }
            Stepper("Inter-Chunk Pacing: \(interChunkDelayMs) ms", value: $interChunkDelayMs, in: 0...24, step: 2)
            Stepper("Post-0x20 Settle: \(postFinishDelayMs) ms", value: $postFinishDelayMs, in: 0...600, step: 50)
            Toggle("Invert BMP Polarity", isOn: $invertBMP)

            Button {
                Task {
                    await display.showFullPanelRuler(
                        invert: invertBMP,
                        interChunkDelayMs: UInt64(max(0, interChunkDelayMs)),
                        postFinishDelayMs: UInt64(max(0, postFinishDelayMs))
                    )
                }
            } label: {
                Label("Send 640×200 X/Y Pixel Ruler Card", systemImage: "ruler")
                    .fontWeight(.semibold)
            }
            .disabled(display.isBusy)

            Button {
                let card = makeHUDCard()
                Task {
                    await display.showCustomView(
                        card,
                        invert: invertBMP,
                        frameMode: frameMode,
                        originY: panelOriginY,
                        interChunkDelayMs: UInt64(max(0, interChunkDelayMs)),
                        postFinishDelayMs: UInt64(max(0, postFinishDelayMs))
                    )
                }
            } label: {
                Label("Send Custom HUD Card (Parallel L‖R)", systemImage: "rectangle.and.text.magnifyingglass")
            }
            .disabled(display.isBusy)

            Button {
                let card = makeHUDCard()
                Task {
                    await display.showPreToastThenCustomView(
                        toast: "A.D.A · Loading rich HUD card…",
                        view: card,
                        invert: invertBMP,
                        frameMode: frameMode,
                        originY: panelOriginY,
                        interChunkDelayMs: UInt64(max(0, interChunkDelayMs)),
                        postFinishDelayMs: UInt64(max(0, postFinishDelayMs))
                    )
                }
            } label: {
                Label("Gate 0 Test: 0x4E Pre-Toast → 0x15 Upload", systemImage: "bolt.horizontal.circle")
            }
            .disabled(display.isBusy || !session.connectionState.isConnected)

            Button {
                Task {
                    await display.showCustomView(
                        PixelAlignmentCard(),
                        invert: invertBMP,
                        frameMode: frameMode,
                        originY: panelOriginY,
                        interChunkDelayMs: UInt64(max(0, interChunkDelayMs)),
                        postFinishDelayMs: UInt64(max(0, postFinishDelayMs))
                    )
                }
            } label: {
                Label("Send 576×136 Alignment Card", systemImage: "viewfinder")
            }
            .disabled(display.isBusy)
        }
    }

    private var hybridNavSection: some View {
        Section("Hybrid Navigation Card (0x0A)") {
            Stepper("X Offset: \(navX) (0..488)", value: $navX, in: 0...488, step: 20)
            Stepper("Y Offset: \(navY) (0..136)", value: $navY, in: 0...136, step: 6)
            Stepper("Direction Icon: \(navDirection)", value: $navDirection, in: 1...16)

            Button {
                Task {
                    await display.showHybridCard(
                        direction: UInt8(navDirection),
                        x: UInt16(navX),
                        y: UInt16(navY)
                    )
                }
            } label: {
                Label("Send Hybrid Card (0x0A)", systemImage: "arrow.triangle.turn.up.right.diamond")
            }
            .disabled(display.isBusy || !session.connectionState.isConnected)
        }
    }

    private var nativeSurfacesSection: some View {
        Section("Fast Text Surfaces (0x4E & 0x52)") {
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
