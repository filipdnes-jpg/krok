import Foundation
import CoreLocation

@MainActor
final class TripPlanner: ObservableObject {
    @Published var result: PlanResult?
    @Published var isLoading = false
    @Published var errorMessage: String?
    /// Zoznam najbližších zastávok – používateľ si môže vybrať inú ako najbližšiu.
    @Published var nearbyStops: [(name: String, platforms: [MHDStop], distance: Double)] = []
    @Published var selectedStopName: String?

    let location = LocationManager()
    private let settings = AppSettings.shared

    func plan(direction: TripDirection, leaveAt chosen: Date) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let leave = max(chosen, Date())
        switch direction {
        case .home: await planHome(leave: leave)
        case .uniza:
            await planTrainThenMHD(direction: .uniza, target: settings.unizaStopName, leave: leave)
        case .predmestska:
            await planPredmestska(leave: leave)
        }
    }

    // MARK: Domov: poloha → MHD → Železničná stanica → vlak do Čadce

    private func planHome(leave: Date) async {
        var res = PlanResult(direction: .home, leaveTime: leave)
        let s = settings
        res.targetStopName = s.stationStopName
        var earliestAtStation = leave.addingTimeInterval(Double(s.defaultRideMinutes + 5) * 60)

        do {
            let here = try await location.currentLocation()
            let groups = try await MHDService.shared.nearestStopGroups(to: here)
            nearbyStops = groups
            guard !groups.isEmpty else { throw MHDService.MHDError.unexpectedFormat("žiadne zastávky") }

            let group = groups.first(where: { $0.name == selectedStopName }) ?? groups[0]
            let nearest = group.platforms.min { $0.location.distance(from: here) < $1.location.distance(from: here) } ?? group.platforms[0]
            let dist = nearest.location.distance(from: here)
            let walk = Int((dist * 1.3 / max(s.walkSpeed, 30)).rounded(.up))
            res.originStop = nearest
            res.walkMinutes = walk
            let atStop = leave.addingTimeInterval(Double(walk) * 60)

            if group.name.folded == s.stationStopName.folded {
                // Už si pri stanici
                earliestAtStation = atStop
            } else {
                let targets = try await MHDService.shared.stops(named: s.stationStopName)
                async let o = MHDService.shared.departures(for: group.platforms)
                async let t = MHDService.shared.departures(for: targets)
                let (origin, target) = await (o, t)
                if origin.deps.isEmpty, let e = origin.errors.first { throw e }
                if !target.errors.isEmpty && target.deps.isEmpty {
                    res.warnings.append("Tabuľa zastávky \(s.stationStopName) sa nenačítala – príchody MHD sú odhadnuté.")
                }
                res.mhd = MHDService.connections(originDeps: origin.deps, targetDeps: target.deps,
                                                 targetName: s.stationStopName, earliest: atStop,
                                                 rideMinutes: s.defaultRideMinutes)
                if let first = res.mhd.first {
                    earliestAtStation = first.arrival
                } else {
                    res.warnings.append("Zo zastávky \(group.name) som nenašiel priamy spoj MHD na \(s.stationStopName) v najbližšom čase.")
                    earliestAtStation = atStop.addingTimeInterval(Double(s.defaultRideMinutes) * 60)
                }
            }
        } catch {
            res.warnings.append("MHD: \(error.localizedDescription)")
        }

        // Vlaky
        do {
            let trainEarliest = earliestAtStation.addingTimeInterval(Double(s.transferMinutes) * 60)
            let trains = try await TrainService.shared.trains(from: s.trainFrom, to: s.trainTo,
                                                              earliest: trainEarliest, limit: s.trainCount)
            res.trains = Self.analyze(trains.map { train in
                let deadline = train.departure.addingTimeInterval(-Double(s.transferMinutes) * 60)
                let feeder = res.mhd.last(where: { $0.arrival <= deadline })
                return TrainOption(train: train, feederMHD: feeder, onwardMHD: nil)
            })
            if trains.isEmpty { res.warnings.append("V najbližších hodinách som nenašiel vlak \(s.trainFrom) → \(s.trainTo).") }
        } catch {
            res.warnings.append("Vlaky: \(error.localizedDescription)")
        }

        res.generatedAt = Date()
        result = res
    }

    // MARK: Predmestská: v Žiline iba MHD, inak vlak z Čadce + MHD

    /// Žilina, železničná stanica – podľa vzdialenosti od nej rozhodneme, či si v Žiline.
    private static let zilinaCenter = CLLocation(latitude: 49.2269, longitude: 18.7461)

    private func planPredmestska(leave: Date) async {
        let s = settings
        let here: CLLocation
        do {
            here = try await location.currentLocation()
        } catch {
            await planTrainThenMHD(direction: .predmestska, target: s.predmestskaStopName, leave: leave,
                                   extraWarning: "Poloha: \(error.localizedDescription) Ukazujem cestu z \(s.trainTo).")
            return
        }
        if here.distance(from: Self.zilinaCenter) < 12_000 {
            await planCityOnly(target: s.predmestskaStopName, leave: leave, here: here)
        } else {
            await planTrainThenMHD(direction: .predmestska, target: s.predmestskaStopName, leave: leave)
        }
    }

    /// Iba MHD po Žiline: najbližšia zastávka → cieľová zastávka.
    private func planCityOnly(target: String, leave: Date, here: CLLocation) async {
        var res = PlanResult(direction: .predmestska, leaveTime: leave)
        res.cityOnly = true
        res.targetStopName = target
        let s = settings
        do {
            let groups = try await MHDService.shared.nearestStopGroups(to: here)
            nearbyStops = groups
            guard !groups.isEmpty else { throw MHDService.MHDError.unexpectedFormat("žiadne zastávky") }
            let group = groups.first(where: { $0.name == selectedStopName }) ?? groups[0]
            let nearest = group.platforms.min { $0.location.distance(from: here) < $1.location.distance(from: here) } ?? group.platforms[0]
            let walk = Int((nearest.location.distance(from: here) * 1.3 / max(s.walkSpeed, 30)).rounded(.up))
            res.originStop = nearest
            res.walkMinutes = walk
            if group.name.folded == target.folded {
                res.warnings.append("Už si na zastávke \(target) 🙂")
            } else {
                let targets = try await MHDService.shared.stops(named: target)
                async let o = MHDService.shared.departures(for: group.platforms)
                async let t = MHDService.shared.departures(for: targets)
                let (origin, targetDeps) = await (o, t)
                if origin.deps.isEmpty, let e = origin.errors.first { throw e }
                res.mhd = MHDService.connections(originDeps: origin.deps, targetDeps: targetDeps.deps,
                                                 targetName: target,
                                                 earliest: leave.addingTimeInterval(Double(walk) * 60),
                                                 rideMinutes: s.defaultRideMinutes)
                if res.mhd.isEmpty {
                    res.warnings.append("Zo zastávky \(group.name) som nenašiel priamy spoj na \(target) v najbližšom čase. Skús „Zmeniť“ zastávku.")
                }
            }
        } catch {
            res.warnings.append("MHD: \(error.localizedDescription)")
        }
        res.generatedAt = Date()
        result = res
    }

    // MARK: UNIZA / Predmestská z Čadce: vlak → Železničná stanica → MHD na cieľ

    private func planTrainThenMHD(direction: TripDirection, target: String, leave: Date, extraWarning: String? = nil) async {
        var res = PlanResult(direction: direction, leaveTime: leave)
        res.targetStopName = target
        if let w = extraWarning { res.warnings.append(w) }
        let s = settings
        let atTrainStation = leave.addingTimeInterval(Double(s.homeToStationMinutes) * 60)

        var trains: [TrainConnection] = []
        do {
            trains = try await TrainService.shared.trains(from: s.trainTo, to: s.trainFrom,
                                                          earliest: atTrainStation, limit: s.trainCount)
            if trains.isEmpty { res.warnings.append("V najbližších hodinách som nenašiel vlak \(s.trainTo) → \(s.trainFrom).") }
        } catch {
            res.warnings.append("Vlaky: \(error.localizedDescription)")
        }

        do {
            let origins = try await MHDService.shared.stops(named: s.stationStopName)
            let targets = try await MHDService.shared.stops(named: target)
            res.originStop = origins.first
            async let o = MHDService.shared.departures(for: origins)
            async let t = MHDService.shared.departures(for: targets)
            let (origin, targetBoard) = await (o, t)
            if origin.deps.isEmpty, let e = origin.errors.first { throw e }
            let earliest = (trains.first?.arrival ?? leave).addingTimeInterval(Double(s.transferMinutes) * 60)
            res.mhd = MHDService.connections(originDeps: origin.deps, targetDeps: targetBoard.deps,
                                             targetName: target, earliest: earliest,
                                             rideMinutes: s.defaultRideMinutes)
            if res.mhd.isEmpty && !trains.isEmpty {
                res.warnings.append("Tabuľa DPMŽ ukazuje len najbližšie odchody – spoje MHD po príchode vlaku sa zobrazia bližšie k času.")
            }
        } catch {
            res.warnings.append("MHD: \(error.localizedDescription)")
        }

        res.trains = Self.analyze(trains.map { train in
            let ready = train.arrival.addingTimeInterval(Double(s.transferMinutes) * 60)
            let onward = res.mhd.first(where: { $0.departure >= ready })
            return TrainOption(train: train, feederMHD: nil, onwardMHD: onward)
        })
        res.generatedAt = Date()
        result = res
    }

    // MARK: Analýza – najrýchlejší príchod, predbiehanie

    static func analyze(_ options: [TrainOption]) -> [TrainOption] {
        var opts = options.sorted { $0.train.departure < $1.train.departure }
        guard !opts.isEmpty else { return opts }
        if let fastest = opts.indices.min(by: { opts[$0].train.arrival < opts[$1].train.arrival }) {
            opts[fastest].isFastestArrival = true
        }
        for i in opts.indices {
            for j in opts.indices where j > i {
                let a = opts[i].train, b = opts[j].train
                // b odchádza neskôr, ale príde skôr → predbehne a
                if b.departure > a.departure && b.arrival < a.arrival {
                    opts[j].overtakes.append(a)
                    if opts[i].overtakenBy == nil { opts[i].overtakenBy = b }
                }
            }
        }
        return opts
    }
}
