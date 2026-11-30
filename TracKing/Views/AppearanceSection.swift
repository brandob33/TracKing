import SwiftUI

/// Automatic, light, or dark, picked in Profile. Automatic follows the phone; Light is handy
/// in bright sun even when the phone is in dark mode.
enum AppAppearance: String, CaseIterable, Identifiable {
    case automatic
    case light
    case dark

    /// Where the choice is saved on this phone.
    static let storageKey = "app.appearance"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// `nil` follows the phone's setting.
    var colorScheme: ColorScheme? {
        switch self {
        case .automatic: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// The Appearance section for the coach's and the athlete's Profile.
struct AppearanceSection: View {
    @AppStorage(AppAppearance.storageKey) private var appearance: AppAppearance = .automatic

    var body: some View {
        Section {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppAppearance.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        } header: {
            Text("Appearance")
        } footer: {
            Text("Automatic matches your phone. Light is easier to read in bright sun.")
        }
    }
}
