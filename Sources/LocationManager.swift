import Foundation
import CoreLocation

/// Jednorazové získanie polohy cez async/await.
@MainActor
final class LocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager: CLLocationManager
    private var continuation: CheckedContinuation<CLLocation, Error>?
    private var requestID = 0

    @Published var authorization: CLAuthorizationStatus

    override init() {
        let m = CLLocationManager()
        manager = m
        authorization = m.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    enum LocationError: LocalizedError {
        case denied, timeout
        var errorDescription: String? {
            switch self {
            case .denied: return "Aplikácia nemá prístup k polohe. Povoľ ho v Nastaveniach → Súkromie → Polohové služby."
            case .timeout: return "Nepodarilo sa zistiť polohu."
            }
        }
    }

    func currentLocation() async throws -> CLLocation {
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            throw LocationError.denied
        }
        // Čerstvá poloha z cache je OK
        if let loc = manager.location, abs(loc.timestamp.timeIntervalSinceNow) < 60, loc.horizontalAccuracy < 150 {
            return loc
        }
        if let pending = continuation {
            continuation = nil
            pending.resume(throwing: CancellationError())
        }
        // Poistka: po 15 s skončíme s chybou (ak už máme aspoň starú polohu, použijeme ju)
        requestID += 1
        let myID = requestID
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self, self.requestID == myID, let cont = self.continuation else { return }
            self.continuation = nil
            if let old = self.manager.location {
                cont.resume(returning: old)
            } else {
                cont.resume(throwing: LocationError.timeout)
            }
        }
        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            if self.manager.authorizationStatus == .notDetermined {
                self.manager.requestWhenInUseAuthorization()
            } else {
                self.manager.requestLocation()
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            self.authorization = manager.authorizationStatus
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways:
                if self.continuation != nil { manager.requestLocation() }
            case .denied, .restricted:
                self.continuation?.resume(throwing: LocationError.denied)
                self.continuation = nil
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            self.continuation?.resume(returning: loc)
            self.continuation = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            // kCLErrorLocationUnknown je dočasná – počkáme na ďalší pokus
            if let clErr = error as? CLError, clErr.code == .locationUnknown { return }
            self.continuation?.resume(throwing: error)
            self.continuation = nil
        }
    }
}
