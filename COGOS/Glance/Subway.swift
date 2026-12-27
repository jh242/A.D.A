import CoreLocation
import Foundation

enum Subway {
    /// Only a user-selected station is persisted, never the phone's location.
    struct Stop: Codable, Identifiable, Equatable {
        let id: String
        let name: String
        let latitude: Double
        let longitude: Double

        var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
    }

    struct Arrival: Decodable {
        let route: String
        let time: Date
    }

    struct Station: Decodable {
        let id: String
        let name: String
        let location: [Double]
        let N: [Arrival]
        let S: [Arrival]
        let last_update: Date

        var stop: Stop? {
            guard location.count == 2, !name.isEmpty, !id.isEmpty,
                  CLLocationCoordinate2DIsValid(.init(latitude: location[0], longitude: location[1])) else { return nil }
            return Stop(id: id, name: name, latitude: location[0], longitude: location[1])
        }

        func card(now: Date, origin: CLLocation, pinned: Bool) -> GlanceCard? {
            guard let stop, last_update <= now.addingTimeInterval(60) else { return nil }
            let expiry = last_update.addingTimeInterval(180)
            guard expiry > now else { return nil }
            var deadline = min(now.addingTimeInterval(60), expiry)
            func arrivals(_ list: [Arrival]) -> String {
                let upcoming = list.filter { $0.time > now && !$0.route.isEmpty }
                    .sorted { $0.time < $1.time }.prefix(3)
                guard !upcoming.isEmpty else { return "No predictions" }
                return upcoming.map { arrival in
                    deadline = min(deadline, arrival.time)
                    let minutes = Int(arrival.time.timeIntervalSince(now) / 60)
                    return "\(arrival.route) \(minutes == 0 ? "<1" : String(minutes))m"
                }.joined(separator: "   ")
            }
            let place = pinned ? "Pinned" : "\(Int(stop.location.distance(from: origin).rounded())) m"
            let board = ContextBoard(name, rows: [
                .init("N", arrivals(N)),
                .init("S", arrivals(S)),
                .init(place, "As of \(last_update.formatted(date: .omitted, time: .shortened))")
            ])
            return GlanceCard(id: "context.subway", board: board, expiresAt: deadline)
        }
    }

    private struct Response: Decodable { let data: [Station] }

    static func decode(_ data: Data, near origin: CLLocation) throws -> [Station] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Response.self, from: data).data.compactMap { station -> (Station, Double)? in
            guard let stop = station.stop else { return nil }
            let distance = stop.location.distance(from: origin)
            guard distance <= 1_000 else { return nil }
            return (station, distance)
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    static func fetch(near origin: CLLocation) async throws -> [Station] {
        let coordinate = origin.coordinate
        // About a city block of precision is sufficient to discover stops.
        let url = URL(string: "https://api.wheresthefuckingtrain.com/by-location")!.appending(queryItems: [
            URLQueryItem(name: "lat", value: String((coordinate.latitude * 1000).rounded() / 1000)),
            URLQueryItem(name: "lon", value: String((coordinate.longitude * 1000).rounded() / 1000))
        ])
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try decode(data, near: origin)
    }
}
