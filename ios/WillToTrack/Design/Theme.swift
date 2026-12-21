import SwiftUI
import UIKit

/// WillToTrack's design system — one place for spacing, colour, type, motion and the few
/// components every screen shares. Built on Apple's WWDC guidance (Designing Fluid Interfaces,
/// UI Typography): system font, rounded figures for numbers, solid content cards on a grouped
/// background, Liquid Glass only for floating controls, critically damped springs, instant press
/// feedback, Reduce Motion respected.
enum Theme {
    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 28
    }

    static let cardRadius: CGFloat = 22
    static let tileRadius: CGFloat = 18

    /// Springs, not fixed-duration curves: they start from the current on-screen value, so any
    /// change can interrupt them. Damping 1 = no overshoot (nothing here is thrown or flicked).
    enum Motion {
        static let standard = Animation.spring(response: 0.35, dampingFraction: 1)
        static let press = Animation.spring(response: 0.18, dampingFraction: 1)
        /// Rings filling: slower, so the number reads as being measured.
        static let ring = Animation.spring(response: 0.9, dampingFraction: 1)

        /// nil under Reduce Motion: values change in place.
        static func ifAllowed(_ animation: Animation, reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : animation
        }
    }

    /// Each metric keeps one colour everywhere (dials, tiles, charts, widgets).
    enum Palette {
        static let strain = Color.blue
        static let sleep = Color.indigo
        static let hrv = Color.green
        static let restingHR = Color.pink
        static let vo2 = Color.teal
        static let load = Color.orange
        static let journal = Color.purple
        static let strength = Color.orange
        static let cardio = Color.green

        /// Recovery bands: red < 34, yellow 34–66, green ≥ 67.
        static func recovery(_ value: Double?) -> Color {
            guard let value else { return .gray }
            return value < 34 ? .red : value < 67 ? .yellow : .green
        }
    }
}

// MARK: - Type

extension Font {
    /// Big metric numbers: SF Rounded, tabular figures.
    static func metric(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

/// Small uppercase label above a group ("RECOVERY", "THIS WEEK"): small text gets slightly
/// positive tracking so it stays legible.
struct Eyebrow: View {
    let text: String
    var color: Color = .secondary

    init(_ text: String, color: Color = .secondary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(color)
    }
}

// MARK: - Surfaces

extension View {
    /// A solid content card on the grouped background (content stays opaque; glass is for
    /// floating controls only).
    func card(padding: CGFloat = Theme.Space.l, radius: CGFloat = Theme.cardRadius) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// The page behind cards.
    func groupedBackground() -> some View {
        background(Color(.systemGroupedBackground).ignoresSafeArea())
    }
}

/// Feedback on touch-down, not on release: shrinks a touch while pressed, springs back.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Theme.Motion.press, value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

/// An SF Symbol on a tinted circle (card and row headers).
struct SymbolBadge: View {
    let systemName: String
    let tint: Color
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.15), in: Circle())
            .accessibilityHidden(true)
    }
}

/// Settings-style icon: white symbol on a coloured rounded square.
struct RowIcon: View {
    let systemName: String
    let tint: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 29, height: 29)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A list row label with a RowIcon.
struct IconLabel: View {
    let title: String
    let systemName: String
    let tint: Color
    var subtitle: String?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
        } icon: {
            RowIcon(systemName: systemName, tint: tint)
        }
    }
}

/// Card title row: badge, title, optional trailing accessory.
struct CardHeader<Trailing: View>: View {
    let title: String
    let systemName: String
    let tint: Color
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            SymbolBadge(systemName: systemName, tint: tint, size: 24)
            Text(title).font(.subheadline.weight(.semibold))
            Spacer(minLength: 0)
            trailing
        }
    }
}

extension CardHeader where Trailing == EmptyView {
    init(title: String, systemName: String, tint: Color) {
        self.init(title: title, systemName: systemName, tint: tint) { EmptyView() }
    }
}

/// "72%" with the unit smaller and lighter than the number.
struct MetricValue: View {
    let value: String
    var unit: String?
    var size: CGFloat = 28

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(value)
                .font(.metric(size))
                .monospacedDigit()
                .contentTransition(.numericText())
            if let unit {
                Text(unit)
                    .font(.metric(size * 0.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
