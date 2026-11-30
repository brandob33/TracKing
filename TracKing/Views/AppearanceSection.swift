import SwiftUI

/// Light or dark, picked in Profile. The whole app uses it no matter what the phone's own
/// appearance is set to.
enum AppAppearance: String, CaseIterable, Identifiable {
    case light
    case dark

    /// Where the choice is saved on this phone.
    static let storageKey = "app.appearance"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme {
        switch self {
        case .light: .light
        case .dark: .dark
        }
    }
}

/// The Appearance section for the coach's and the athlete's Profile.
struct AppearanceSection: View {
    @AppStorage(AppAppearance.storageKey) private var appearance: AppAppearance = .light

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
            Text("The app always uses this, whatever your phone is set to.")
        }
    }
}
