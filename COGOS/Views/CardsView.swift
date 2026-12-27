import SwiftUI
import WeatherKit

struct CardsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @State private var previewDate = Date()

    var body: some View {
        @Bindable var sources = app.sources
        @Bindable var glance = app.glance
        let cards = sources.cards(at: previewDate)
        let busy = glance.isOpen || sources.refreshing
        Form {
            Section {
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
                        .disabled(!app.display.canShowGlance || sources.refreshing)
                }
                if app.display.canShowGlance || glance.isOpen {
                    Text(glance.status).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Connect and wear your glasses, then clear any lab display.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section {
                ForEach(cards) { card in
                    if let board = card.board {
                        BoardPreview(board: board, custom: glance.customBoards && !app.display.policy.conservingPower)
                            .overlay {
                                if glance.selection?.card.id == card.id {
                                    RoundedRectangle(cornerRadius: 12).stroke(.green, lineWidth: 2)
                                }
                            }
                            .listRowSeparator(.hidden)
                    }
                }
                Button {
                    Task { await sources.refresh(); previewDate = Date() }
                } label: {
                    if sources.refreshing {
                        ProgressView("Refreshing…")
                    } else {
                        Label("Refresh preview", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(busy)
            } header: {
                Text("Deck preview")
            } footer: {
                Text("Refresh checks the enabled sources without lighting the lenses. Show also checks them on demand. No background polling.")
            }

            Section {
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
                                    Task { await sources.refresh(); previewDate = Date() }
                                }
                            }
                        }
                    }
                    if !sources.subwayMessage.isEmpty { Text(sources.subwayMessage).font(.footnote) }
                }
            } footer: {
                Text("Refresh near a station to see both directions and pin a stop for use with your phone locked. WTFT receives the station’s coordinates or your location rounded to about a block.")
            }
            .disabled(busy)

            Section {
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

            Section {
                Toggle("Custom monochrome boards", isOn: $glance.customBoards)
                Toggle("Show on head-up", isOn: $glance.tiltEnabled)
                Toggle("Headphone gestures", isOn: $glance.gesturesEnabled)
            } header: {
                Text("On the glasses")
            } footer: {
                Text("Custom boards take longer to transfer. Power saving uses fast text. For head-up, select Suppress under Protocol. With compatible headphones, nod for next or shake to close.")
            }
            .disabled(busy)
        }
        .navigationTitle("Cards")
        .onAppear { previewDate = Date() }
        .onChange(of: phase) { _, value in
            if value == .active { previewDate = Date() }
        }
        .onChange(of: sources.refreshing) { _, _ in previewDate = Date() }
        // Expire the visible preview locally. Never wake a source or write BLE.
        .task(id: cards.map(\.expiresAt)) {
            guard phase == .active, let expiry = cards.map(\.expiresAt).min() else { return }
            do { try await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow))) } catch { return }
            previewDate = Date()
        }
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
