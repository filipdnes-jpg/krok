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
        req.setValue("Krok/1.3 (osobna iOS aplikacia; Zilina-Cadca)", forHTTPHeaderField: "User-Agent")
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
        let modes: [String]?

        enum CodingKeys: String, CodingKey { case type, name, id, lat, lon, modes }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = try? c.decodeIfPresent(String.self, forKey: .type)
            name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
            id = try? c.decodeIfPresent(String.self, forKey: .id)
            lat = try? c.decodeIfPresent(Double.self, forKey: .lat)
            lon = try? c.decodeIfPresent(Double.self, forKey: .lon)
            modes = try? c.decodeIfPresent([String].self, forKey: .modes)
        }

        var isRail: Bool {
            guard let m = modes else { return false }
            return m.contains { $0.uppercased().contains("RAIL") || ["LONG_DISTANCE", "SUBURBAN"].contains($0.uppercased()) }
        }
    }

    private func geocode(_ name: String) async throws -> [GeocodeMatch] {
        try await get("/api/v1/geocode",
                      query: [URLQueryItem(name: "text", value: name),
                              URLQueryItem(name: "type", value: "STOP"),
                              URLQueryItem(name: "language", value: "sk")],
                      as: [GeocodeMatch].self)
    }

    func stationId(for name: String) async throws -> String {
        let cacheKey = "motisStation2.\(name.folded)"
        if let cached = UserDefaults.standard.string(forKey: cacheKey) { return cached }
        let matches = try await geocode(name)
        let stops = matches.filter { ($0.type ?? "STOP").uppercased() == "STOP" && $0.id != nil }
        // Slovensko: obmedzíme sa na približný rozsah súradníc
        let inSK = stops.filter { m in
            guard let la = m.lat, let lo = m.lon else { return true }
            return (47.5...49.7).contains(la) && (16.8...22.7).contains(lo)
        }
        let key = name.folded
        // Najprv železničná zastávka (ak API vracia druhy dopravy), potom podľa názvu
        let rail = inSK.filter { $0.isRail }
        let pick = rail.first(where: { $0.name.folded == key })
            ?? rail.first(where: { $0.name.folded.hasPrefix(key) })
            ?? inSK.first(where: { $0.name.folded == key })
            ?? inSK.first(where: { $0.name.folded.hasPrefix(key) })
            ?? inSK.first
            ?? stops.first
        guard let id = pick?.id else { throw TrainError.stationNotFound(name) }
        UserDefaults.standard.set(id, forKey: cacheKey)
        return id
    }

    func clearStationCache() {
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("motisStation") {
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
        // Záloha: ak spárovanie nič nenašlo, skúsime vyhľadávanie spojenia (/plan)
        if result.isEmpty {
            result = (try? await planTrains(fromId: fromId, toId: toId, earliest: earliest)) ?? []
        }
        // Duplicity (rovnaký vlak cez viac nástupíšť)
        var seen = Set<String>()
        return result
            .sorted { $0.departure < $1.departure }
            .filter { seen.insert($0.tripId).inserted }
            .prefix(limit)
            .map { $0 }
    }

    // MARK: - Záloha cez /plan (priame spoje bez prestupu)

    private struct PlanResponse: Decodable { let itineraries: [Itinerary] }
    private struct Itinerary: Decodable { let legs: [Leg] }
    private struct Leg: Decodable {
        let mode: String
        let from: Place
        let to: Place
        let realTime: Bool?
        let tripId: String?
        let routeShortName: String?
        let displayName: String?
        let headsign: String?
    }

    private func planTrains(fromId: String, toId: String, earliest: Date) async throws -> [TrainConnection] {
        let q = [URLQueryItem(name: "fromPlace", value: fromId),
                 URLQueryItem(name: "toPlace", value: toId),
                 URLQueryItem(name: "time", value: MotisDate.iso.string(from: earliest))]
        var lastError: Error = TrainError.badURL
        for version in ["v5", "v4", "v1"] {
            do {
                let plan = try await get("/api/\(version)/plan", query: q, as: PlanResponse.self)
                return plan.itineraries.compactMap { it -> TrainConnection? in
                    let transit = it.legs.filter { $0.mode.uppercased() != "WALK" }
                    guard transit.count == 1, let l = transit.first else { return nil }
                    guard let sd = l.from.scheduledDeparture ?? l.from.departure,
                          let sa = l.to.scheduledArrival ?? l.to.arrival else { return nil }
                    let name = l.displayName ?? l.routeShortName ?? l.headsign ?? "Vlak"
                    return TrainConnection(tripId: l.tripId ?? UUID().uuidString, name: name,
                                           category: Self.category(from: name, mode: l.mode),
                                           headsign: l.headsign ?? "", fromName: l.from.name, toName: l.to.name,
                                           scheduledDeparture: sd, departure: l.from.departure ?? sd,
                                           scheduledArrival: sa, arrival: l.to.arrival ?? sa,
                                           track: l.from.track ?? l.from.scheduledTrack, isRealtime: l.realTime ?? false)
                }
            } catch TrainError.http(let code) where code == 404 || code == 400 {
                lastError = TrainError.http(code)
            }
        }
        throw lastError
    }

    // MARK: - Diagnostika

    /// Textový výpis toho, čo vracia Transitous – na obrazovku Diagnostika.
    func diagnostics(from: String, to: String) async -> String {
        var out: [String] = []
        let f = DateFormatter(); f.dateFormat = "d.M. H:mm"
        var ids: [String: String] = [:]
        for name in [from, to] {
            do {
                let m = try await geocode(name)
                out.append("GEOCODE „\(name)“: \(m.count) výsledkov")
                for x in m.prefix(6) {
                    out.append("  · \(x.type ?? "?") | \(x.name) | \(x.id ?? "-") | \(x.modes?.joined(separator: ",") ?? "modes=nil") | \(x.lat.map { String(format: "%.4f", $0) } ?? "?"),\(x.lon.map { String(format: "%.4f", $0) } ?? "?")")
                }
                UserDefaults.standard.removeObject(forKey: "motisStation2.\(name.folded)")
                let id = try await stationId(for: name)
                ids[name] = id
                out.append("  → vybraté ID: \(id)")
            } catch {
                out.append("GEOCODE „\(name)“: CHYBA \(error.localizedDescription) \(error)")
            }
        }
        guard let fromId = ids[from], let toId = ids[to] else { return out.joined(separator: "\n") }
        let now = Date()
        do {
            let deps = try await stopTimes(stopId: fromId, time: now, arrivals: false, count: 100)
            out.append("ODCHODY \(from): \(deps.count)")
            for d in deps.prefix(6) {
                out.append("  · \(d.place.departure.map { f.string(from: $0) } ?? "?") \(Self.trainName(d)) → \(d.headsign ?? "") [\(d.mode ?? "?")] trip=\(d.tripId.prefix(40))")
            }
            let arrs = try await stopTimes(stopId: toId, time: now, arrivals: true, count: 40)
            out.append("PRÍCHODY \(to): \(arrs.count)")
            for a in arrs.prefix(6) {
                out.append("  · \(a.place.arrival.map { f.string(from: $0) } ?? "?") \(Self.trainName(a)) [\(a.mode ?? "?")] trip=\(a.tripId.prefix(40))")
            }
            let common = Set(deps.map(\.tripId)).intersection(arrs.map(\.tripId))
            out.append("SPOLOČNÉ tripId: \(common.count)")
        } catch {
            out.append("STOPTIMES: CHYBA \(error.localizedDescription) \(error)")
        }
        do {
            let p = try await planTrains(fromId: fromId, toId: toId, earliest: now)
            out.append("PLAN (priame): \(p.count)")
            for t in p.prefix(4) { out.append("  · \(f.string(from: t.departure)) \(t.name) → \(f.string(from: t.arrival))") }
        } catch {
            out.append("PLAN: CHYBA \(error.localizedDescription) \(error)")
        }
        return out.joined(separator: "\n")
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
