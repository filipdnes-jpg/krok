import SwiftUI
import UIKit

/// Diagnostika: surové odpovede DPMŽ a Transitous priamo z telefónu.
/// Výsledok sa dá skopírovať a poslať na doladenie aplikácie.
struct DiagnosticsView: View {
    @ObservedObject private var s = AppSettings.shared
    @State private var report = ""
    @State private var running = false
    @State private var copied = false

    var body: some View {
        List {
            Section {
                Button {
                    Task { await run() }
                } label: {
                    HStack {
                        Text(running ? "Testujem…" : "Spustiť test")
                        Spacer()
                        if running { ProgressView() }
                    }
                }
                .disabled(running)

                if !report.isEmpty {
                    Button(copied ? "Skopírované ✓" : "Kopírovať výsledok") {
                        UIPasteboard.general.string = report
                        copied = true
                    }
                }
            } footer: {
                Text("Test trvá asi 20 sekúnd. Potom ťukni na Kopírovať a výsledok vlož do chatu.")
            }

            if !report.isEmpty {
                Section("Výsledok") {
                    Text(report)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Diagnostika")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func run() async {
        running = true
        copied = false
        report = ""
        var lines: [String] = []
        let v = Bundle.main.shortVersion
        lines.append("KROK \(v) · \(Date().formatted(date: .numeric, time: .standard))")
        lines.append("DPMŽ: \(s.dpmzBaseURL)  ·  MOTIS: \(s.motisBaseURL)")
        lines.append("")
        lines.append("=== VLAKY (Transitous) ===")
        lines.append(await TrainService.shared.diagnostics(from: s.trainTo, to: s.trainFrom))
        report = lines.joined(separator: "\n")

        lines.append("")
        lines.append("=== MHD (DPMŽ) ===")
        for (path, method) in [("/Home/GetMapBusStopList", "GET"), ("/Home/GetMapBusStopList", "POST"),
                               ("/Home/GetMapBusStopList?q=&ttId=0", "GET"), ("/", "GET")] {
            let r = await MHDService.shared.probe(path, method: method)
            let snip = path == "/" ? String(r.snippet.prefix(300)) : String(r.snippet.prefix(500))
            lines.append("\(r.label) → \(r.status) · \(r.contentType) · \(r.bytes) B")
            lines.append("  " + snip.replacingOccurrences(of: "\n", with: " "))
        }
        lines.append("Adresy nájdené na webe:")
        lines.append("  " + (await MHDService.shared.discoverEndpoints()).joined(separator: ", "))
        if let stops = try? await MHDService.shared.allStops(forceRefresh: true) {
            lines.append("Zastávky načítané: \(stops.count)")
            if let st = stops.first(where: { $0.name.folded == s.stationStopName.folded }) {
                let r = await MHDService.shared.probe("/Home/GetTimeTableReal?busStopId=\(st.id)", method: "GET")
                lines.append("\(r.label) → \(r.status) · \(r.bytes) B")
                lines.append("  " + String(r.snippet.prefix(600)).replacingOccurrences(of: "\n", with: " "))
            }
        } else {
            lines.append("Zastávky sa nenačítali.")
        }
        report = lines.joined(separator: "\n")
        running = false
    }
}
