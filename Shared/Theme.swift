import SwiftUI
import UIKit

/// The app's colors, in one place. Right now this is a UC Irvine theme: UCI blue and gold.
/// To change the look of the whole app (and the lock screen), change the values here.
///
/// Colors with a light and a dark value switch with the phone's appearance, and are picked
/// so text stays readable in both.
nonisolated enum Theme {
    // MARK: Brand

    /// UCI blue, for links, icons, and anything tappable. Lighter in dark mode so it stays readable.
    static let blue = Color(light: 0x0064A4, dark: 0x5CB0F2)
    /// UCI gold, for fills and outlines. Put `navy` text on it, never white.
    static let gold = Color(hex: 0xFFD200)
    /// UCI gold that's readable as text: darker on a white background, full gold on a dark one.
    static let goldText = Color(light: 0x8A6500, dark: 0xFFD200)
    /// UCI dark blue, for text on gold.
    static let navy = Color(hex: 0x1B3D6D)
    /// The darkest blue, for the lock-screen background.
    static let midnight = Color(hex: 0x002244)

    // MARK: Timing states

    /// The GO button. White text goes on top.
    static let goFill = Color(light: 0x1A8748, dark: 0x1F9A53)
    /// Green text and icons: ready, done, on target.
    static let go = Color(light: 0x1A8748, dark: 0x3DCB7A)
    /// The Finish button. White text goes on top.
    static let finishFill = Color(light: 0x0064A4, dark: 0x1479C2)
    /// Rest countdowns and rest buttons.
    static let rest = Color(light: 0xB85A00, dark: 0xF78D2D)
    /// Rest on the lock screen, which is always dark.
    static let restOnDark = Color(hex: 0xF78D2D)
    /// The outline and progress bar when rest is over and a group is due on the line.
    static let call = Color(light: 0xE0A300, dark: 0xFFD200)

    // MARK: Surfaces

    /// The screen behind the cards: a cool light grey, or near-black with a hint of navy.
    static let screen = Color(light: 0xF3F5F8, dark: 0x0B0F17)
    /// Cards and grouped rows: white, or a dark navy-tinted grey.
    static let card = Color(light: 0xFFFFFF, dark: 0x151B26)
    /// The thin line around cards and between rows.
    static let hairline = Color(light: 0xE3E7EE, dark: 0x252E3D)
    /// Quiet button and chip fills.
    static let quietFill = Color(light: 0xEEF1F5, dark: 0x1F2733)

    // MARK: Shape and spacing

    /// Corner radius for cards.
    static let cardRadius: CGFloat = 16
    /// Corner radius for buttons, including the big GO and Finish.
    static let buttonRadius: CGFloat = 12
    /// The spacing grid. Use multiples of this for padding and gaps.
    static let grid: CGFloat = 8
    /// The width of the lane color stripe on a card's left edge.
    static let stripeWidth: CGFloat = 4
}

// MARK: - Type

/// The app's type scale. Use these instead of one-off font sizes so every screen matches.
/// The text styles are built on the system ones, so they grow with the phone's text size.
/// `clock` and `action` take a fixed size on purpose: clocks and GO/Finish are already huge and
/// sized to fit their cards, so they shrink to fit rather than grow.
nonisolated extension Font {
    /// Big clock and countdown numbers: heavy, slightly narrow, every digit the same width.
    static func clock(_ size: CGFloat) -> Font {
        .system(size: size, weight: .heavy).width(.condensed).monospacedDigit()
    }

    /// A screen's own heading, like a greeting or a workout's name.
    static let screenTitle = Font.title2.weight(.bold)
    /// A card's or a group's name.
    static let cardTitle = Font.headline
    /// A number that matters but isn't the main clock: a split, a result, a stat.
    static let metric = Font.title3.weight(.bold).width(.condensed).monospacedDigit()
    /// Regular text.
    static let bodyText = Font.subheadline
    /// Small uppercase labels for secondary details. Use with `.capsLabel()`.
    static let label = Font.caption.weight(.bold)
    /// Uppercase labels a coach reads at a glance, like "REP 3 OF 6 · 150M". Use with `.keyLabel()`.
    static let keyLabel = Font.footnote.weight(.bold)
    /// Big button titles like GO and Finish.
    static func action(_ size: CGFloat) -> Font {
        .system(size: size, weight: .heavy).width(.condensed)
    }
}

extension View {
    /// The small uppercase label style: bold, tracked, secondary unless a color is given.
    func capsLabel(_ color: Color? = nil) -> some View {
        font(.label)
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
    }

    /// The uppercase label style for what matters mid-workout: a size up from `capsLabel`, in
    /// the primary color, so it stays readable outdoors.
    func keyLabel() -> some View {
        font(.keyLabel)
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(.primary)
    }

    /// A card: padding, the card color, rounded corners, and a hairline edge. No shadow.
    func cardStyle(padding: CGFloat = 14) -> some View {
        self.padding(padding).cardSurface()
    }

    /// The card color, rounded corners, and a hairline edge, without adding padding.
    func cardSurface(radius: CGFloat = Theme.cardRadius) -> some View {
        background(Theme.card, in: .rect(cornerRadius: radius))
            .overlay {
                RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.hairline, lineWidth: 1)
            }
    }
}

/// A filled, low-key button for secondary actions like Pause, +30s, and Skip, so the big GO and
/// Finish stay the only loud things on screen.
struct QuietButtonStyle: ButtonStyle {
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        QuietButtonBody(configuration: configuration, tint: tint)
    }

    private struct QuietButtonBody: View {
        let configuration: ButtonStyleConfiguration
        let tint: Color?
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.primary))
                // 44pt, Apple's minimum tap size, since these get hit in a hurry at the track.
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 10)
                .background((tint?.opacity(0.14) ?? Theme.quietFill), in: .rect(cornerRadius: Theme.buttonRadius))
                .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

nonisolated extension Color {
    /// A color from a hex value like `0x0064A4`.
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    /// A color that uses one hex value in light mode and another in dark mode.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

nonisolated extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
