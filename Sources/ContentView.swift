import SwiftUI

struct ContentView: View {
    @State private var leaveAt = Date()
    @State private var useCustomTime = false
    @State private var showSettings = false
    @State private var path: [TripDirection] = []

    var body: some View {
        NavigationStack(path: $path) {
            MainMenuView(useCustomTime: $useCustomTime, leaveAt: $leaveAt,
                         onOpen: { path.append($0) },
                         onSettings: { showSettings = true })
                .navigationTitle("Krok")          // text tlačidla Späť na ďalšej obrazovke
                .toolbar(.hidden, for: .navigationBar)
                .sheet(isPresented: $showSettings) { SettingsView() }
                .navigationDestination(for: TripDirection.self) { dir in
                    TripView(direction: dir, leaveAt: useCustomTime ? leaveAt : Date())
                }
        }
    }

    // Pôvodná úvodná obrazovka v1.1 (ponechaná pre prípad návratu)
    private var timeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Kedy môžeš odísť?", systemImage: "clock")
                .font(.headline)

            Picker("", selection: $useCustomTime) {
                Text("Hneď").tag(false)
                Text("Neskôr").tag(true)
            }
            .pickerStyle(.segmented)

            if useCustomTime {
                DatePicker("Odchod o", selection: $leaveAt, in: Date()..., displayedComponents: [.hourAndMinute])
                    .datePickerStyle(.compact)

                HStack {
                    ForEach([5, 15, 30, 60], id: \.self) { m in
                        Button("+\(m) min") {
                            leaveAt = Date().addingTimeInterval(Double(m) * 60)
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                    }
                }
            }
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .onChange(of: useCustomTime) { on in
            if on && leaveAt < Date() { leaveAt = Date().addingTimeInterval(15 * 60) }
        }
    }
}

struct DirectionButton: View {
    let direction: TripDirection

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: direction.systemImage)
                .font(.system(size: 34, weight: .semibold))
                .frame(width: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(direction.title)
                    .font(.largeTitle.bold())
                Text(direction.subtitle)
                    .font(.subheadline)
                    .opacity(0.85)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.title3.weight(.semibold))
                .opacity(0.7)
        }
        .foregroundStyle(.white)
        .padding(.vertical, 26)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(colors: Self.colors(direction),
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22)
        )
        .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
    }

    static func colors(_ d: TripDirection) -> [Color] {
        switch d {
        case .home: return [.green, .teal]
        case .uniza: return [.blue, .indigo]
        case .predmestska: return [.orange, .pink]
        }
    }
}
