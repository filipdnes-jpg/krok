import Foundation
import CoreLocation

/// Klient pre online cestovný poriadok DPMŽ (www.mybus.dpmz.sk – systém R&G MyBus).
///
/// Používané endpointy (rovnaké ako na webe vyhľadávača):
///  - `/Home/GetMapBusStopList`                 – zoznam zastávok so súradnicami (JSON)
///  - `/Home/GetTimeTableReal?busStopId=<id>`   – najbližšie odchody zo zastávky (XML)
actor MHDService {
    static let shared = MHDService()

    private var stopsCache: [MHDStop]?
    private var stopsCacheDate: Date?

    enum MHDError: LocalizedError {
        case badURL
        case http(Int)
        case unexpectedFormat(String)
        case stopNotFound(String)

        var errorDescription: String? {
            switch self {
            case .badURL: return "Neplatná adresa servera DPMŽ."
            case .http(let code): return "Server DPMŽ vrátil chybu \(code)."
            case .unexpectedFormat(let what): return "Neočakávaný formát dát DPMŽ (\(what))."
            case .stopNotFound(let name): return "Zastávka „\(name)“ sa nenašla v zozname DPMŽ."
            }
        }
    }

    private var baseURL: String {
        UserDefaults.standard.string(forKey: "dpmzBaseURL") ?? "https://www.mybus.dpmz.sk"
    }

    private func request(_ path: String) throws -> URLRequest {
        guard let url = URL(string: baseURL + path) else { throw MHDError.badURL }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue(baseURL + "/", forHTTPHeaderField: "Referer")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 Krok/1.3", forHTTPHeaderField: "User-Agent")
        return req
    }

    /// GET a pri chybe servera (4xx/5xx) ešte POST – niektoré R&G weby volajú tieto adresy cez POST.
    private func fetch(_ path: String) async throws -> Data {
        do {
            return try await fetchOnce(path, method: "GET")
        } catch MHDError.http(let code) where code >= 400 {
            do {
                return try await fetchOnce(path, method: "POST")
            } catch MHDError.http(let code2) {
                throw MHDError.http(code2 == code ? code : code2)
            }
        }
    }

    private func fetchOnce(_ path: String, method: String) async throws -> Data {
        var req = try request(path)
        if method == "POST" {
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = (URLComponents(string: path)?.percentEncodedQuery ?? "").data(using: .utf8)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch let error as URLError where req.url?.scheme == "https" {
            // Niektoré servery DPMŽ bežia len na http – skúsime ešte raz
            guard [.secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                   .cannotConnectToHost, .cannotFindHost].contains(error.code),
                  let httpURL = URL(string: req.url!.absoluteString.replacingOccurrences(of: "https://", with: "http://"))
            else { throw error }
            req.url = httpURL
            (data, response) = try await URLSession.shared.data(for: req)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw MHDError.http(http.statusCode)
        }
        return data
    }

    // MARK: - Diagnostika

    struct ProbeResult { let label: String; let status: Int; let contentType: String; let bytes: Int; let snippet: String }

    /// Surový dopyt na server DPMŽ – pre obrazovku Diagnostika.
    func probe(_ path: String, method: String) async -> ProbeResult {
        let label = "\(method) \(path)"
        do {
            var req = try request(path)
            if method == "POST" {
                req.httpMethod = "POST"
                req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
                req.httpBody = (URLComponents(string: path)?.percentEncodedQuery ?? "").data(using: .utf8)
            }
            let (data, resp) = try await URLSession.shared.data(for: req)
            let http = resp as? HTTPURLResponse
            let text = String(decoding: data.prefix(1500), as: UTF8.self)
            return ProbeResult(label: label, status: http?.statusCode ?? 0,
                               contentType: http?.value(forHTTPHeaderField: "Content-Type") ?? "",
                               bytes: data.count, snippet: text)
        } catch {
            return ProbeResult(label: label, status: -1, contentType: "", bytes: 0, snippet: error.localizedDescription)
        }
    }

    /// Adresy typu „Home/…“ nájdené v úvodnej stránke a jej skriptoch (zisťujeme, ako web naozaj volá server).
    func discoverEndpoints() async -> [String] {
        guard let home = try? await fetchOnce("/", method: "GET") else { return ["(úvodná stránka sa nenačítala)"] }
        var sources = [String(decoding: home, as: UTF8.self)]
        let html = sources[0]
        let srcRegex = try? NSRegularExpression(pattern: "src=\"([^\"]+\\.js[^\"]*)\"")
        let matches = srcRegex?.matches(in: html, range: NSRange(html.startIndex..., in: html)) ?? []
        for m in matches.prefix(12) {
            guard let r = Range(m.range(at: 1), in: html) else { continue }
            var src = String(html[r])
            if src.hasPrefix("http") {
                guard src.contains("dpmz") else { continue }
                if let u = URL(string: src) { src = u.path + (u.query.map { "?" + $0 } ?? "") }
            } else if !src.hasPrefix("/") { src = "/" + src }
            if let js = try? await fetchOnce(src, method: "GET") { sources.append(String(decoding: js, as: UTF8.self)) }
        }
        let epRegex = try? NSRegularExpression(pattern: "/?(Home|Api|api)/[A-Za-z_]+")
        var found = Set<String>()
        for text in sources {
            for m in epRegex?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? [] {
                if let r = Range(m.range, in: text) { found.insert(String(text[r])) }
            }
        }
        return found.sorted()
    }

    // MARK: - Zastávky

    private var cacheFile: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dpmz_stops.json")
    }

    func allStops(forceRefresh: Bool = false) async throws -> [MHDStop] {
        if !forceRefresh, let cached = stopsCache, let date = stopsCacheDate,
           Date().timeIntervalSince(date) < 24 * 3600 {
            return cached
        }
        // Súbor z disku (max. 3 dni starý)
        if !forceRefresh,
           let attrs = try? FileManager.default.attributesOfItem(atPath: cacheFile.path),
           let mod = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(mod) < 3 * 24 * 3600,
           let data = try? Data(contentsOf: cacheFile),
           let stops = try? Self.parseStops(data), !stops.isEmpty {
            stopsCache = stops
            stopsCacheDate = mod
            return stops
        }
        do {
            var data = Data()
            var stops: [MHDStop] = []
            var lastError: Error = MHDError.unexpectedFormat("zoznam zastávok")
            for path in ["/Home/GetMapBusStopList", "/Home/GetMapBusStopList?q=&ttId=0"] {
                do {
                    data = try await fetch(path)
                    stops = try Self.parseStops(data)
                    if !stops.isEmpty { break }
                } catch { lastError = error }
            }
            if stops.isEmpty { throw lastError }
            guard !stops.isEmpty else { throw MHDError.unexpectedFormat("prázdny zoznam zastávok") }
            try? data.write(to: cacheFile)
            stopsCache = stops
            stopsCacheDate = Date()
            return stops
        } catch {
            // Ak sieť zlyhá, použijeme aj starší súbor
            if let data = try? Data(contentsOf: cacheFile), let stops = try? Self.parseStops(data), !stops.isEmpty {
                stopsCache = stops
                stopsCacheDate = Date()
                return stops
            }
            throw error
        }
    }

    /// Formát: `[[id, "Názov", "číslo", typ, lon, lat, ...], ...]`
    static func parseStops(_ data: Data) throws -> [MHDStop] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [Any] else {
            throw MHDError.unexpectedFormat("zoznam zastávok nie je pole")
        }
        var result: [MHDStop] = []
        for item in root {
            guard let arr = item as? [Any], arr.count >= 3 else { continue }
            guard let id = Self.int(arr[0]), let name = arr[1] as? String else { continue }
            let number = (arr[2] as? String) ?? Self.int(arr[2]).map { String($0) } ?? ""
            // Súradnice hľadáme podľa rozsahu (Slovensko: lat ~47.7–49.7, lon ~16.8–22.6)
            var lat: Double?
            var lon: Double?
            for value in arr.dropFirst(3) {
                guard let v = Self.double(value) else { continue }
                if lat == nil, (45.0...55.0).contains(v) { lat = v; continue }
                if lon == nil, (15.0...25.0).contains(v) { lon = v; continue }
            }
            guard let la = lat, let lo = lon else { continue }
            result.append(MHDStop(id: id, name: name.trimmingCharacters(in: .whitespaces),
                                  number: number,
                                  coordinate: CLLocationCoordinate2D(latitude: la, longitude: lo)))
        }
        return result
    }

    private static func int(_ any: Any) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    private static func double(_ any: Any) -> Double? {
        if let d = any as? Double { return d }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s.replacingOccurrences(of: ",", with: ".")) }
        return nil
    }

    /// Všetky nástupištia so zadaným názvom.
    func stops(named name: String) async throws -> [MHDStop] {
        let all = try await allStops()
        let key = name.folded
        let exact = all.filter { $0.name.folded == key }
        if !exact.isEmpty { return exact }
        let partial = all.filter { $0.name.folded.hasPrefix(key) || $0.name.folded.contains(key) }
        if partial.isEmpty { throw MHDError.stopNotFound(name) }
        return partial
    }

    /// Najbližšie zastávky (zoskupené podľa názvu), zoradené podľa vzdialenosti.
    func nearestStopGroups(to location: CLLocation, limit: Int = 4) async throws -> [(name: String, platforms: [MHDStop], distance: Double)] {
        let all = try await allStops()
        let sorted = all.map { ($0, $0.location.distance(from: location)) }.sorted { $0.1 < $1.1 }
        var groups: [(name: String, platforms: [MHDStop], distance: Double)] = []
        var seen = Set<String>()
        for (stop, dist) in sorted {
            let key = stop.name.folded
            if seen.contains(key) { continue }
            seen.insert(key)
            // všetky nástupištia s rovnakým menom do 400 m
            let platforms = all.filter { $0.name.folded == key && $0.location.distance(from: stop.location) < 400 }
            groups.append((stop.name, platforms, dist))
            if groups.count >= limit { break }
        }
        return groups
    }

    // MARK: - Odchody

    func departures(for stop: MHDStop) async throws -> [MHDDeparture] {
        let fetchedAt = Date()
        let data = try await fetch("/Home/GetTimeTableReal?busStopId=\(stop.id)")
        let parser = TimeTableRealParser(data: data)
        guard parser.parse() else {
            throw MHDError.unexpectedFormat("tabuľa odchodov")
        }
        return parser.rows.compactMap { row -> MHDDeparture? in
            guard let line = row.route["nr"] ?? row.route["line"] ?? row.route["n"] else { return nil }
            let dir = row.route["dir"] ?? row.route["d"] ?? ""
            var time: Date?
            if let s = row.departure["s"], let secs = Double(s) {
                time = fetchedAt.addingTimeInterval(secs)
            } else if let t = row.departure["t"] ?? row.departure["time"] {
                time = Self.dateFromClock(t, reference: fetchedAt)
            }
            guard let when = time else { return nil }
            var attrs = row.departure
            for (k, v) in row.route { attrs["route." + k] = v }
            return MHDDeparture(stopId: stop.id, stopName: stop.name, line: line, direction: dir,
                                time: when, isRealtime: row.departure["m"] == "1",
                                attributes: attrs)
        }
        .sorted { $0.time < $1.time }
    }

    func departures(for stops: [MHDStop]) async -> (deps: [MHDDeparture], errors: [Error]) {
        await withTaskGroup(of: Result<[MHDDeparture], Error>.self) { group in
            for stop in stops {
                group.addTask { do { return .success(try await self.departures(for: stop)) } catch { return .failure(error) } }
            }
            var all: [MHDDeparture] = []
            var errors: [Error] = []
            for await r in group {
                switch r {
                case .success(let d): all.append(contentsOf: d)
                case .failure(let e): errors.append(e)
                }
            }
            return (all.sorted { $0.time < $1.time }, errors)
        }
    }

    static func dateFromClock(_ hhmm: String, reference: Date) -> Date? {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: reference)
        comps.hour = parts[0] % 24
        comps.minute = parts[1]
        guard var date = cal.date(from: comps) else { return nil }
        if date < reference.addingTimeInterval(-3600) { date = cal.date(byAdding: .day, value: 1, to: date) ?? date }
        return date
    }

    // MARK: - Spoje medzi dvoma zastávkami

    /// Vytvorí spoje MHD z `origin` na `target`.
    /// 1. Presné párovanie – rovnaký spoj (kurz/ID) na oboch tabuliach.
    /// 2. Inak – rovnaká linka a smer na cieľovej zastávke, najbližšie k očakávanej dobe jazdy.
    /// 3. Ak je cieľ konečnou linky – odhad podľa nastavenej doby jazdy.
    static func connections(originDeps: [MHDDeparture], targetDeps: [MHDDeparture],
                            targetName: String, earliest: Date, rideMinutes: Int) -> [MHDConnection] {
        let courseKeys = ["id", "k", "kurs", "course", "c", "kid", "trip"]
        let targetKey = targetName.folded
        var result: [MHDConnection] = []

        for d in originDeps where d.time >= earliest {
            let sameLine = targetDeps.filter { $0.line == d.line && $0.time > d.time.addingTimeInterval(60) && $0.time < d.time.addingTimeInterval(75 * 60) }

            // 1) presné párovanie podľa ID spoja
            var exact: MHDDeparture?
            for key in courseKeys {
                guard let v = d.attributes[key], !v.isEmpty, v != "0" else { continue }
                if let m = sameLine.first(where: { $0.attributes[key] == v }) { exact = m; break }
            }
            if let m = exact {
                result.append(MHDConnection(line: d.line, direction: d.direction, fromStop: d.stopName, toStop: m.stopName,
                                            departure: d.time, arrival: m.time, arrivalEstimated: false, isRealtime: d.isRealtime))
                continue
            }

            // 3) cieľ je konečná linky
            let dirKey = d.direction.folded
            if !dirKey.isEmpty && (dirKey.contains(targetKey) || targetKey.contains(dirKey)) {
                result.append(MHDConnection(line: d.line, direction: d.direction, fromStop: d.stopName, toStop: targetName,
                                            departure: d.time, arrival: d.time.addingTimeInterval(Double(rideMinutes) * 60),
                                            arrivalEstimated: true, isRealtime: d.isRealtime))
                continue
            }

            // 2) rovnaká linka + smer, najbližšie k očakávanej jazde
            let candidates = sameLine.filter { $0.direction.folded == d.direction.folded }
            guard !candidates.isEmpty else { continue }   // linka na cieľ nejde
            let expected = d.time.addingTimeInterval(Double(rideMinutes) * 60)
            if let best = candidates.min(by: { abs($0.time.timeIntervalSince(expected)) < abs($1.time.timeIntervalSince(expected)) }),
               abs(best.time.timeIntervalSince(expected)) < 12 * 60 {
                result.append(MHDConnection(line: d.line, direction: d.direction, fromStop: d.stopName, toStop: best.stopName,
                                            departure: d.time, arrival: best.time, arrivalEstimated: true, isRealtime: d.isRealtime))
            }
        }

        // Odstránenie duplicít (rovnaká linka v rovnakom čase z viacerých nástupíšť)
        var seen = Set<String>()
        return result
            .sorted { $0.departure < $1.departure }
            .filter { c in
                let key = "\(c.line)|\(Int(c.departure.timeIntervalSince1970 / 60))"
                return seen.insert(key).inserted
            }
    }
}

// MARK: - XML parser tabule odchodov

/// Štruktúra (R&G): `<Schedules><Stop name=".."><Day ..><R nr="4" dir="Hájik"><S s="123" t="15:42" .../></R></Day></Stop></Schedules>`
final class TimeTableRealParser: NSObject, XMLParserDelegate {
    struct Row { var route: [String: String]; var departure: [String: String] }

    private let parser: XMLParser
    private var currentRoute: [String: String] = [:]
    private(set) var rows: [Row] = []

    init(data: Data) {
        parser = XMLParser(data: data)
        super.init()
        parser.delegate = self
    }

    func parse() -> Bool { parser.parse() || !rows.isEmpty }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName.lowercased() {
        case "r": currentRoute = attributeDict
        case "s": rows.append(Row(route: currentRoute, departure: attributeDict))
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName.lowercased() == "r" { currentRoute = [:] }
    }
}
