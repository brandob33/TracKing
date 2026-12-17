import SwiftUI

// Small building blocks for the app's look, built on `Theme`, `Space`, and `Motion`.
// Use these rather than one-off styling, so every screen groups, labels, and moves the same way.

// MARK: - Mode switcher

/// A segmented control with a pill that slides to the selected option. Replaces the stock
/// segmented picker: no outline, a soft grey track, and a white pill that glides between options.
struct ModeSwitcher<Option: Hashable>: View {
    @Binding var selection: Option
    let options: [Option]
    let title: (Option) -> String

    @Namespace private var pill

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                Button {
                    guard !isSelected else { return }
                    withAnimation(Motion.page) { selection = option }
                } label: {
                    Text(title(option))
                        .font(.subheadline.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
                                    .fill(Theme.card)
                                    .shadow(color: .black.opacity(0.08), radius: 4, y: 1)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(Space.half)
        .background(Theme.sunken, in: .rect(cornerRadius: Theme.smallRadius + Space.half, style: .continuous))
        .sensoryFeedback(.selection, trigger: selection)
    }
}

// MARK: - Section header

/// A quiet uppercase heading above a group of cards, with an optional trailing control.
struct SectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .capsLabel()
            Spacer(minLength: Space.s1)
            trailing()
                .font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, Space.half)
        .accessibilityAddTraits(.isHeader)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}

// MARK: - Stat

/// A number with a small label under it, for rows of key numbers. The number is the thing
/// to read; pass `isKey` for the one number on a screen that should catch the eye first.
struct StatView: View {
    let value: String
    let label: String
    var isKey = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.half) {
            Text(value)
                .font(.metric)
                .foregroundStyle(isKey ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .capsLabel()
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Chip

/// A small capsule label. Neutral by default; `isAccent` for the one chip that marks a live state.
struct Chip: View {
    let text: String
    var systemImage: String?
    var isAccent = false

    var body: some View {
        HStack(spacing: Space.half) {
            if let systemImage {
                Image(systemName: systemImage)
                    .imageScale(.small)
            }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(isAccent ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
        .padding(.horizontal, Space.s1)
        .padding(.vertical, Space.half)
        .background(isAccent ? Theme.accentWash : Theme.sunken, in: .capsule)
    }
}

// MARK: - Screen background and lists

extension View {
    /// The neutral screen color behind a whole screen, edge to edge.
    func screenBackground() -> some View {
        background(Theme.screen.ignoresSafeArea())
    }

    /// Lists and Forms on the app's neutral background, with roomy, evenly spaced sections.
    func appListStyle() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.screen.ignoresSafeArea())
            .listSectionSpacing(Space.s3)
    }

    /// Fades and lifts content in as it scrolls onto the screen, and settles it as it leaves.
    /// Subtle on purpose: it should feel smooth, not animated.
    func scrollEntrance() -> some View {
        scrollTransition(.interactive, axis: .vertical) { content, phase in
            content
                .opacity(phase.isIdentity ? 1 : 0.6)
                .scaleEffect(phase.isIdentity ? 1 : 0.97)
        }
    }
}

extension AnyTransition {
    /// For content that replaces other content in place, like switching views or days.
    static var settle: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .offset(y: Space.s1)),
            removal: .opacity
        )
    }
}

#Preview {
    @Previewable @State var mode = "Timing"
    VStack(alignment: .leading, spacing: Space.s3) {
        ModeSwitcher(selection: $mode, options: ["Timing", "Plan", "Results"]) { $0 }
        SectionHeader("Today") { Button("See All") {} }
        HStack {
            StatView(value: "12", label: "Reps", isKey: true)
            StatView(value: "24.31", label: "Best")
            StatView(value: "3", label: "Groups")
        }
        .cardStyle()
        HStack {
            Chip(text: "Running", isAccent: true)
            Chip(text: "Rest", systemImage: "timer")
        }
    }
    .padding(Space.screen)
    .frame(maxHeight: .infinity, alignment: .top)
    .screenBackground()
}
