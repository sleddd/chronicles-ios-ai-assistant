import SwiftUI
import SmithCore

/// Settings → Weather: where the weather is for.
struct SettingsWeatherCard: View {
    @Environment(AppModel.self) private var app
    @State private var cityQuery = ""
    @State private var cityStatus: String?
    @State private var looking = false

    var body: some View {
        let s = app.store.settings
        SectionLabel("Weather")
        GlassCard {
            Picker("Weather for", selection: Binding(get: { s.weatherSource }, set: { v in
                app.store.updateLocalSettings { $0.weatherSource = v }
                Task { await app.weather.refresh(fahrenheit: s.fahrenheit, force: true) }
            })) {
                ForEach(WeatherSource.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            switch s.weatherSource {
            case .chronicles:
                Text(s.chroniclesHome.map { "Home: \($0.name)" } ?? "No home city in Chronicles yet (Dashboard → World clocks: the first place is home). Using this device’s location meanwhile.")
                    .font(Theme.rounded(12)).foregroundStyle(Theme.dim)
            case .city:
                HStack {
                    TextField("", text: $cityQuery, prompt: Text(s.weatherCity?.name ?? "City, e.g. Portland, OR").foregroundStyle(Theme.faint))
                        .textFieldStyle(.plain).onSubmit(findCity).accessibilityLabel("City")
                    Button("Find", action: findCity).buttonStyle(.plain).foregroundStyle(Theme.violet).disabled(looking)
                }
                if let c = cityStatus { Text(c).font(Theme.rounded(12)).foregroundStyle(Theme.dim) }
            case .device:
                Text("Uses this \(Self.deviceName)’s approximate location (you’ll be asked once).").font(Theme.rounded(12)).foregroundStyle(Theme.dim)
            }
            if let r = app.weather.report {
                Text("\(app.weather.placeName ?? ""): \(r.line)").font(Theme.rounded(12)).foregroundStyle(Theme.teal)
            } else if let p = app.weather.problem {
                Text(p).font(Theme.rounded(12)).foregroundStyle(Theme.rose)
            }
            Caps("Only the place’s coordinates go to Open-Meteo, the free weather service Chronicles uses.", size: 10, color: Theme.dim)
        }
    }

    private static var deviceName: String {
        #if os(macOS)
        "Mac"
        #else
        "iPad"
        #endif
    }

    private func findCity() {
        let q = cityQuery.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !looking else { return }
        looking = true
        cityStatus = "Looking…"
        Task {
            defer { looking = false }
            do {
                let place = try await OpenMeteo.findPlace(q)
                app.store.updateLocalSettings { $0.weatherCity = place; $0.weatherSource = .city }
                cityQuery = ""
                cityStatus = "Weather for \(place.name)."
                await app.weather.refresh(fahrenheit: app.store.settings.fahrenheit, force: true)
            } catch {
                cityStatus = "Couldn’t find “\(q)”. Try adding the state or country."
            }
        }
    }
}
