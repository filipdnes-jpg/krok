import SwiftUI

struct SettingsView: View {
    @ObservedObject private var s = AppSettings.shared
    @Environment(\.dismiss) private var dismiss
    @State private var cacheCleared = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Zastávky MHD (názvy podľa DPMŽ)") {
                    LabeledContent("Pri stanici") { TextField("Železničná stanica", text: $s.stationStopName).multilineTextAlignment(.trailing) }
                    LabeledContent("Pri UNIZA") { TextField("Fatranská", text: $s.unizaStopName).multilineTextAlignment(.trailing) }
                    LabeledContent("Predmestská") { TextField("Predmestská", text: $s.predmestskaStopName).multilineTextAlignment(.trailing) }
                }

                Section("Železničné stanice") {
                    LabeledContent("Žilina") { TextField("Žilina", text: $s.trainFrom).multilineTextAlignment(.trailing) }
                    LabeledContent("Domov") { TextField("Čadca", text: $s.trainTo).multilineTextAlignment(.trailing) }
                }

                Section {
                    Stepper("Prestup MHD ↔ vlak: \(s.transferMinutes) min", value: $s.transferMinutes, in: 1...20)
                    Stepper("Odhad jazdy MHD: \(s.defaultRideMinutes) min", value: $s.defaultRideMinutes, in: 3...40)
                    Stepper("Z domu na stanicu: \(s.homeToStationMinutes) min", value: $s.homeToStationMinutes, in: 0...60)
                    Stepper("Počet vlakov: \(s.trainCount)", value: $s.trainCount, in: 2...12)
                    VStack(alignment: .leading) {
                        Text("Rýchlosť chôdze: \(Int(s.walkSpeed)) m/min")
                        Slider(value: $s.walkSpeed, in: 50...110, step: 5)
                    }
                } header: {
                    Text("Časy")
                } footer: {
                    Text("Odhad jazdy MHD sa použije, keď sa nepodarí zistiť presný príchod spoja na cieľovú zastávku (vtedy je čas označený ~).")
                }

                Section {
                    NavigationLink("Diagnostika") { DiagnosticsView() }
                } footer: {
                    Text("Otestuje spojenie so servermi DPMŽ a vlakov priamo z telefónu.")
                }

                Section("Zdroje dát (pokročilé)") {
                    TextField("DPMŽ", text: $s.dpmzBaseURL)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("MOTIS / Transitous", text: $s.motisBaseURL)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(cacheCleared ? "Vyčistené ✓" : "Vyčistiť uložené stanice a zastávky") {
                        Task {
                            await TrainService.shared.clearStationCache()
                            _ = try? await MHDService.shared.allStops(forceRefresh: true)
                            cacheCleared = true
                        }
                    }
                    Button("Obnoviť predvolené nastavenia", role: .destructive) { s.resetToDefaults() }
                }

                Section {
                    Text("MHD: online cestovný poriadok DPMŽ (mybus.dpmz.sk).\nVlaky: cestovný poriadok ŽSR (CC0) a meškania cez Transitous.org.\nNeoficiálna aplikácia – pri dôležitej ceste si spoj over.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Nastavenia")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Hotovo") { dismiss() } }
            }
        }
    }
}
