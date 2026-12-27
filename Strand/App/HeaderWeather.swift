#if os(iOS)
import CoreLocation
import MapKit
import SwiftUI
import StrandAnalytics

/// The Today top bar's weather + place readout — the "icon · temp · city" slot that
/// rotates with the date (~3s date / ~4s weather). Twin of Android's `com.mova.location.HeaderWeather`.
///
/// One-shot by design: a single `requestLocation` fix, one Open-Meteo `current` call and one
/// reverse-geocode, re-armed on a ~30-minute staleness clock — NOT a tracking stream like
/// `GpsWorkoutRecorder`. `kCLLocationAccuracyKilometer` is deliberate: a weather lookup needs a
/// town, not a track.
///
/// OFFLINE POSTURE: this is the one Today surface that touches the network, and only when the
/// Settings toggle ([enabledKey] — byte-identical key on Android) is on AND location permission
/// is held or granted in context. Toggled off, permission denied, or no network all degrade to
/// the plain date — the header never blocks on this object.
@MainActor
final class HeaderWeather: NSObject, ObservableObject {

    /// `mova.todayHeaderWeather` — the Settings switch, ON by default. Byte-identical to the Android
    /// `MovaPrefs` key so a backup/restore or a synced profile can't drift the feature name.
    static let enabledKey = "mova.todayHeaderWeather"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    /// The rendered slot content. `nil` until the first successful fix+fetch; the header shows
    /// the plain date while nil.
    struct Line: Equatable {
        let condition: WeatherCode.Condition
        let tempC: Double
        let place: String
        /// SF Symbol for the condition — the Apple half of the glyph table; Android maps the
        /// same `WeatherCode.Condition` to Material icons.
        var symbol: String { HeaderWeather.symbol(for: condition) }
        /// "24° · Mumbai" in display units, formatted at render time so a °C/°F pref change is
        /// visible immediately rather than on the next refresh.
        func text(fahrenheit: Bool) -> String {
            WeatherCode.headerTemp(celsius: tempC, fahrenheit: fahrenheit) + " · " + place
        }
    }
    @Published private(set) var line: Line?

    private let manager = CLLocationManager()
    private var refreshing = false
    private var lastRefresh = Date.distantPast

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// Arm the readout. Requests When-In-Use when undecided — the system prompt then fires in the
    /// Today context, right after the user turned the feature on in Settings. A settled denial
    /// just keeps `line` nil; we never re-prompt (same posture as the GPS-workout path, #101).
    /// Safe to call on every rotation tick: it no-ops unless the feature is on AND the readout
    /// is stale.
    func start() {
        guard Self.isEnabled else { line = nil; return }
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            refreshIfStale()
        default:
            line = nil
        }
    }

    private func refreshIfStale() {
        guard !refreshing, Date().timeIntervalSince(lastRefresh) > 30 * 60 else { return }
        refreshing = true
        lastRefresh = Date()   // stamps the ATTEMPT, so a failed fix backs off ~30 min instead
        manager.requestLocation()   // of re-arming every rotation tick until a fix lands
    }

    /// One `current` reading from Open-Meteo (no key, HTTPS only — no ATS exception needed).
    /// The response carries WMO `weather_code` + `is_day`, the same JSON contract the Kotlin twin
    /// parses.
    nonisolated static func fetchCurrent(lat: Double, lon: Double) async throws
        -> (tempC: Double, code: Int, isDay: Bool) {
        var comps = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        comps.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", lat)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", lon)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "timezone", value: "auto"),
        ]
        let (data, response) = try await URLSession.shared.data(from: comps.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        struct Reply: Decodable {
            struct Now: Decodable { let temperature_2m: Double; let weather_code: Int; let is_day: Int }
            let current: Now
        }
        let now = try JSONDecoder().decode(Reply.self, from: data).current
        return (now.temperature_2m, now.weather_code, now.is_day != 0)
    }

    /// Locality name for the slot — MapKit's geocoder on iOS 26+, CLGeocoder before that.
    /// Falls back up the administrative chain when `locality` is absent (rural fixes often
    /// carry only a region), and may still come back nil — the header just shows "24°".
    nonisolated static func locality(of location: CLLocation) async -> String? {
        if #available(iOS 26.0, macOS 26.0, *) {
            if let request = MKReverseGeocodingRequest(location: location),
               let item = (try? await request.mapItems)?.first {
                return item.addressRepresentations?.cityName ?? item.address?.shortAddress
            }
            return nil
        }
        guard let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first else { return nil }
        return mark.locality ?? mark.subAdministrativeArea ?? mark.administrativeArea
    }

    /// SF Symbol for a condition — pairs with `weatherConditionIcon` in Android's TodayScreen.
    nonisolated static func symbol(for condition: WeatherCode.Condition) -> String {
        switch condition {
        case .clearDay:    return "sun.max"
        case .clearNight: return "moon.stars"
        case .partlyDay:  return "cloud.sun"
        case .partlyNight: return "cloud.moon"
        case .overcast:   return "cloud"
        case .fog:        return "cloud.fog"
        case .drizzle:    return "cloud.drizzle"
        case .freezing:   return "cloud.sleet"
        case .rain:       return "cloud.rain"
        case .snow:       return "cloud.snow"
        case .storm:      return "cloud.bolt.rain"
        }
    }
}

// Same idiom as `GpsWorkoutRecorder`: delegate callbacks arrive on the run loop the manager was
// created on (main), so the `@MainActor` isolation is sound; `@preconcurrency` lets this type
// satisfy the nonisolated delegate requirements.
extension HeaderWeather: @preconcurrency CLLocationManagerDelegate {

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            refreshIfStale()
        default:
            line = nil
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        refreshing = false
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let fix = locations.last else { refreshing = false; return }
        Task {
            defer { refreshing = false }
            async let weather = Self.fetchCurrent(lat: fix.coordinate.latitude,
                                                  lon: fix.coordinate.longitude)
            async let place = Self.locality(of: fix)
            guard let current = try? await weather else { return }
            let city = await place ?? ""
            line = Line(condition: WeatherCode.condition(code: current.code, isDay: current.isDay),
                        tempC: current.tempC, place: city)
            lastRefresh = Date()
        }
    }
}
#endif
