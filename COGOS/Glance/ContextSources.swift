import CoreLocation
import EventKit
import Observation
import WeatherKit

/// On-demand only. No timer refreshes the deck, and permission prompts are
/// confined to explicit actions on the phone.
@MainActor
@Observable
final class ContextSources {
    private let defaults: UserDefaults
    private let device: G1DeviceSession
    private let fetchStations: (CLLocation) async throws -> [Subway.Station]
    @ObservationIgnored private lazy var location = ContextLocation()
    @ObservationIgnored private lazy var store = EKEventStore()
    private var transit: (stations: [Subway.Station], origin: CLLocation, fetched: Date)?
    private var weather: GlanceCard?
    private var calendar: GlanceCard?
    private(set) var refreshing = false
    private(set) var subwayMessage = ""
    private(set) var calendarMessage = ""
    private(set) var weatherMessage = ""
    private(set) var attribution: WeatherAttribution?

    var subwayEnabled: Bool {
        didSet {
            defaults.set(subwayEnabled, forKey: "context.subway")
            if !subwayEnabled { transit = nil; subwayMessage = "" }
        }
    }
    var weatherEnabled: Bool {
        didSet {
            defaults.set(weatherEnabled, forKey: "context.weather")
            if !weatherEnabled { weather = nil; weatherMessage = ""; attribution = nil }
        }
    }
    var calendarEnabled: Bool {
        didSet {
            defaults.set(calendarEnabled, forKey: "context.calendar")
            if !calendarEnabled { calendar = nil; calendarMessage = "" }
        }
    }
    var pinned: Subway.Stop? {
        didSet {
            defaults.set(pinned.flatMap { try? JSONEncoder().encode($0) }, forKey: "context.stop")
            transit = nil
            subwayMessage = ""
        }
    }
    var stops: [Subway.Stop] { transit?.stations.compactMap(\.stop) ?? [] }

    init(device: G1DeviceSession, defaults: UserDefaults = .standard,
         fetchStations: @escaping (CLLocation) async throws -> [Subway.Station] = Subway.fetch) {
        self.device = device
        self.defaults = defaults
        self.fetchStations = fetchStations
        subwayEnabled = defaults.bool(forKey: "context.subway")
        calendarEnabled = defaults.bool(forKey: "context.calendar")
        weatherEnabled = defaults.bool(forKey: "context.weather")
        pinned = defaults.data(forKey: "context.stop").flatMap { try? JSONDecoder().decode(Subway.Stop.self, from: $0) }
    }

    func requestLocationAccess() { location.requestPermission() }

    func requestCalendarAccess() async {
        if EKEventStore.authorizationStatus(for: .event) != .fullAccess {
            _ = try? await store.requestFullAccessToEvents()
        }
        updateCalendar(now: Date())
    }

    /// Slow providers must not hold an intentional glance open indefinitely.
    /// On timeout use whatever has arrived, without replacing a page mid-read.
    func cardsForDisplay() async -> [GlanceCard] {
        let (finished, signal) = AsyncStream<Void>.makeStream()
        let work = Task {
            await refresh()
            signal.finish()
        }
        let limit = Task {
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            signal.finish()
        }
        for await _ in finished {}
        work.cancel()
        limit.cancel()
        return cards(at: Date())
    }

    /// Keep forecasts and station discovery independent. In particular, a
    /// pinned stop works in a pocket with no location fix or location access.
    func refresh() async {
        guard !refreshing, !Task.isCancelled else { return }
        refreshing = true
        defer { refreshing = false }
        let now = Date()
        updateCalendar(now: now)
        let needsSubway = subwayEnabled && (transit.map { now.timeIntervalSince($0.fetched) >= 30 } ?? true)
        let needsWeather = weatherEnabled && weather?.available(at: now) != true
        guard needsSubway || needsWeather else { return }

        // A pinned lookup must not be delayed by a weather location request.
        let station = pinned?.location
        async let pinnedTrains: Void = updateSubway(ifNeeded: needsSubway && station != nil, origin: station)
        let needsFix = (needsSubway && station == nil) || needsWeather
        let fix = needsFix ? await location.current() : nil
        guard !Task.isCancelled else { return }
        async let trains: Void = updateSubway(ifNeeded: needsSubway && station == nil, origin: fix)
        async let forecast: Void = updateWeather(ifNeeded: needsWeather, fix: fix)
        _ = await (pinnedTrains, trains, forecast)
    }

    /// Recalculate arrival countdowns from absolute times on every open,
    /// including cache hits. A failed refresh never extends an old snapshot.
    func cards(at now: Date) -> [GlanceCard] {
        var cards = [GlanceCard]()
        if subwayEnabled, let transit, now.timeIntervalSince(transit.fetched) < 60,
           pinned != nil || location.authorized,
           let station = transit.stations.first(where: { pinned == nil || $0.id == pinned?.id }),
           let card = station.card(now: now, origin: transit.origin, pinned: pinned != nil) {
            cards.append(card)
        }
        if calendarEnabled, EKEventStore.authorizationStatus(for: .event) == .fullAccess,
           let calendar, calendar.available(at: now) { cards.append(calendar) }
        if weatherEnabled, location.authorized, let weather, weather.available(at: now) { cards.append(weather) }
        cards.append(GlanceCard(id: "context.status", board: .status(now: now, battery: device.battery),
                                expiresAt: now.addingTimeInterval(60)))
        return cards
    }

    private func updateSubway(ifNeeded: Bool, origin: CLLocation?) async {
        guard ifNeeded else { return }
        guard let origin else {
            transit = nil
            subwayMessage = "Allow precise location and refresh on iPhone, or pin a station."
            return
        }
        // Don't send unrelated locations to the NYC-only service.
        guard (40.45...40.95).contains(origin.coordinate.latitude),
              (-74.28 ... -73.68).contains(origin.coordinate.longitude) else {
            transit = nil
            subwayMessage = "Outside NYC subway coverage."
            return
        }
        do {
            let stations = try await fetchStations(origin)
            guard !Task.isCancelled, subwayEnabled else { return }
            let now = Date()
            transit = (stations, origin, now)
            guard let station = stations.first(where: { pinned == nil || $0.id == pinned?.id }) else {
                subwayMessage = "No matching station within 1 km."
                return
            }
            subwayMessage = station.card(now: now, origin: origin, pinned: pinned != nil) == nil
                ? "Station feed is stale." : "N / S are the feed’s two service directions."
        } catch {
            subwayMessage = "Couldn’t refresh subway predictions."
        }
    }

    private func updateCalendar(now: Date) {
        calendar = nil
        guard calendarEnabled else { return }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            calendarMessage = "Allow calendar access on iPhone."
            return
        }
        let end = now.addingTimeInterval(24 * 3600)
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        let events = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.status != .canceled && $0.startDate > now && $0.startDate < end }
            .sorted { $0.startDate < $1.startDate }
        guard let event = events.first else {
            calendarMessage = "No upcoming timed events in the next 24 hours."
            return
        }
        var rows = [ContextBoard.Row("", event.title ?? "Untitled")]
        if let room = event.location, !room.isEmpty { rows.append(.init("Where", room)) }
        rows.append(.init("Until", event.endDate.formatted(date: .omitted, time: .shortened)))
        let title = event.startDate.formatted(.dateTime.weekday().hour().minute())
        calendar = GlanceCard(id: "context.calendar", board: ContextBoard("Next · \(title)", rows: rows),
                              expiresAt: min(event.startDate, now.addingTimeInterval(300)))
        calendarMessage = ""
    }

    private func updateWeather(ifNeeded: Bool, fix: CLLocation?) async {
        guard ifNeeded else { return }
        guard let fix else {
            weatherMessage = "Allow location and refresh on iPhone."
            return
        }
        do {
            let service = WeatherService.shared
            let current = try await service.weather(for: fix, including: .current)
            let credit = try await service.attribution
            guard !Task.isCancelled, weatherEnabled else { return }
            let unit: UnitTemperature = Locale.current.measurementSystem == .us ? .fahrenheit : .celsius
            func temperature(_ value: Measurement<UnitTemperature>) -> String {
                "\(Int(value.converted(to: unit).value.rounded()))\(unit.symbol)"
            }
            let board = ContextBoard("\(temperature(current.temperature)) · \(current.condition.description)", rows: [
                .init("Feels", temperature(current.apparentTemperature)),
                .init("Humidity", current.humidity.formatted(.percent.precision(.fractionLength(0)))),
                .init("", "Apple Weather · \(current.date.formatted(date: .omitted, time: .shortened))")
            ])
            attribution = credit
            weather = GlanceCard(id: "context.weather", board: board,
                                 expiresAt: min(current.date.addingTimeInterval(1800), Date().addingTimeInterval(1800)))
            weatherMessage = weather?.available(at: Date()) == true ? "" : "Weather observation is stale."
        } catch {
            weatherMessage = "Apple Weather unavailable. Check connectivity and WeatherKit signing."
        }
    }
}
