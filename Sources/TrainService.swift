import Foundation

/// Vlaky cez verejné MOTIS API (Transitous) – dáta ŽSR (GTFS, CC0) vrátane meškaní (GTFS-RT).
///
/// Pre dvojicu staníc stiahneme odchody z východiskovej stanice a príchody do cieľovej
/// a spárujeme ich podľa `tripId`. Vďaka tomu vidno všetky vlaky (Os aj R),
/// aj keď rýchlik odchádza neskôr a príde skôr.
actor TrainService {
    static let shared = TrainService()

    enum TrainError: LocalizedError {
        case badURL
        case http(Int)
        case stationNotFound(String)
        var errorDescription: String? {
            switch self {
            case .badURL: return "Neplatná adresa servera s vlakmi."
            case .http(let c): return "Server s vlakmi vrátil chybu \(c)."
            case .stationNotFound(let n): return "Stanica „\(n)“ sa nenašla."
            }
        }
    }

    private var baseURL: String {
        UserDefaults.standard.string(forKey: "motisBaseURL") ?? "https://api.transitous.org"
    }

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem], as type: T.Type) async throws -> T {
        guard var comps = URLComponents(string: baseURL + path) else { throw TrainError.badURL }
        comps.queryItems = query
        guard let url = comps.url else { throw TrainError.badURL }
        var req = URLRequest(url: url, timeoutInterval: 25)
        // Transitous žiada identifikáciu aplikácie
        req.setValue("CestaDomov/1.0 (osobna iOS aplikacia; Zilina-Cadca)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw TrainError.http(http.statusCode)
        }
        return try MotisDate.decoder.decode(T.self, from: data)
    }

    // MARK: - Stanice

    private struct GeocodeMatch: Decodable {
        let type: String?
        let name: String
        let id: String?
        let lat: Double?
        let lon: Double?
    }

    func stationId(for name: String) async throws -> String {
        let cacheKey = "motisStation.\(name.folded)"
        if let cached = UserDefaults.standard.string(forKey: cacheKey) { return cached }
        let matches = try await get("/api/v1/geocode",
                                    query: [URLQueryItem(name: "text", value: name),
                                            URLQueryItem(name: "type", value: "STOP"),
                                            URLQueryItem(name: "language", value: "sk")],
                                    as: [GeocodeMatch].self)
        let stops = matches.filter { ($0.type ?? "STOP").uppercased() == "STOP" && $0.id != nil }
        // Slovensko: obmedzíme sa na približný rozsah súradníc
        let inSK = stops.filter { m in
            guard let la = m.lat, let lo = m.lon else { return true }
            return (47.5...49.7).contains(la) && (16.8...22.7).contains(lo)
        }
        let key = name.folded
        let pick = inSK.first(where: { $0.name.folded == key })
            ?? inSK.first(where: { $0.name.folded.hasPrefix(key) })
            ?? inSK.first
            ?? stops.first
        guard let id = pick?.id else { throw TrainError.stationNotFound(name) }
        UserDefaults.standard.set(id, forKey: cacheKey)
        return id
    }

    func clearStationCache() {
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("motisStation.") {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: - Odchody / príchody

    private struct StopTimesResponse: Decodable {
        let stopTimes: [StopTime]
    }

    private struct StopTime: Decodable {
        let place: Place
        let mode: String?
        let realTime: Bool?
        let headsign: String?
        let tripId: String
        let routeShortName: String?
        let displayName: String?
        let agencyName: String?
        let cancelled: Bool?
        let tripCancelled: Bool?
    }

    private struct Place: Decodable {
        let name: String
        let stopId: String?
        let arrival: Date?
        let departure: Date?
        let scheduledArrival: Date?
        let scheduledDeparture: Date?
        let track: String?
        let scheduledTrack: String?
    }

    private func stopTimes(stopId: String, time: Date, arrivals: Bool, count: Int) async throws -> [StopTime] {
        let q = [URLQueryItem(name: "stopId", value: stopId),
                 URLQueryItem(name: "time", value: MotisDate.iso.string(from: time)),
                 URLQueryItem(name: "arriveBy", value: arrivals ? "true" : "false"),
                 URLQueryItem(name: "n", value: String(count))]
        // Novšie verzie API majú v5; ak by zlyhala, skúsime staršie
        var lastError: Error = TrainError.badURL
        for version in ["v5", "v4", "v1"] {
            do {
                return try await get("/api/\(version)/stoptimes", query: q, as: StopTimesResponse.self).stopTimes
            } catch TrainError.http(let code) where code == 404 || code == 400 {
                lastError = TrainError.http(code)
                continue
            }
        }
        throw lastError
    }

    /// Vlaky z `from` do `to` s odchodom najskôr o `earliest`.
    func trains(from: String, to: String, earliest: Date, limit: Int) async throws -> [TrainConnection] {
        async let fromIdTask = stationId(for: from)
        async let toIdTask = stationId(for: to)
        let (fromId, toId) = try await (fromIdTask, toIdTask)

        // Žilina je veľký uzol – potrebujeme veľa odchodov, aby sme pokryli niekoľko hodín
        async let depsTask = stopTimes(stopId: fromId, time: earliest.addingTimeInterval(-5 * 60), arrivals: false, count: 100)
        async let arrsTask = stopTimes(stopId: toId, time: earliest, arrivals: true, count: 40)
        let (deps, arrs) = try await (depsTask, arrsTask)

        var arrivalByTrip: [String: StopTime] = [:]
        for a in arrs where arrivalByTrip[a.tripId] == nil { arrivalByTrip[a.tripId] = a }

        var result: [TrainConnection] = []
        for d in deps {
            if d.cancelled == true || d.tripCancelled == true { continue }
            guard let a = arrivalByTrip[d.tripId], a.cancelled != true else { continue }
            guard let schedDep = d.place.scheduledDeparture ?? d.place.departure,
                  let schedArr = a.place.scheduledArrival ?? a.place.arrival else { continue }
            let dep = d.place.departure ?? schedDep
            let arr = a.place.arrival ?? schedArr
            guard arr > dep, dep >= earliest.addingTimeInterval(-60) else { continue }

            let name = Self.trainName(d)
            result.append(TrainConnection(
                tripId: d.tripId,
                name: name,
                category: Self.category(from: name, mode: d.mode),
                headsign: d.headsign ?? "",
                fromName: d.place.name,
                toName: a.place.name,
                scheduledDeparture: schedDep,
                departure: dep,
                scheduledArrival: schedArr,
                arrival: arr,
                track: d.place.track ?? d.place.scheduledTrack,
                isRealtime: d.realTime ?? false))
        }
        // Duplicity (rovnaký vlak cez viac nástupíšť)
        var seen = Set<String>()
        return result
            .sorted { $0.departure < $1.departure }
            .filter { seen.insert($0.tripId).inserted }
            .prefix(limit)
            .map { $0 }
    }

    private static func trainName(_ st: StopTime) -> String {
        if let dn = st.displayName, !dn.isEmpty { return dn }
        if let rs = st.routeShortName, !rs.isEmpty { return rs }
        return st.headsign ?? "Vlak"
    }

    static func category(from name: String, mode: String?) -> String {
        if let m = mode?.uppercased(), m == "BUS" || m == "COACH" { return "NAD" }
        let letters = name.prefix { $0.isLetter }
        let cat = String(letters)
        return cat.isEmpty ? "Vlak" : cat
    }
}

// MARK: - Dátumy

enum MotisDate {
    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            if let date = isoFrac.date(from: s) ?? iso.date(from: s) { return date }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Neplatný dátum: \(s)")
        }
        return d
    }()
}
