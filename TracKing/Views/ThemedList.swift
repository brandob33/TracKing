import SwiftUI

extension View {
    /// Gives a List or Form the same background as Today (`Theme.screen`), in place of the
    /// system's plain black or grey, so every screen matches. Its rows use `Theme.card`.
    func themedList() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.screen.ignoresSafeArea())
    }
}
