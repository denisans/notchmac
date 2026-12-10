//
//  WeatherManager.swift
//  boringNotch
//
//  Current temperature and conditions for the header of the open notch, and a rainy-day
//  umbrella for the mascot.
//
//  Location comes from Location Services (the user is asked once). Coordinates are rounded
//  to two decimals (about 1 km) before being sent to Open-Meteo (free, no account, no key).
//  Without Location Services (denied, or no answer), the city typed in Settings is used, or else
//  the city of the Mac's time zone, looked up with Open-Meteo's geocoding.
//  Refreshes every 30 minutes; nothing is stored.
//

import CoreLocation
import Defaults
import Foundation
import SwiftUI

@MainActor
final class WeatherManager: NSObject, ObservableObject {
    static let shared = WeatherManager()

    struct Current: Equatable {
        var temperature: Double
        var code: Int
        var isDay: Bool
    }

    @Published private(set) var current: Current?

    var isRaining: Bool {
        guard let code = current?.code else { return false }
        return (51...67).contains(code) || (80...82).contains(code) || (95...99).contains(code)
    }

    private let locationManager = CLLocationManager()
    private var timer: Timer?
    private var lastFetch: Date?
    private var fetching = false
    private var fallbackTask: Task<Void, Never>?

    private override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func start() {
        guard timer == nil else { return }
        refresh()
        let t = Timer(timeInterval: 30 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        t.tolerance = 60
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() {
        guard Defaults[.showWeather] else {
            current = nil
            return
        }
        // A city typed in Settings always wins.
        if !Defaults[.weatherCity].trimmingCharacters(in: .whitespaces).isEmpty {
            useFallback()
            return
        }
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
            scheduleFallback()
        case .authorized, .authorizedAlways:
            locationManager.requestLocation()
            scheduleFallback()
        default:
            useFallback()  // denied / restricted
        }
    }

    /// If Location Services hasn't produced anything in 8 s, use the city instead.
    private func scheduleFallback() {
        fallbackTask?.cancel()
        let started = Date()
        fallbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            if lastFetch == nil || lastFetch! < started { useFallback() }
        }
    }

    /// Placeholder for the Settings field: the time zone's city.
    static var fallbackCityPlaceholder: String {
        TimeZone.current.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? "City"
    }

    /// The city from Settings, or the Mac's time zone city ("Asia/Jakarta" -> "Jakarta").
    static var fallbackCity: String {
        let typed = Defaults[.weatherCity].trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty { return typed }
        return TimeZone.current.identifier.split(separator: "/").last.map {
            $0.replacingOccurrences(of: "_", with: " ")
        } ?? ""
    }

    private func useFallback() {
        fallbackTask?.cancel()
        let city = Self.fallbackCity
        guard !city.isEmpty else { return }
        Task { @MainActor in
            var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
            c.queryItems = [URLQueryItem(name: "name", value: city), URLQueryItem(name: "count", value: "1")]
            guard let url = c.url,
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let first = (json["results"] as? [[String: Any]])?.first,
                  let lat = (first["latitude"] as? NSNumber)?.doubleValue,
                  let lon = (first["longitude"] as? NSNumber)?.doubleValue
            else { return }
            await fetch(for: CLLocation(latitude: lat, longitude: lon))
        }
    }

    private func fetch(for location: CLLocation) async {
        guard !fetching else { return }
        fetching = true
        defer { fetching = false }
        let lat = (location.coordinate.latitude * 100).rounded() / 100
        let lon = (location.coordinate.longitude * 100).rounded() / 100
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(lat)),
            URLQueryItem(name: "longitude", value: String(lon)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
        ]
        guard let url = components.url,
            let (data, _) = try? await URLSession.shared.data(from: url),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let now = json["current"] as? [String: Any],
            let temp = (now["temperature_2m"] as? NSNumber)?.doubleValue,
            let code = (now["weather_code"] as? NSNumber)?.intValue
        else { return }
        current = Current(temperature: temp, code: code, isDay: ((now["is_day"] as? NSNumber)?.intValue ?? 1) == 1)
        lastFetch = Date()
    }

    /// SF Symbol for a WMO weather code.
    static func symbol(for code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}

extension WeatherManager: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            let status = manager.authorizationStatus
            if status == .authorized || status == .authorizedAlways { manager.requestLocation() }
            else if status == .denied || status == .restricted { self.useFallback() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in await self.fetch(for: location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.useFallback() }
    }
}

/// "☁ 27°" chip for the open notch's header.
struct WeatherChip: View {
    @ObservedObject private var weather = WeatherManager.shared

    var body: some View {
        if let now = weather.current {
            HStack(spacing: 3) {
                Image(systemName: WeatherManager.symbol(for: now.code, isDay: now.isDay))
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 12))
                Text("\(Int(now.temperature.rounded()))°")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .monospacedDigit()
            }
            .padding(.horizontal, 4)
            .help("Weather from Open-Meteo")
        }
    }
}
