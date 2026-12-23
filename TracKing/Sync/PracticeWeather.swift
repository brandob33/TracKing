import Foundation
import CoreLocation
import WeatherKit

/// The weather when a rep was run, saved with its time so Analytics can point out windy or
/// very cold days. Kept in metric; shown in the phone's own units.
struct RepConditions: Codable, Hashable {
    var temperatureC: Double
    var windSpeedMps: Double
    var windGustMps: Double?

    /// 15 mph. Enough to slow a rep into it and speed one with it.
    static let windyMps = 6.7
    /// 45°F. Cold enough that times usually suffer.
    static let veryColdC = 7.2

    var isWindy: Bool { windSpeedMps >= Self.windyMps }
    var isVeryCold: Bool { temperatureC <= Self.veryColdC }
    /// Worth a mark in Analytics.
    var isNotable: Bool { isWindy || isVeryCold }

    /// e.g. "62°"
    var temperatureText: String {
        WeatherText.temperature(temperatureC)
    }

    /// e.g. "14 mph"
    var windText: String {
        WeatherText.wind(windSpeedMps)
    }

    /// e.g. "Windy · 16 mph" or "Very cold · 41°", for a mark in Analytics.
    var noteText: String? {
        switch (isWindy, isVeryCold) {
        case (true, true): "Windy and very cold · \(windText), \(temperatureText)"
        case (true, false): "Windy · \(windText)"
        case (false, true): "Very cold · \(temperatureText)"
        case (false, false): nil
        }
    }
}

/// Formats weather in the phone's own units (°F and mph in the US).
enum WeatherText {
    static func temperature(_ celsius: Double) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius)
            .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    static func wind(_ metersPerSecond: Double) -> String {
        Measurement(value: metersPerSecond, unit: UnitSpeed.metersPerSecond)
            .formatted(.measurement(width: .abbreviated, usage: .wind, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    static func percent(_ chance: Double) -> String {
        chance.formatted(.percent.precision(.fractionLength(0)))
    }
}

/// The weather where this phone is, from Apple Weather. The home screens show the temperature
/// and chance of rain, and the Track Board saves the conditions with each rep it times.
///
/// It asks for location only while the app is open, and the location never leaves the phone
/// except to fetch the forecast.
@Observable
final class PracticeWeather {
    static let shared = PracticeWeather()

    struct Snapshot: Equatable {
        var conditions: RepConditions
        /// The highest chance of rain over the next few hours, 0...1.
        var rainChance: Double
        /// SF Symbol for the sky right now.
        var symbolName: String
        var hours: [Hour]
        var fetchedAt: Date
    }

    struct Hour: Identifiable, Equatable {
        var date: Date
        var temperatureC: Double
        var rainChance: Double
        var symbolName: String
        var id: Date { date }
    }

    private(set) var current: Snapshot?
    /// Apple's required "Weather" mark and the link to its data sources.
    private(set) var attribution: WeatherAttribution?
    /// Set when the coach or athlete turned location off for the app.
    private(set) var isLocationDenied = false

    /// Weather this old is fetched again.
    private static let freshFor: TimeInterval = 15 * 60
    /// Conditions this old aren't saved with a rep.
    private static let usableFor: TimeInterval = 45 * 60
    /// Hours of forecast that count toward the chance of rain.
    private static let rainHours = 4

    private let locator = OneShotLocator()
    private var isFetching = false

    /// Conditions recent enough to save with a rep that just finished.
    var conditionsForRep: RepConditions? {
        guard let current, Date.now.timeIntervalSince(current.fetchedAt) < Self.usableFor else { return nil }
        return current.conditions
    }

    /// Fetches the weather unless it was fetched in the last 15 minutes. Safe to call often.
    func refreshIfNeeded() {
        // App Store demo: the same sunny afternoon every time, with no location prompt.
        if SampleData.isAppStoreDemo {
            if current == nil { current = Self.demoSnapshot() }
            return
        }
        if let current, Date.now.timeIntervalSince(current.fetchedAt) < Self.freshFor { return }
        guard !isFetching else { return }
        isFetching = true
        Task {
            defer { isFetching = false }
            await refresh()
        }
    }

    /// 70°F and sunny with a light breeze, for App Store screenshots.
    private static func demoSnapshot(now: Date = .now) -> Snapshot {
        let calendar = Calendar.current
        let thisHour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        let hours = (0..<12).map { offset -> Hour in
            let temperature = 21.0 + 2 * sin(Double(offset) / 12 * .pi) - Double(max(0, offset - 6)) * 0.8
            return Hour(
                date: thisHour.addingTimeInterval(Double(offset) * 3600),
                temperatureC: temperature,
                rainChance: offset < 6 ? 0 : 0.1,
                symbolName: offset < 5 ? "sun.max.fill" : offset < 8 ? "cloud.sun.fill" : "moon.stars.fill"
            )
        }
        return Snapshot(
            conditions: RepConditions(temperatureC: 21, windSpeedMps: 2.2, windGustMps: 4),
            rainChance: 0,
            symbolName: "sun.max.fill",
            hours: hours,
            fetchedAt: now
        )
    }

    private func refresh() async {
        guard let location = await locator.location() else {
            isLocationDenied = locator.isDenied
            return
        }
        isLocationDenied = false
        do {
            let (now, hourly) = try await WeatherService.shared.weather(for: location, including: .current, .hourly)
            let upcoming = hourly.forecast
                .filter { $0.date >= Date.now.addingTimeInterval(-30 * 60) }
                .prefix(12)
            let hours = upcoming.map { hour in
                Hour(
                    date: hour.date,
                    temperatureC: hour.temperature.converted(to: .celsius).value,
                    rainChance: hour.precipitationChance,
                    symbolName: hour.symbolName
                )
            }
            current = Snapshot(
                conditions: RepConditions(
                    temperatureC: now.temperature.converted(to: .celsius).value,
                    windSpeedMps: now.wind.speed.converted(to: .metersPerSecond).value,
                    windGustMps: now.wind.gust?.converted(to: .metersPerSecond).value
                ),
                rainChance: hours.prefix(Self.rainHours).map(\.rainChance).max() ?? 0,
                symbolName: now.symbolName,
                hours: Array(hours),
                fetchedAt: .now
            )
            if attribution == nil {
                attribution = try? await WeatherService.shared.attribution
            }
        } catch {
            // No weather is fine: reps save without it and the home screens hide the chip.
        }
    }
}

/// Asks for the phone's location once, for the forecast. Approximate location is plenty.
private final class OneShotLocator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<CLLocation?, Never>] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    var isDenied: Bool {
        switch manager.authorizationStatus {
        case .denied, .restricted: true
        default: false
        }
    }

    func location() async -> CLLocation? {
        if let recent = manager.location, recent.timestamp.timeIntervalSinceNow > -10 * 60 {
            return recent
        }
        switch manager.authorizationStatus {
        case .denied, .restricted:
            return nil
        default:
            break
        }
        return await withCheckedContinuation { continuation in
            waiting.append(continuation)
            guard waiting.count == 1 else { return }
            if manager.authorizationStatus == .notDetermined {
                // The answer comes back in `locationManagerDidChangeAuthorization`.
                manager.requestWhenInUseAuthorization()
            } else {
                manager.requestLocation()
            }
        }
    }

    private func finish(_ location: CLLocation?) {
        let continuations = waiting
        waiting = []
        continuations.forEach { $0.resume(returning: location) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard !self.waiting.isEmpty else { return }
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                self.manager.requestLocation()
            case .denied, .restricted:
                self.finish(nil)
            default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let location = locations.last
        Task { @MainActor in self.finish(location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
}
