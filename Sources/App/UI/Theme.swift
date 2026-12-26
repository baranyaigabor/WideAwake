import SharedKit
import SwiftUI

/// Design tokens of the high-contrast dark interface.
enum Theme {
    /// Width of the menu bar popover.
    static let popoverWidth: CGFloat = 340

    /// Colors of the interface. All values are tuned for a dark appearance.
    enum Palette {
        static let background = Color(red: 0.04, green: 0.04, blue: 0.05)
        static let surface = Color(red: 0.09, green: 0.09, blue: 0.10)
        static let surfaceSelected = Color(red: 0.14, green: 0.14, blue: 0.16)
        static let divider = Color.white.opacity(0.12)
        static let textPrimary = Color.white
        static let textSecondary = Color.white.opacity(0.62)
        static let inactive = Color(red: 0.56, green: 0.56, blue: 0.58)
        static let active = Color(red: 0.19, green: 0.82, blue: 0.35)
        static let warning = Color(red: 1.00, green: 0.80, blue: 0.00)
        static let critical = Color(red: 1.00, green: 0.27, blue: 0.23)
    }

    /// Spacing scale in points.
    enum Spacing {
        static let tight: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
    }

    /// Corner radii in points.
    enum Radius {
        static let control: CGFloat = 8
        static let card: CGFloat = 10
    }

    /// Typography. Numbers use monospaced digits so countdowns and readings do not jitter.
    enum Fonts {
        static let title = Font.system(size: 15, weight: .semibold)
        static let body = Font.system(size: 13, weight: .regular)
        static let bodyEmphasized = Font.system(size: 13, weight: .medium)
        static let caption = Font.system(size: 11, weight: .regular)
        static let countdown = Font.system(size: 13, weight: .medium, design: .monospaced)
        static let telemetry = Font.system(size: 12, weight: .medium, design: .monospaced)
    }

    /// Tuned motion curves and springs shared across the interface.
    enum Motion {
        static let snappy = Animation.spring(response: 0.24, dampingFraction: 0.88)
        static let smooth = Animation.spring(response: 0.32, dampingFraction: 0.92)
        static let press = Animation.easeOut(duration: 0.10)
        static let hover = Animation.easeOut(duration: 0.14)
        static let reduced = Animation.easeInOut(duration: 0.15)

        /// Returns `normal` unless the user has requested reduced motion.
        static func animation(_ normal: Animation, reduceMotion: Bool) -> Animation {
            reduceMotion ? reduced : normal
        }
    }

    /// Semantic color of a status indicator state.
    static func color(for status: StatusColor) -> Color {
        switch status {
        case .gray: return Palette.inactive
        case .green: return Palette.active
        case .yellow: return Palette.warning
        case .red: return Palette.critical
        }
    }
}

/// Filled card used for selectable rows and chips.
struct CardBackground: ViewModifier {
    let isSelected: Bool
    var isHovered: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let fill: Color = {
            if isSelected { return Theme.Palette.surfaceSelected }
            if isHovered { return Theme.Palette.surfaceSelected.opacity(0.65) }
            return Theme.Palette.surface
        }()

        let stroke: Color = {
            if isSelected { return Theme.Palette.textPrimary.opacity(0.7) }
            if isHovered { return Theme.Palette.textPrimary.opacity(0.28) }
            return Theme.Palette.divider
        }()

        content
            .background(fill)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.card)
                    .stroke(stroke, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
            .animation(Theme.Motion.animation(Theme.Motion.hover, reduceMotion: reduceMotion), value: isHovered)
            .animation(Theme.Motion.animation(Theme.Motion.snappy, reduceMotion: reduceMotion), value: isSelected)
    }
}

/// Button style that applies an instant, subtle scale-down on press.
struct TactileButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.97
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1.0)
            .opacity(configuration.isPressed && reduceMotion ? 0.72 : 1.0)
            .animation(
                Theme.Motion.animation(Theme.Motion.press, reduceMotion: reduceMotion),
                value: configuration.isPressed
            )
    }
}

extension View {
    /// Keeps keyboard focus, and its blue ring, off a control of the menu. The first control would
    /// otherwise be highlighted every time the menu opens.
    @ViewBuilder
    func withoutFocusHighlight() -> some View {
        if #available(macOS 14, *) {
            focusable(false).focusEffectDisabled()
        } else {
            focusable(false)
        }
    }

    /// Applies the card background, highlighted when selected or hovered.
    func card(isSelected: Bool = false, isHovered: Bool = false) -> some View {
        modifier(CardBackground(isSelected: isSelected, isHovered: isHovered))
    }
}
