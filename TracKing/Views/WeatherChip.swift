import SwiftUI
import WeatherKit

/// A small temperature and chance-of-rain chip for the top of the home screens. Tapping it
/// shows the next few hours. It hides itself until there's weather to show.
struct WeatherChip: View {
    private let weather = PracticeWeather.shared
    @State private var showsDetail = false

    var body: some View {
        Group {
            if let current = weather.current {
                Button {
                    showsDetail = true
                } label: {
                    HStack(spacing: Space.half) {
                        Image(systemName: current.symbolName)
                            .symbolRenderingMode(.multicolor)
                        Text(current.conditions.temperatureText)
                            .fontWeight(.semibold)
                        if current.rainChance >= 0.1 {
                            Text("·").foregroundStyle(.tertiary)
                            Image(systemName: "drop.fill")
                                .font(.caption2)
                                .foregroundStyle(Theme.blue)
                            Text(WeatherText.percent(current.rainChance))
                        }
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .padding(.horizontal, Space.s1)
                    .padding(.vertical, Space.half)
                    .background(.thinMaterial, in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityText(current))
                .accessibilityHint("Shows the next few hours")
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.snappy, value: weather.current?.fetchedAt)
        .onAppear { weather.refreshIfNeeded() }
        .sheet(isPresented: $showsDetail) {
            WeatherDetailSheet()
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    private func accessibilityText(_ current: PracticeWeather.Snapshot) -> String {
        var text = "Weather: \(current.conditions.temperatureText)"
        if current.rainChance >= 0.1 {
            text += ", \(WeatherText.percent(current.rainChance)) chance of rain"
        }
        return text
    }
}

/// The next few hours: temperature, rain, and wind now, with Apple Weather's attribution.
private struct WeatherDetailSheet: View {
    private let weather = PracticeWeather.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            ScrollView {
                if let current = weather.current {
                    VStack(alignment: .leading, spacing: Space.s2) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                            Image(systemName: current.symbolName)
                                .symbolRenderingMode(.multicolor)
                                .font(.largeTitle)
                            Text(current.conditions.temperatureText)
                                .font(.system(size: 44, weight: .bold))
                                .monospacedDigit()
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Label(current.conditions.windText, systemImage: "wind")
                                Label("\(WeatherText.percent(current.rainChance)) rain", systemImage: "drop.fill")
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Space.s2) {
                                ForEach(current.hours) { hour in
                                    VStack(spacing: Space.s1) {
                                        Text(hour.date, format: .dateTime.hour())
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Image(systemName: hour.symbolName)
                                            .symbolRenderingMode(.multicolor)
                                            .frame(height: 22)
                                        Text(WeatherText.temperature(hour.temperatureC))
                                            .font(.subheadline.weight(.semibold))
                                        Text(hour.rainChance >= 0.1 ? WeatherText.percent(hour.rainChance) : " ")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(Theme.blue)
                                    }
                                    .monospacedDigit()
                                }
                            }
                            .padding(.vertical, Space.half)
                        }

                        if current.conditions.isNotable, let note = current.conditions.noteText {
                            Label(note, systemImage: current.conditions.isWindy ? "wind" : "thermometer.snowflake")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.goldText)
                        }

                        Text("Reps timed on the Track Board save the temperature and wind with each time, so Analytics can point out windy or cold days.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        attributionView
                    }
                    .padding()
                }
            }
            .navigationTitle("Weather")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// Apple requires its Weather mark and a link to the data sources wherever WeatherKit data shows.
    @ViewBuilder
    private var attributionView: some View {
        if let attribution = weather.attribution {
            HStack(spacing: Space.s1) {
                AsyncImage(url: colorScheme == .dark ? attribution.combinedMarkDarkURL : attribution.combinedMarkLightURL) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Text("Weather").font(.caption.weight(.semibold))
                }
                .frame(height: 12)
                Button("Data sources") {
                    openURL(attribution.legalPageURL)
                }
                .font(.caption)
            }
            .foregroundStyle(.secondary)
        }
    }
}
