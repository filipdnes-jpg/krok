import SwiftUI

struct TripView: View {
    let direction: TripDirection
    let leaveAt: Date

    @StateObject private var planner = TripPlanner()
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        List {
            if let res = planner.result {
                headerSection(res)
                if res.cityOnly {
                    // Predmestská zo Žiliny – iba MHD
                    if let first = res.mhd.first { cityRecommendationSection(first) }
                    mhdSection(res)
                } else {
                    if let rec = recommendation(res) { recommendationSection(rec, res: res) }
                    if direction == .home {
                        mhdSection(res)
                        trainSection(res)
                    } else {
                        trainSection(res)
                        mhdSection(res)
                    }
                }
                if !res.warnings.isEmpty {
                    Section("Upozornenia") {
                        ForEach(res.warnings, id: \.self) { w in
                            Label(w, systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                    }
                }
                Section {
                    Text("Aktualizované \(Fmt.time(res.generatedAt)). Potiahni nadol pre obnovenie.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if planner.isLoading {
                HStack { Spacer(); ProgressView("Hľadám spoje…"); Spacer() }
                    .listRowBackground(Color.clear)
                    .padding(.vertical, 40)
            }
        }
        .navigationTitle(direction.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if planner.isLoading {
                    ProgressView()
                } else {
                    Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }
                }
            }
        }
        .refreshable { await reload() }
        .task { await reload() }
    }

    private func reload() async {
        await planner.plan(direction: direction, leaveAt: leaveAt)
    }

    // MARK: - Hlavička

    @ViewBuilder
    private func headerSection(_ res: PlanResult) -> some View {
        Section {
            HStack {
                Image(systemName: "figure.walk.departure")
                Text("Odchod najskôr")
                Spacer()
                Text(Fmt.time(res.leaveTime)).bold()
            }
            if direction == .home || res.cityOnly {
                if let stop = res.originStop {
                    HStack {
                        Image(systemName: "bus.doubledecker")
                        VStack(alignment: .leading) {
                            Text(stop.name).bold()
                            if let w = res.walkMinutes {
                                Text("najbližšia zastávka · \(w) min pešo").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if planner.nearbyStops.count > 1 {
                            Menu("Zmeniť") {
                                ForEach(planner.nearbyStops, id: \.name) { g in
                                    Button("\(g.name) (\(Int(g.distance)) m)") {
                                        planner.selectedStopName = g.name
                                        Task { await reload() }
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                HStack {
                    Image(systemName: "house")
                    Text("Na stanicu \(settings.trainTo)")
                    Spacer()
                    Text("\(settings.homeToStationMinutes) min").foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Odporúčanie

    private func recommendation(_ res: PlanResult) -> TrainOption? {
        // Najskorší príchod do cieľa, pri smere Domov len vlak, ktorý reálne stihneš
        let candidates = res.trains.filter { direction != .home || $0.feederMHD != nil || res.mhd.isEmpty }
        return candidates.min { a, b in
            let aEnd = direction != .home ? (a.onwardMHD?.arrival ?? a.train.arrival) : a.train.arrival
            let bEnd = direction != .home ? (b.onwardMHD?.arrival ?? b.train.arrival) : b.train.arrival
            return aEnd < bEnd
        }
    }

    @ViewBuilder
    private func recommendationSection(_ opt: TrainOption, res: PlanResult) -> some View {
        Section("Odporúčam") {
            VStack(alignment: .leading, spacing: 10) {
                if direction == .home {
                    if let m = opt.feederMHD {
                        StepRow(icon: "bus", color: .green,
                                title: "Linka \(m.line) o \(Fmt.time(m.departure))",
                                detail: "\(m.fromStop) → \(m.toStop), príchod \(m.arrivalEstimated ? "~" : "")\(Fmt.time(m.arrival))")
                    }
                    StepRow(icon: "tram.fill", color: CategoryBadge.color(opt.train.category),
                            title: "\(opt.train.name) o \(Fmt.time(opt.train.departure))",
                            detail: "\(opt.train.fromName) → \(opt.train.toName) \(Fmt.time(opt.train.arrival))" + trackText(opt.train))
                } else {
                    StepRow(icon: "tram.fill", color: CategoryBadge.color(opt.train.category),
                            title: "\(opt.train.name) o \(Fmt.time(opt.train.departure))",
                            detail: "\(opt.train.fromName) → \(opt.train.toName) \(Fmt.time(opt.train.arrival))" + trackText(opt.train))
                    if let m = opt.onwardMHD {
                        StepRow(icon: "bus", color: .blue,
                                title: "Linka \(m.line) o \(Fmt.time(m.departure))",
                                detail: "\(m.fromStop) → \(m.toStop), príchod \(m.arrivalEstimated ? "~" : "")\(Fmt.time(m.arrival))")
                    }
                }
                let end = direction != .home ? (opt.onwardMHD?.arrival ?? opt.train.arrival) : opt.train.arrival
                Text("V cieli o \(Fmt.time(end))")
                    .font(.headline)
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func cityRecommendationSection(_ m: MHDConnection) -> some View {
        Section("Odporúčam") {
            VStack(alignment: .leading, spacing: 10) {
                StepRow(icon: "bus", color: .orange,
                        title: "Linka \(m.line) o \(Fmt.time(m.departure))",
                        detail: "\(m.fromStop) → \(m.toStop), smer \(m.direction)")
                Text("Na \(m.toStop) o \(m.arrivalEstimated ? "~" : "")\(Fmt.time(m.arrival))")
                    .font(.headline)
            }
            .padding(.vertical, 4)
        }
    }

    private func trackText(_ t: TrainConnection) -> String {
        if let tr = t.track, !tr.isEmpty { return " · koľaj \(tr)" }
        return ""
    }

    // MARK: - MHD

    @ViewBuilder
    private func mhdSection(_ res: PlanResult) -> some View {
        let title = (direction == .home || res.cityOnly) ? "MHD → \(res.targetStopName)" : "MHD \(settings.stationStopName) → \(res.targetStopName)"
        Section(title) {
            if res.mhd.isEmpty {
                Text("Žiadne spoje na zobrazenie").foregroundStyle(.secondary)
            }
            ForEach(res.mhd.prefix(8)) { c in
                HStack(spacing: 12) {
                    Text(c.line)
                        .font(.headline.monospacedDigit())
                        .frame(minWidth: 36, minHeight: 30)
                        .background(Color.green.opacity(0.2), in: RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("smer \(c.direction)").font(.subheadline)
                        Text("\(c.fromStop) → \(c.toStop)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Fmt.time(c.departure)).font(.headline.monospacedDigit())
                        Text("príchod \(c.arrivalEstimated ? "~" : "")\(Fmt.time(c.arrival))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - Vlaky

    @ViewBuilder
    private func trainSection(_ res: PlanResult) -> some View {
        let title = direction == .home ? "Vlaky \(settings.trainFrom) → \(settings.trainTo)" : "Vlaky \(settings.trainTo) → \(settings.trainFrom)"
        Section(title) {
            if res.trains.isEmpty {
                Text("Žiadne vlaky na zobrazenie").foregroundStyle(.secondary)
            }
            ForEach(res.trains) { opt in
                TrainRow(option: opt, direction: direction, hasMHD: !res.mhd.isEmpty)
            }
        }
    }
}

// MARK: - Riadok vlaku

struct TrainRow: View {
    let option: TrainOption
    let direction: TripDirection
    let hasMHD: Bool

    var body: some View {
        let t = option.train
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                CategoryBadge(category: t.category)
                Text(t.name).font(.subheadline.bold()).lineLimit(1)
                Spacer()
                Text("\(t.durationMin) min").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                TimeWithDelay(time: t.departure, delay: t.departureDelayMin, realtime: t.isRealtime)
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                TimeWithDelay(time: t.arrival, delay: t.arrivalDelayMin, realtime: t.isRealtime)
                Spacer()
                if let tr = t.track, !tr.isEmpty {
                    Text("koľ. \(tr)").font(.caption).foregroundStyle(.secondary)
                }
            }

            // Odznaky
            if option.isFastestArrival {
                Label("Najskôr v cieli", systemImage: "bolt.fill")
                    .font(.caption.bold()).foregroundStyle(.orange)
            }
            ForEach(option.overtakes, id: \.id) { slower in
                Label("Ide neskôr ako \(slower.name), ale príde o \(Int(slower.arrival.timeIntervalSince(t.arrival) / 60)) min skôr",
                      systemImage: "hare.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let faster = option.overtakenBy {
                Label("Predbehne ho \(faster.name) (odch. \(Fmt.time(faster.departure)), príchod \(Fmt.time(faster.arrival)))",
                      systemImage: "tortoise.fill")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if direction == .home && hasMHD {
                if let m = option.feederMHD {
                    Label("Stihneš: linka \(m.line) o \(Fmt.time(m.departure)) (príchod \(m.arrivalEstimated ? "~" : "")\(Fmt.time(m.arrival)))",
                          systemImage: "bus")
                        .font(.caption).foregroundStyle(.green)
                } else {
                    Label("MHD tabuľa ešte neukazuje spoj na tento vlak", systemImage: "bus")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if direction != .home, let m = option.onwardMHD {
                Label("Potom linka \(m.line) o \(Fmt.time(m.departure)) → \(m.toStop) \(m.arrivalEstimated ? "~" : "")\(Fmt.time(m.arrival))",
                      systemImage: "bus")
                    .font(.caption).foregroundStyle(.blue)
            }
        }
        .padding(.vertical, 4)
    }
}

struct TimeWithDelay: View {
    let time: Date
    let delay: Int
    let realtime: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(Fmt.time(time)).font(.title3.monospacedDigit().bold())
                .foregroundStyle(delay >= 5 ? Color.red : Color.primary)
            if delay > 0 {
                Text("+\(delay)").font(.caption.bold()).foregroundStyle(delay >= 5 ? Color.red : Color.orange)
            } else if realtime {
                Image(systemName: "dot.radiowaves.left.and.right").font(.caption2).foregroundStyle(.green)
            }
        }
    }
}

struct CategoryBadge: View {
    let category: String

    static func color(_ c: String) -> Color {
        switch c {
        case "Os", "Sp": return .gray
        case "REX": return .orange
        case "R", "Ex": return .red
        case "EC", "IC", "EN", "SC": return .blue
        case "RJ": return .yellow
        case "LE": return .pink
        case "NAD": return .purple
        default: return .teal
        }
    }

    var body: some View {
        Text(category)
            .font(.caption.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(.white)
            .background(Self.color(category), in: RoundedRectangle(cornerRadius: 4))
    }
}

struct StepRow: View {
    let icon: String
    let color: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(color, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.bold())
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

enum Fmt {
    static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "sk_SK")
        f.dateFormat = "H:mm"
        return f
    }()

    static func time(_ d: Date) -> String { timeFormatter.string(from: d) }
}
