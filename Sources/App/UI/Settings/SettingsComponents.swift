import SharedKit
import SwiftUI

/// Colors of the Settings window: deep charcoal surfaces with crisp white text.
enum SettingsPalette {
    static let background = Color(red: 0.05, green: 0.05, blue: 0.06)
    static let card = Color(red: 0.10, green: 0.10, blue: 0.115)
    static let field = Color(red: 0.16, green: 0.16, blue: 0.18)
    static let divider = Color.white.opacity(0.10)
    static let primaryText = Color.white
    static let secondaryText = Color.white.opacity(0.62)
}

/// Semantic color of a status badge.
enum BadgeTone {
    case gray
    case green
    case yellow
    case red

    var color: Color {
        switch self {
        case .gray: return Color(white: 0.62)
        case .green: return Color(red: 0.20, green: 0.78, blue: 0.35)
        case .yellow: return Color(red: 1.0, green: 0.80, blue: 0.0)
        case .red: return Color(red: 1.0, green: 0.27, blue: 0.23)
        }
    }
}

/// Scrollable container shared by every Settings tab.
struct SettingsPage<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                content
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SettingsPalette.background)
    }
}

/// Icon shown to the left of a section title.
enum SettingsIcon {
    /// SF Symbol name.
    case symbol(String)
    /// Template image name from the asset catalog.
    case asset(String)
}

/// Renders a `SettingsIcon` at the size used in section headers.
private struct SettingsSectionIcon: View {
    let icon: SettingsIcon

    var body: some View {
        Group {
            switch icon {
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: 12, weight: .semibold))
            case .asset(let name):
                Image(name)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
            }
        }
        .foregroundColor(SettingsPalette.primaryText)
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

/// Clips its single child to an animated fraction of its natural height.
private struct CollapseLayout: Layout {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) else {
            return .zero
        }
        return CGSize(width: size.width, height: max(0, size.height * progress))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: nil)
        )
    }
}

/// Expands or collapses its content with an animated, clipped height.
///
/// Collapsed content stays in the view tree, faded out and disabled and hidden from accessibility.
private struct CollapsibleContent<Content: View>: View {
    let isExpanded: Bool
    private let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(isExpanded: Bool, @ViewBuilder content: () -> Content) {
        self.isExpanded = isExpanded
        self.content = content()
    }

    var body: some View {
        CollapseLayout(progress: isExpanded ? 1 : 0) {
            content
                .opacity(isExpanded ? 1 : 0)
                .animation(SettingsMotion.collapseFade(isExpanded: isExpanded, reduceMotion: reduceMotion), value: isExpanded)
        }
        .padding(.horizontal, 4)
        .clipped()
        .padding(.horizontal, -4)      // leaves room for focus rings
        .animation(reduceMotion ? nil : SettingsMotion.collapse(isExpanded: isExpanded), value: isExpanded)
        .disabled(!isExpanded)
        .accessibilityHidden(!isExpanded)
    }
}

/// Titled card that groups related controls.
///
/// When `isOn` is passed, a switch sits right-aligned in the title row (titled with `title`).
/// The content and footnote stay in the view tree while it is off, collapsed to zero height,
/// faded out and disabled. An off card shows just its title row. Without `isOn` the card is a
/// plain, always-expanded section.
struct SettingsSection<Content: View>: View {
    private let title: String
    private let icon: SettingsIcon?
    private let isOn: Binding<Bool>?
    private let footnote: String?
    private let content: Content

    init(
        title: String,
        icon: SettingsIcon? = nil,
        isOn: Binding<Bool>? = nil,
        footnote: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.isOn = isOn
        self.footnote = footnote
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 7) {
                if let icon {
                    SettingsSectionIcon(icon: icon)
                }
                Text(title.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1)
                    .foregroundColor(SettingsPalette.secondaryText)
                if let isOn {
                    Spacer(minLength: 12)
                    Toggle(title, isOn: isOn)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(BadgeTone.green.color)
                }
            }
            sectionBody
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(SettingsPalette.card))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(SettingsPalette.divider, lineWidth: 1))
    }

    @ViewBuilder
    private var sectionBody: some View {
        if let isOn {
            CollapsibleContent(isExpanded: isOn.wrappedValue) {
                bodyStack
            }
        } else {
            bodyStack
        }
    }

    private var bodyStack: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                content
            }
            if let footnote {
                Text(footnote)
                    .font(.system(size: 11))
                    .foregroundColor(SettingsPalette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 12)
    }
}

/// Label with an optional detail line on the left and a control on the right.
struct SettingsRow<Trailing: View>: View {
    private let title: String
    private let detail: String?
    private let trailing: Trailing

    init(_ title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(SettingsPalette.primaryText)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundColor(SettingsPalette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
    }
}

/// Switch row bound to a boolean.
struct SettingsToggleRow: View {
    private let title: String
    private let detail: String?
    private let isOn: Binding<Bool>

    init(_ title: String, detail: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self.isOn = isOn
    }

    var body: some View {
        SettingsRow(title, detail: detail) {
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(BadgeTone.green.color)
        }
    }
}

/// Thin separator between rows of a section.
struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(SettingsPalette.divider)
            .frame(height: 1)
    }
}

/// Shared motion presets for the Settings window.
enum SettingsMotion {
    static let snappy: Animation = .spring(response: 0.24, dampingFraction: 0.88)
    static let smooth: Animation = .spring(response: 0.30, dampingFraction: 0.92)
    static let press: Animation = .easeOut(duration: 0.10)
    static let hover: Animation = .easeOut(duration: 0.14)
    static let reduced: Animation = .easeInOut(duration: 0.15)

    static func animation(_ normal: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : normal
    }

    static func reveal(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top))
    }

    /// Height animation for a collapsible section. Opening is slightly slower than closing.
    static func collapse(isExpanded: Bool) -> Animation {
        isExpanded
            ? .spring(response: 0.36, dampingFraction: 1)
            : .spring(response: 0.28, dampingFraction: 1)
    }

    /// Fade for collapsible content. On open it waits for the height to start moving.
    static func collapseFade(isExpanded: Bool, reduceMotion: Bool) -> Animation {
        if reduceMotion { return reduced }
        return isExpanded
            ? .easeOut(duration: 0.20).delay(0.06)
            : .easeOut(duration: 0.12)
    }
}

/// Colored status pill.
struct SettingsBadge: View {
    private let text: String
    private let tone: BadgeTone

    init(_ text: String, tone: BadgeTone) {
        self.text = text
        self.tone = tone
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tone.color)
                .frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(tone.color)
                .contentTransition(.opacity)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(tone.color.opacity(0.16)))
        .animation(.easeInOut(duration: 0.18), value: tone)
        .animation(.easeInOut(duration: 0.18), value: text)
    }
}

/// Flat button used throughout the Settings window.
struct SettingsButtonStyle: ButtonStyle {
    /// Visual weight of the button.
    enum Kind {
        case neutral
        case prominent
        case destructive
    }

    var kind: Kind = .neutral

    func makeBody(configuration: Configuration) -> some View {
        SettingsButtonBody(kind: kind, configuration: configuration)
    }
}

private struct SettingsButtonBody: View {
    let kind: SettingsButtonStyle.Kind
    let configuration: ButtonStyle.Configuration

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let isActivePress = configuration.isPressed && isEnabled
        let isActiveHover = isHovered && isEnabled && !isActivePress

        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundColor(foreground)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(background.opacity(isActivePress ? 0.72 : 1))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(hoverOverlay.opacity(isActiveHover ? hoverOverlayOpacity : 0))
                    )
            )
            .scaleEffect(isActivePress && !reduceMotion ? 0.96 : 1.0)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(SettingsMotion.animation(SettingsMotion.press, reduceMotion: reduceMotion), value: configuration.isPressed)
            .animation(SettingsMotion.animation(SettingsMotion.hover, reduceMotion: reduceMotion), value: isHovered)
            .onHover { isHovered = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .neutral: return SettingsPalette.primaryText
        case .prominent: return .black
        case .destructive: return BadgeTone.red.color
        }
    }

    private var background: Color {
        switch kind {
        case .neutral: return SettingsPalette.field
        case .prominent: return .white
        case .destructive: return BadgeTone.red.color.opacity(0.16)
        }
    }

    private var hoverOverlay: Color {
        switch kind {
        case .neutral, .destructive: return .white
        case .prominent: return .black
        }
    }

    private var hoverOverlayOpacity: Double {
        switch kind {
        case .neutral: return 0.08
        case .prominent: return 0.08
        case .destructive: return 0.07
        }
    }
}

extension View {
    /// Dark rounded background for text fields.
    func settingsField() -> some View {
        textFieldStyle(.plain)
            .font(.system(size: 12))
            .foregroundColor(SettingsPalette.primaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7).fill(SettingsPalette.field))
    }

    /// Removes the default macOS focus ring while keeping macOS 13 compatibility.
    @ViewBuilder
    func disableSettingsFocusRing() -> some View {
        if #available(macOS 14.0, *) {
            self.focusEffectDisabled()
        } else {
            self.focusable(false)
        }
    }
}

/// Custom monochrome dark dropdown replacing native macOS menu pickers.
struct SettingsDropdown<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String
    var width: CGFloat = 170

    @State private var isOpen = false
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 8) {
                Text(label(selection))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(SettingsPalette.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(isHovered || isOpen ? SettingsPalette.primaryText : SettingsPalette.secondaryText)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.horizontal, 10)
            .frame(width: width, height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(SettingsPalette.field)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(Color.white.opacity(isHovered || isOpen ? 0.06 : 0))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(isOpen ? Color.white.opacity(0.32) : SettingsPalette.divider, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disableSettingsFocusRing()
        .opacity(isEnabled ? 1 : 0.45)
        .animation(SettingsMotion.animation(SettingsMotion.hover, reduceMotion: reduceMotion), value: isHovered)
        .animation(SettingsMotion.animation(SettingsMotion.snappy, reduceMotion: reduceMotion), value: isOpen)
        .onHover { isHovered = $0 }
        .popover(isPresented: $isOpen, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(options, id: \.self) { option in
                    DropdownOptionRow(
                        title: label(option),
                        isSelected: option == selection,
                        isDisabled: false
                    ) {
                        withAnimation(SettingsMotion.animation(SettingsMotion.snappy, reduceMotion: reduceMotion)) {
                            selection = option
                        }
                        isOpen = false
                    }
                }
            }
            .padding(6)
            .frame(minWidth: max(width, 160))
            .background(SettingsPalette.card)
            .preferredColorScheme(.dark)
        }
    }
}

/// Custom monochrome dark action menu for picking items such as running applications.
struct SettingsActionDropdown<Item: Hashable>: View {
    let title: String
    let items: [Item]
    let emptyText: String
    let label: (Item) -> String
    let isItemDisabled: (Item) -> Bool
    let onSelect: (Item) -> Void

    @State private var isOpen = false
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(SettingsPalette.primaryText)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(isHovered || isOpen ? SettingsPalette.primaryText : SettingsPalette.secondaryText)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(SettingsPalette.field)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(Color.white.opacity(isHovered || isOpen ? 0.08 : 0))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(isOpen ? Color.white.opacity(0.32) : SettingsPalette.divider, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disableSettingsFocusRing()
        .opacity(isEnabled ? 1 : 0.45)
        .animation(SettingsMotion.animation(SettingsMotion.hover, reduceMotion: reduceMotion), value: isHovered)
        .animation(SettingsMotion.animation(SettingsMotion.snappy, reduceMotion: reduceMotion), value: isOpen)
        .onHover { isHovered = $0 }
        .popover(isPresented: $isOpen, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            Group {
                if items.isEmpty {
                    Text(emptyText)
                        .font(.system(size: 12))
                        .foregroundColor(SettingsPalette.secondaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(items, id: \.self) { item in
                                let disabled = isItemDisabled(item)
                                DropdownOptionRow(
                                    title: label(item),
                                    isSelected: disabled,
                                    isDisabled: disabled
                                ) {
                                    onSelect(item)
                                    isOpen = false
                                }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 240)
                }
            }
            .frame(minWidth: 210)
            .background(SettingsPalette.card)
            .preferredColorScheme(.dark)
        }
    }
}

private struct DropdownOptionRow: View {
    let title: String
    let isSelected: Bool
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(isSelected ? SettingsPalette.primaryText : .clear)
                    .frame(width: 12)
                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundColor(isDisabled ? SettingsPalette.secondaryText : SettingsPalette.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(rowBackground)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disableSettingsFocusRing()
        .disabled(isDisabled)
        .animation(SettingsMotion.animation(SettingsMotion.hover, reduceMotion: reduceMotion), value: isHovered)
        .onHover { isHovered = $0 }
    }

    private var rowBackground: Color {
        if isHovered && !isDisabled {
            return Color.white.opacity(0.14)
        }
        if isSelected && !isDisabled {
            return Color.white.opacity(0.08)
        }
        return .clear
    }
}

extension SessionCoordinator {
    /// Two-way binding to one setting. Writes go through `updateConfig` so they are persisted and applied.
    func binding<Value>(_ keyPath: WritableKeyPath<AppConfig, Value>) -> Binding<Value> {
        Binding(
            get: { self.config[keyPath: keyPath] },
            set: { newValue in self.updateConfig { $0[keyPath: keyPath] = newValue } }
        )
    }
}

extension Binding where Value == Int {
    /// Adapter for controls that work with `Double`, such as `Slider`.
    func doubleValue() -> Binding<Double> {
        Binding<Double>(
            get: { Double(wrappedValue) },
            set: { wrappedValue = Int($0.rounded()) }
        )
    }
}
