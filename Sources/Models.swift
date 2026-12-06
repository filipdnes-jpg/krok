import Foundation
import CoreLocation

// MARK: - Smer cesty

enum TripDirection: String, CaseIterable, Identifiable {
    case home      // UNIZA / Žilina  -> Čadca
    case uniza     // Čadca -> Žilina -> Fatranská
    case predmestska // Žilina (MHD) alebo Čadca (vlak + MHD) -> Predmestská

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Domov"
        case .uniza: return "UNIZA"
        case .predmestska: return "Predmestská"
        }
    }

    var subtitle: String {
        switch self {
        case .home: return "MHD → Žilina → vlak do Čadce"
        case .uniza: return "Vlak z Čadce → MHD na Fatranskú"
        case .predmestska: return "Zo Žiliny MHD, z Čadce vlak + MHD"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .uniza: return "graduationcap.fill"
        case .predmestska: return "mappin.and.ellipse"
        }
    }
}

// MARK: - MHD

struct MHDStop: Identifiable, Hashable {
    let id: Int
    let name: String
    let number: String
    let coordinate: CLLocationCoordinate2D

    static func == (lhs: MHDStop, rhs: MHDStop) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var location: CLLocation { CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude) }
}

/// Jeden odchod z tabule zastávky (DPMŽ).
struct MHDDeparture: Identifiable, Hashable {
    let id = UUID()
    let stopId: Int
    let stopName: String
    let line: String
    let direction: String
    let time: Date
    let isRealtime: Bool
    /// Všetky atribúty elementu odchodu – pre párovanie spojov medzi zastávkami.
    let attributes: [String: String]
}

/// Spoj MHD z výstupnej zastávky na cieľovú zastávku.
struct MHDConnection: Identifiable, Hashable {
    let id = UUID()
    let line: String
    let direction: String
    let fromStop: String
    let toStop: String
    let departure: Date
    let arrival: Date
    /// true = príchod je odhadnutý (nepodarilo sa spárovať ten istý spoj na cieľovej zastávke)
    let arrivalEstimated: Bool
    let isRealtime: Bool
}

// MARK: - Vlaky

struct TrainConnection: Identifiable, Hashable {
    var id: String { tripId + "@" + String(scheduledDeparture.timeIntervalSince1970) }
    let tripId: String
    let name: String           // napr. "Os 3112", "R 610 Kysucan"
    let category: String       // Os, R, REX, Ex, EC, IC, RJ, LE ...
    let headsign: String
    let fromName: String
    let toName: String
    let scheduledDeparture: Date
    let departure: Date
    let scheduledArrival: Date
    let arrival: Date
    let track: String?
    let isRealtime: Bool

    var departureDelayMin: Int { Int((departure.timeIntervalSince(scheduledDeparture) / 60).rounded()) }
    var arrivalDelayMin: Int { Int((arrival.timeIntervalSince(scheduledArrival) / 60).rounded()) }
    var durationMin: Int { Int((arrival.timeIntervalSince(departure) / 60).rounded()) }

    var isFast: Bool { !["Os", "Sp"].contains(category) }
}

// MARK: - Výsledok plánovania

struct TrainOption: Identifiable {
    var id: String { train.id }
    let train: TrainConnection
    /// Posledný spoj MHD, ktorým ešte stihneš tento vlak (pri smere Domov).
    let feederMHD: MHDConnection?
    /// Prvý spoj MHD po príchode vlaku (pri smere UNIZA).
    let onwardMHD: MHDConnection?
    /// Vlak má najskorší príchod do cieľa.
    var isFastestArrival: Bool = false
    /// Vlaky, ktoré tento vlak predbehne (odchádza neskôr, ale príde skôr).
    var overtakes: [TrainConnection] = []
    /// Tento vlak je predbehnutý iným (ide skôr, ale príde neskôr).
    var overtakenBy: TrainConnection? = nil
}

struct PlanResult {
    var direction: TripDirection
    var leaveTime: Date
    var originStop: MHDStop?
    var walkMinutes: Int?
    var mhd: [MHDConnection] = []
    var trains: [TrainOption] = []
    var warnings: [String] = []
    /// Cieľová zastávka MHD (Železničná stanica / Fatranská / Predmestská).
    var targetStopName: String = ""
    /// true = cesta iba MHD po Žiline (bez vlaku).
    var cityOnly = false
    var generatedAt = Date()
}
