import Foundation
import SwiftUI

/// Nastavenia aplikácie (uložené v UserDefaults).
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let d = UserDefaults.standard

    // Názvy zastávok MHD (tak, ako ich píše DPMŽ)
    @Published var stationStopName: String { didSet { d.set(stationStopName, forKey: "stationStopName") } }
    @Published var unizaStopName: String { didSet { d.set(unizaStopName, forKey: "unizaStopName") } }
    @Published var predmestskaStopName: String { didSet { d.set(predmestskaStopName, forKey: "predmestskaStopName") } }

    // Železničné stanice (hľadané cez Transitous)
    @Published var trainFrom: String { didSet { d.set(trainFrom, forKey: "trainFrom") } }
    @Published var trainTo: String { didSet { d.set(trainTo, forKey: "trainTo") } }

    /// Minúty od príchodu MHD na Železničnú stanicu po odchod vlaku (prestup, nástupište).
    @Published var transferMinutes: Int { didSet { d.set(transferMinutes, forKey: "transferMinutes") } }
    /// Odhad jazdy MHD, ak sa nepodarí zistiť presný príchod.
    @Published var defaultRideMinutes: Int { didSet { d.set(defaultRideMinutes, forKey: "defaultRideMinutes") } }
    /// Čas cesty z domu na stanicu v Čadci (smer UNIZA).
    @Published var homeToStationMinutes: Int { didSet { d.set(homeToStationMinutes, forKey: "homeToStationMinutes") } }
    /// Rýchlosť chôdze (m/min) na výpočet cesty k zastávke.
    @Published var walkSpeed: Double { didSet { d.set(walkSpeed, forKey: "walkSpeed") } }
    /// Koľko vlakov zobraziť.
    @Published var trainCount: Int { didSet { d.set(trainCount, forKey: "trainCount") } }

    /// Základná adresa systému DPMŽ (R&G MyBus).
    @Published var dpmzBaseURL: String { didSet { d.set(dpmzBaseURL, forKey: "dpmzBaseURL") } }
    /// Základná adresa MOTIS API (Transitous).
    @Published var motisBaseURL: String { didSet { d.set(motisBaseURL, forKey: "motisBaseURL") } }

    private init() {
        stationStopName = d.string(forKey: "stationStopName") ?? "Železničná stanica"
        unizaStopName = d.string(forKey: "unizaStopName") ?? "Fatranská"
        predmestskaStopName = d.string(forKey: "predmestskaStopName") ?? "Predmestská"
        trainFrom = d.string(forKey: "trainFrom") ?? "Žilina"
        trainTo = d.string(forKey: "trainTo") ?? "Čadca"
        transferMinutes = d.object(forKey: "transferMinutes") as? Int ?? 4
        defaultRideMinutes = d.object(forKey: "defaultRideMinutes") as? Int ?? 12
        homeToStationMinutes = d.object(forKey: "homeToStationMinutes") as? Int ?? 10
        walkSpeed = d.object(forKey: "walkSpeed") as? Double ?? 75
        trainCount = d.object(forKey: "trainCount") as? Int ?? 6
        dpmzBaseURL = d.string(forKey: "dpmzBaseURL") ?? "https://www.mybus.dpmz.sk"
        motisBaseURL = d.string(forKey: "motisBaseURL") ?? "https://api.transitous.org"
    }

    func resetToDefaults() {
        for key in ["stationStopName", "unizaStopName", "predmestskaStopName", "trainFrom", "trainTo", "transferMinutes",
                    "defaultRideMinutes", "homeToStationMinutes", "walkSpeed", "trainCount",
                    "dpmzBaseURL", "motisBaseURL"] {
            d.removeObject(forKey: key)
        }
        stationStopName = "Železničná stanica"
        unizaStopName = "Fatranská"
        predmestskaStopName = "Predmestská"
        trainFrom = "Žilina"
        trainTo = "Čadca"
        transferMinutes = 4
        defaultRideMinutes = 12
        homeToStationMinutes = 10
        walkSpeed = 75
        trainCount = 6
        dpmzBaseURL = "https://www.mybus.dpmz.sk"
        motisBaseURL = "https://api.transitous.org"
    }
}

extension String {
    /// Porovnanie bez diakritiky a veľkosti písmen.
    var folded: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "sk_SK"))
            .trimmingCharacters(in: .whitespaces)
    }
}
