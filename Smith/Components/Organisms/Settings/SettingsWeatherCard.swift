import SwiftUI
import SmithCore

/// Settings → Weather: where the weather is for.
struct SettingsWeatherCard: View {
    @Environment(AppModel.self) private var app
    @State private var cityQuery = ""
    @State private var cityStatus: String?
    @State private var looking = false

    var body: some View {
        let settings = app.store.settings
        GlassCard(title: "Weather") {
            SettingRow("Weather for") { Picker("Weather for", selection: Binding(get: { settings.weatherSource }, set: { source in
                app.store.updateLocalSettings { $0.weatherSource = source }
                Task { await app.weather.refresh(fahrenheit: settings.fahrenheit, force: true) }
            })) {
                ForEach(WeatherSource.allCases, id: \.self) { Text($0.label).tag($0) }
            }.labelsHidden() }
            Toggle("Temperatures in °F", isOn: Binding(get: { settings.fahrenheit }, set: { inFahrenheit in app.store.updateSettings { $0.fahrenheit = inFahrenheit }; app.applyVoiceSettings() }))
            switch settings.weatherSource {
            case .chronicles:
                Text(settings.chroniclesHome.map { "Home: \($0.name)" } ?? "No home city in Chronicles yet (Dashboard → World clocks: the first place is home). Using this device’s location meanwhile.")
                    .font(Theme.rounded(12)).foregroundStyle(Theme.dim)
            case .city:
                HStack {
                    TextField("", text: $cityQuery, prompt: Text(settings.weatherCity?.name ?? "City, e.g. Portland, OR").foregroundStyle(Theme.faint))
                        .textFieldStyle(.plain).onSubmit(findCity).accessibilityLabel("City").fieldBox()
                    Button("Find", action: findCity).buttonStyle(.tap).foregroundStyle(Theme.planAccent).disabled(looking)
                }
                if let status = cityStatus { Text(status).font(Theme.rounded(12)).foregroundStyle(Theme.dim) }
            case .device:
                Text("Uses this \(Self.deviceName)’s approximate location (you’ll be asked once).").font(Theme.rounded(12)).foregroundStyle(Theme.dim)
            }
            if let report = app.weather.report {
                Text("\(app.weather.placeName ?? ""): \(report.line)").font(Theme.rounded(12)).foregroundStyle(Theme.teal)
            } else if let problem = app.weather.problem {
                Text(problem).font(Theme.rounded(12)).foregroundStyle(Theme.rose)
            }
            Caption("Only the place’s coordinates go to Open-Meteo, the free weather service Chronicles uses.", size: 10, color: Theme.dim)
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
        let query = cityQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, !looking else { return }
        looking = true
        cityStatus = "Looking…"
        Task {
            defer { looking = false }
            do {
                let place = try await OpenMeteo.findPlace(query)
                app.store.updateLocalSettings { settings in settings.weatherCity = place; settings.weatherSource = .city }
                cityQuery = ""
                cityStatus = "Weather for \(place.name)."
                await app.weather.refresh(fahrenheit: app.store.settings.fahrenheit, force: true)
            } catch {
                cityStatus = "Couldn’t find “\(query)”. Try adding the state or country."
            }
        }
    }
}
