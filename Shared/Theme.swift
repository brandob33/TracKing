import SwiftUI
import UIKit

/// The app's design system, in one place: colors, spacing, shapes, type, and motion.
///
/// The look is strictly neutral with one accent. Greys do the grouping (a slightly darker
/// screen behind white cards, a soft fill for controls inside a card), so there are no
/// outlines or boxes around things. The accent, UCI blue, is saved for what matters most on
/// a screen: the main action, the live state, and the number to look at. Everything else is
/// ink (near-black, or near-white in dark mode) or one of its quieter greys.
///
/// To change the look of the whole app (and the lock screen), change the values here.
/// Colors with a light and a dark value switch with the app's appearance, and are picked
/// so text stays readable in both.
nonisolated enum Theme {
    // MARK: The accent

    /// The one accent color, for text, icons, and anything tappable. Lighter in dark mode so
    /// it stays readable on near-black.
    static let accent = Color(light: 0x0064A4, dark: 0x5CB0F2)
    /// The accent as a fill with white text on top: the main button on a screen, like GO.
    /// A touch deeper than `accent` in dark mode so white text on it stays readable.
    static let accentFill = Color(light: 0x0064A4, dark: 0x1673C4)
    /// A soft wash of the accent, for a selected chip or an on-target time.
    static let accentWash = Color(light: 0xE5F0F8, dark: 0x0F2A42)

    // MARK: Ink and neutrals

    /// Near-black (near-white in dark mode). The second loudest thing on a screen after the
    /// accent, like the Finish button, which needs to be big but not the same color as GO.
    static let ink = Color(light: 0x111113, dark: 0xF5F5F7)
    /// Text and icons that go on `ink`.
    static let onInk = Color(light: 0xFFFFFF, dark: 0x111113)
    /// Secondary text with a fixed value, for places `.secondary` can't reach (like fills).
    static let mutedInk = Color(light: 0x6E6E73, dark: 0x98989D)
    /// The quietest text: placeholders, empty cells, and disabled numbers.
    static let faintInk = Color(light: 0xAEAEB2, dark: 0x636366)

    // MARK: Surfaces

    /// The screen behind everything. Matches iOS's own grouped background, so lists and
    /// custom screens look the same.
    static let screen = Color(light: 0xF2F2F7, dark: 0x000000)
    /// Cards and grouped rows, one step up from the screen.
    static let card = Color(light: 0xFFFFFF, dark: 0x1C1C1E)
    /// A step below the card, for things grouped inside a card: a clock well, a time cell,
    /// a quiet button. Also used for quiet chips on the screen.
    static let sunken = Color(light: 0xF2F2F7, dark: 0x2C2C2E)
    /// Quiet button and chip fills. The same as `sunken`.
    static let quietFill = sunken
    /// A divider, used sparingly: inside long lists, never around cards.
    static let hairline = Color(light: 0xE5E5EA, dark: 0x2C2C2E)

    // MARK: Brand (logo and lock screen only)

    /// UCI blue. The same as the accent in light mode.
    static let blue = accent
    /// UCI gold. Only the logo uses it now; everything else is neutral or the accent.
    static let gold = Color(hex: 0xFFD200)
    /// Kept for older code: the crown for a training best, now the accent.
    static let goldText = accent
    /// UCI dark blue, for text on gold.
    static let navy = Color(hex: 0x1B3D6D)
    /// The darkest blue, for the lock-screen background.
    static let midnight = Color(hex: 0x0B0B0D)

    // MARK: Timing states

    /// The GO button: the accent. White text goes on top.
    static let goFill = accentFill
    /// Ready, done, and on target: the accent.
    static let go = accent
    /// The Finish button: ink, so it's as big and clear as GO but can't be mistaken for it.
    /// Put `onInk` on top.
    static let finishFill = ink
    /// Rest countdowns and "off pace". Neutral on purpose: rest is waiting, not an alarm.
    static let rest = mutedInk
    /// Rest on the lock screen, which is always dark.
    static let restOnDark = Color(hex: 0xC7C7CC)
    /// Rest is over and a group is due on the line: the accent, so it's the thing to look at.
    static let call = accent

    // MARK: Shape

    /// Corner radius for cards.
    static let cardRadius: CGFloat = 20
    /// Corner radius for buttons, including the big GO and Finish.
    static let buttonRadius: CGFloat = 14
    /// Corner radius for small things inside a card: time cells, chips, fields.
    static let smallRadius: CGFloat = 10
    /// The spacing grid. Use `Space` for padding and gaps.
    static let grid: CGFloat = 8
    /// Kept for older code. Cards no longer have a colored stripe.
    static let stripeWidth: CGFloat = 0
}

// MARK: - Spacing

/// The 8-point spacing scale. Every padding and gap in the app is one of these.
/// `half` is only for text that belongs together, like a title and its subtitle.
nonisolated enum Space {
    static let half: CGFloat = 4
    static let s1: CGFloat = 8
    static let s2: CGFloat = 16
    static let s3: CGFloat = 24
    static let s4: CGFloat = 32
    static let s5: CGFloat = 40
    static let s6: CGFloat = 48
    /// The side margin of every screen.
    static let screen: CGFloat = 16
    /// The padding inside a card.
    static let card: CGFloat = 16
}

// MARK: - Motion

/// The app's animations, so everything moves the same way: quick and settled, never bouncy.
nonisolated enum Motion {
    /// State changes on a card: ready to running to rest.
    static let state = Animation.snappy(duration: 0.32)
    /// Moving between views and tabs inside a screen.
    static let page = Animation.smooth(duration: 0.36)
    /// A press on a button.
    static let press = Animation.spring(response: 0.22, dampingFraction: 0.75)
    /// Things appearing in a list.
    static let appear = Animation.smooth(duration: 0.28)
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

    /// The biggest heading on a screen, like the workout's name at the top of Today.
    static let display = Font.largeTitle.weight(.bold)
    /// A screen's own heading, like a greeting or a workout's name.
    static let screenTitle = Font.title2.weight(.bold)
    /// A card's or a group's name.
    static let cardTitle = Font.headline
    /// A number that matters but isn't the main clock: a split, a result, a stat.
    static let metric = Font.title3.weight(.bold).width(.condensed).monospacedDigit()
    /// Regular text.
    static let bodyText = Font.subheadline
    /// Small uppercase labels for secondary details. Use with `.capsLabel()`.
    static let label = Font.caption.weight(.semibold)
    /// Uppercase labels a coach reads at a glance, like "REP 3 OF 6 · 150M". Use with `.keyLabel()`.
    static let keyLabel = Font.footnote.weight(.semibold)
    /// Big button titles like GO and Finish.
    static func action(_ size: CGFloat) -> Font {
        .system(size: size, weight: .heavy).width(.condensed)
    }
}

extension View {
    /// The small uppercase label style: tracked, secondary unless a color is given.
    func capsLabel(_ color: Color? = nil) -> some View {
        font(.label)
            .textCase(.uppercase)
            .tracking(0.8)
            .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
    }

    /// The uppercase label style for what matters mid-workout: a size up from `capsLabel`, in
    /// the secondary color, so it sits under the numbers without competing with them.
    func keyLabel() -> some View {
        font(.keyLabel)
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }

    /// A card: padding, the card color, and rounded corners. No outline and no shadow: the
    /// step from the screen's grey to the card's white is what groups things.
    func cardStyle(padding: CGFloat = Space.card) -> some View {
        self.padding(padding).cardSurface()
    }

    /// The card color and rounded corners, without adding padding.
    func cardSurface(radius: CGFloat = Theme.cardRadius) -> some View {
        background(Theme.card, in: .rect(cornerRadius: radius, style: .continuous))
    }

    /// A soft grey well inside a card, for grouping a few things without a box.
    func sunkenSurface(radius: CGFloat = Theme.smallRadius) -> some View {
        background(Theme.sunken, in: .rect(cornerRadius: radius, style: .continuous))
    }
}

/// A filled, low-key button for secondary actions like Pause, +30s, and Skip, so the big GO and
/// Finish stay the only loud things on screen. Always a neutral fill; a tint only colors the
/// label, and only the accent should be passed.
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
                .padding(.horizontal, Space.s1)
                .background(Theme.quietFill, in: .rect(cornerRadius: Theme.buttonRadius, style: .continuous))
                .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(Motion.press, value: configuration.isPressed)
        }
    }
}

/// The main action on a screen that isn't a timing pad: a full-width accent button.
/// Use one per screen at most.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PrimaryButtonBody(configuration: configuration)
    }

    private struct PrimaryButtonBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .padding(.horizontal, Space.s2)
                .background(Theme.accentFill, in: .rect(cornerRadius: Theme.buttonRadius, style: .continuous))
                .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.35)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(Motion.press, value: configuration.isPressed)
        }
    }
}

/// Makes any tappable card or row shrink a little while pressed, so it feels physical.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Motion.press, value: configuration.isPressed)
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
