import SwiftUI
import WeatherKit

struct HomeView: View {
    @Environment(AppState.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @State private var previewDate = Date()
    @State private var manualBrightness = 18.0

    private var session: G1DeviceSession { app.session }
    private var connected: Bool { session.connectionState.isConnected }
    private var busy: Bool { app.glance.isOpen || app.sources.refreshing }
    private var deviceLocked: Bool { !connected || busy || app.display.isBusy }

    private var headUp: HeadUpAction? {
        HeadUpAction(firmware: session.readbacks.headUpMode, opensCards: app.glance.tiltEnabled)
    }

    private var otherSurface: String? {
        switch app.display.activeSurface {
        case .idle, .glance: nil
        default: app.display.activeSurface.label
        }
    }

    private var mode: HomeMode {
        HomeMode(connection: session.connectionState, bluetooth: session.bluetoothState,
                 cardsOpen: app.glance.isOpen, sending: app.display.isBusy, otherSurface: otherSurface, wear: session.wearState,
                 silent: session.readbacks.silentModeEnabled, conservingPower: app.display.policy.conservingPower)
    }

    var body: some View {
        let cards = app.sources.cards(at: previewDate)
        Form {
            Section {
                StatusHero(mode: mode, detail: mode.detail(headUp: headUp),
                           battery: session.battery, connected: connected)
                heroActions
            }
            lookUpSection
            subwaySection
            calendarAndWeatherSection
            outputSection
            previewSection(cards)
        }
        .navigationTitle("Home")
        .onAppear {
            previewDate = Date()
            syncManualBrightness()
        }
        .onChange(of: session.brightnessLevel) { _, _ in syncManualBrightness() }
        .onChange(of: phase) { _, value in
            if value == .active { previewDate = Date() }
        }
        .onChange(of: app.sources.refreshing) { _, _ in previewDate = Date() }
        // Expire the visible preview locally. Never wake a source or write BLE.
        .task(id: cards.map(\.expiresAt)) {
            guard phase == .active, let expiry = cards.map(\.expiresAt).min() else { return }
            do { try await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow))) } catch { return }
            previewDate = Date()
        }
    }

    // MARK: - Hero

    @ViewBuilder
    private var heroActions: some View {
        let glance = app.glance
        switch session.connectionState {
        case .disconnected:
            Button("Connect glasses", systemImage: "dot.radiowaves.left.and.right") { session.startScan() }
                .disabled(mode != .disconnected)
        case .scanning:
            ForEach(session.discoveredPairs) { pair in
                Button("Even G1 #\(pair.channelNumber)", systemImage: "eyeglasses") { session.connect(pair: pair) }
            }
            Button("Stop looking", role: .cancel) { session.stopScan() }
        case .connecting:
            Button("Cancel", role: .cancel) { session.disconnect() }
        case .connected:
            if glance.isOpen {
                HStack {
                    Button("Previous", systemImage: "chevron.left") { glance.submit(.previous) }
                        .disabled(glance.selection == nil)
                    Spacer()
                    Button("Close", systemImage: "xmark") { glance.submit(.dismiss) }
                    Spacer()
                    Button("Next", systemImage: "chevron.right") { glance.submit(.next) }
                        .disabled(glance.selection == nil)
                }
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
            } else {
                Button("Show on G1", systemImage: "eyeglasses") { glance.submit(.show) }
                    .disabled(!app.display.canShowGlance || app.sources.refreshing)
            }
            if mode == .unconfirmed {
                Button("Check mode", systemImage: "arrow.clockwise") {
                    Task { await session.querySilentModeOnce() }
                }
            }
            if glance.isOpen || glance.status != "Ready" {
                Text(glance.status).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Input

    private var lookUpSection: some View {
        @Bindable var glance = app.glance
        return Section {
            Picker("When I look up", selection: Binding(get: { headUp }, set: setHeadUp)) {
                if headUp == nil { Text("Not read").tag(HeadUpAction?.none) }
                ForEach(HeadUpAction.allCases.filter { $0 != .quickNote || headUp == .quickNote }) { action in
                    Text(action.rawValue).tag(Optional(action))
                }
            }
            .disabled(deviceLocked)
            Toggle("Headphone gestures", isOn: $glance.gesturesEnabled)
                .disabled(busy)
        } header: {
            Text("Input")
        } footer: {
            Text("The look-up choice is saved on the glasses, so connect to change it. With compatible headphones, nod for the next card or shake to close.")
        }
    }

    private var subwaySection: some View {
        @Bindable var sources = app.sources
        return Section {
            Toggle("NYC subway", isOn: $sources.subwayEnabled)
                .onChange(of: sources.subwayEnabled) { _, enabled in
                    if enabled && sources.pinned == nil { sources.requestLocationAccess() }
                }
            if sources.subwayEnabled {
                if let pinned = sources.pinned {
                    LabeledContent("Pinned station", value: pinned.name)
                    Button("Use nearest station") {
                        sources.pinned = nil
                        sources.requestLocationAccess()
                    }
                } else if !sources.stops.isEmpty {
                    Menu("Pin a station", systemImage: "pin") {
                        ForEach(sources.stops) { stop in
                            Button("\(stop.name) · \(stop.id)") {
                                sources.pinned = stop
                                refreshPreview()
                            }
                        }
                    }
                }
                if !sources.subwayMessage.isEmpty { Text(sources.subwayMessage).font(.footnote) }
            }
        } header: {
            Text("Input: card sources")
        } footer: {
            Text("Refresh near a station to see both directions and pin a stop for use with your phone locked. WTFT receives the station’s coordinates or your location rounded to about a block.")
        }
        .disabled(busy)
    }

    private var calendarAndWeatherSection: some View {
        @Bindable var sources = app.sources
        return Section {
            Toggle("Next calendar event", isOn: $sources.calendarEnabled)
                .onChange(of: sources.calendarEnabled) { _, enabled in
                    if enabled { Task { await sources.requestCalendarAccess(); previewDate = Date() } }
                }
            if !sources.calendarMessage.isEmpty { Text(sources.calendarMessage).font(.footnote) }
            Toggle("Local weather", isOn: $sources.weatherEnabled)
                .onChange(of: sources.weatherEnabled) { _, enabled in
                    if enabled { sources.requestLocationAccess() }
                }
            if !sources.weatherMessage.isEmpty { Text(sources.weatherMessage).font(.footnote) }
            if let credit = sources.attribution {
                Link(destination: credit.legalPageURL) {
                    HStack {
                        AsyncImage(url: scheme == .dark ? credit.combinedMarkDarkURL : credit.combinedMarkLightURL) { mark in
                            mark.resizable().scaledToFit().frame(height: 18)
                        } placeholder: { Text("Apple Weather") }
                        Spacer()
                        Text("Data sources").font(.footnote)
                    }
                }
            }
        } footer: {
            Text("Calendar titles and locations stay on your devices. Apple Weather uses a recent location and refreshes at most every 30 minutes.")
        }
        .disabled(busy)
    }

    // MARK: - Output

    private var outputSection: some View {
        @Bindable var glance = app.glance
        return Section {
            Picker("Card style", selection: $glance.customBoards) {
                Text("Fast text").tag(false)
                Text("Custom board").tag(true)
            }
            .disabled(busy)

            Group {
                Toggle("Auto brightness", isOn: Binding(get: { session.autoBrightness }, set: setAutoBrightness))
                if !session.autoBrightness {
                    LabeledContent("Brightness", value: "\(Int(manualBrightness)) of 42")
                    Slider(value: $manualBrightness, in: 0...42, step: 1) {
                        Text("Brightness")
                    } onEditingChanged: { editing in
                        if !editing { pushManualBrightness() }
                    }
                }
                Toggle("Silent mode", isOn: Binding(
                    get: { session.readbacks.silentModeEnabled == true },
                    set: { enabled in Task { await session.pushSilentMode(enabled) } }
                ))
            }
            .disabled(deviceLocked)
        } header: {
            Text("Output")
        } footer: {
            Text("Custom boards take longer to transfer, and power saving always uses fast text. Auto brightness comes back each time the glasses connect. Silent mode turns off looking up.")
        }
    }

    private func previewSection(_ cards: [GlanceCard]) -> some View {
        Section {
            ForEach(cards) { card in
                if let board = card.board {
                    BoardPreview(board: board, custom: app.glance.customBoards && !app.display.policy.conservingPower)
                        .overlay {
                            if app.glance.selection?.card.id == card.id {
                                RoundedRectangle(cornerRadius: 12).stroke(.green, lineWidth: 2)
                            }
                        }
                        .listRowSeparator(.hidden)
                }
            }
            Button(action: refreshPreview) {
                if app.sources.refreshing {
                    ProgressView("Refreshing…")
                } else {
                    Label("Refresh preview", systemImage: "arrow.clockwise")
                }
            }
            .disabled(busy)
        } header: {
            Text("Output preview")
        } footer: {
            Text("Refresh checks the enabled sources without lighting the lenses. Show on G1 also checks them. No background polling.")
        }
    }

    // MARK: - Actions

    private func refreshPreview() {
        Task { await app.sources.refresh(); previewDate = Date() }
    }

    private func setHeadUp(_ action: HeadUpAction?) {
        guard let action else { return }
        app.glance.tiltEnabled = action == .cards
        // Always send: the `0x08` readback has been seen lagging the real mode.
        Task { await session.pushHeadUpMode(action.firmware) }
    }

    private func setAutoBrightness(_ auto: Bool) {
        if auto {
            Task { await session.pushBrightness(level: 0, auto: true) }
        } else {
            // Start from the level auto brightness last reported, so the lenses don't jump.
            if session.brightnessLevel > 0 { manualBrightness = Double(session.brightnessLevel) }
            pushManualBrightness()
        }
    }

    private func pushManualBrightness() {
        let level = Int(manualBrightness)
        Task { await session.pushBrightness(level: level, auto: false) }
    }

    private func syncManualBrightness() {
        if !session.autoBrightness { manualBrightness = Double(session.brightnessLevel) }
    }
}

private struct StatusHero: View {
    let mode: HomeMode
    let detail: String
    let battery: G1BatteryState
    let connected: Bool

    private var tint: Color {
        switch mode {
        case .ready, .showingCards: .green
        case .scanning, .connecting, .sending, .displayInUse: .blue
        case .silent: .indigo
        case .powerSaving, .unconfirmed, .wearUnknown: .orange
        case .bluetoothOff, .bluetoothDenied, .disconnected, .inCase, .notWorn: .gray
        }
    }

    private var charging: Bool {
        connected && (battery.leftCharging || battery.rightCharging || battery.caseCharging)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: mode.symbol)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 52, height: 52)
                    .background(tint.opacity(0.15), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title).font(.title2.bold())
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)

            HStack(spacing: 10) {
                level("Left", battery.leftPercent, charging: battery.leftCharging)
                level("Right", battery.rightPercent, charging: battery.rightCharging)
                level("Case", battery.casePercent, charging: battery.caseCharging)
            }

            Label(ChargingStatus.summary(battery, connected: connected),
                  systemImage: charging ? "bolt.fill" : "bolt.slash")
                .font(.footnote.weight(.medium))
                .foregroundStyle(charging ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
        }
        .padding(.vertical, 8)
    }

    private func level(_ name: String, _ percent: Int?, charging: Bool) -> some View {
        let active = connected && charging
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(name).font(.caption).foregroundStyle(.secondary)
                if active { Image(systemName: "bolt.fill").font(.caption2).foregroundStyle(.green) }
            }
            Text(percent.map { "\($0)%" } ?? "—")
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(connected ? .primary : .secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) battery")
        .accessibilityValue((percent.map { "\($0) percent" } ?? "No reading") + (active ? ", charging" : ""))
    }
}

private struct BoardPreview: View {
    let board: ContextBoard
    let custom: Bool

    var body: some View {
        ZStack {
            Color.black
            if custom, let image = G1CanvasRenderer.snapshotView(ContextBoardView(board: board)),
               let mono = G1CanvasRenderer.makeMonochromeCGImage(
                grayscaleTopDown: G1CanvasRenderer.extractGrayscale(from: image)) {
                Image(decorative: mono, scale: 1).interpolation(.none).resizable().scaledToFit()
                    .colorMultiply(.green)
            } else {
                Text(verbatim: board.text)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .minimumScaleFactor(0.6)
                    .lineLimit(4)
            }
        }
        .aspectRatio(custom ? 576 / 136 : 3.5, contentMode: .fit)
        .padding(10)
        .background(.black, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(board.text)
    }
}
