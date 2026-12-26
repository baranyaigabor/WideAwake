import SharedKit
import SwiftUI

/// Radio list of the two closed-lid operating modes.
struct ModeSelectorView: View {
    private static let visibleModes: [AppMode] = [.closedLidOnline, .offline]

    @ObservedObject var model: PopoverModel
    let onModeChange: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Theme.Spacing.small) {
            ForEach(Self.visibleModes, id: \.self) { mode in
                ModeRowView(
                    mode: mode,
                    isSelected: model.mode == mode,
                    onSelect: {
                        withAnimation(Theme.Motion.animation(Theme.Motion.smooth, reduceMotion: reduceMotion)) {
                            model.mode = mode
                            model.offlineKeepsAwakeOnLidClosed = true
                            onModeChange()
                        }
                    }
                )
            }
        }
    }
}

private struct ModeRowView: View {
    let mode: AppMode
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: Theme.Spacing.medium) {
                Image(systemName: Self.symbol(for: mode))
                    .frame(width: 20)
                    .foregroundColor(isSelected ? Theme.Palette.textPrimary : Theme.Palette.textSecondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.title(for: mode))
                        .font(Theme.Fonts.bodyEmphasized)
                        .foregroundColor(Theme.Palette.textPrimary)
                    Text(Self.detail(for: mode))
                        .font(Theme.Fonts.caption)
                        .foregroundColor(Theme.Palette.textSecondary)
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(Theme.Fonts.caption)
                        .foregroundColor(Theme.Palette.textPrimary)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.985))
        .withoutFocusHighlight()
        .padding(Theme.Spacing.medium)
        .card(isSelected: isSelected, isHovered: isHovered)
        .animation(Theme.Motion.animation(Theme.Motion.snappy, reduceMotion: reduceMotion), value: isSelected)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private static func symbol(for mode: AppMode) -> String {
        switch mode {
        case .closedLidOnline: return "laptopcomputer"
        case .offline: return "wifi.slash"
        case .standard: return "sun.max"
        }
    }

    private static func title(for mode: AppMode) -> String {
        switch mode {
        case .closedLidOnline: return "Keep Awake + Network"
        case .offline: return "Keep Awake Offline"
        case .standard: return mode.displayName
        }
    }

    private static func detail(for mode: AppMode) -> String {
        switch mode {
        case .closedLidOnline: return "Lid closed stays awake, network stays on"
        case .offline: return "Lid closed stays awake, Wi-Fi turned off"
        case .standard: return "Normal sleep when the lid closes"
        }
    }
}

/// Quick duration chips and the custom duration disclosure.
struct DurationSelectorView: View {
    @ObservedObject var model: PopoverModel
    let onDurationChange: () -> Void

    @Namespace private var presetNamespace
    @Namespace private var customStyleNamespace
    @Namespace private var meridiemNamespace
    @FocusState private var isDurationFocused: Bool
    @State private var isCustomHovered = false
    /// The last validation message, kept so the text stays in place while it collapses.
    @State private var shownValidationMessage = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.Spacing.small), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            LazyVGrid(columns: columns, spacing: Theme.Spacing.small) {
                ForEach(DurationPreset.allCases) { preset in
                    PresetChipView(
                        preset: preset,
                        isSelected: model.duration == preset.spec,
                        namespace: presetNamespace
                    ) {
                        withAnimation(Theme.Motion.animation(Theme.Motion.snappy, reduceMotion: reduceMotion)) {
                            model.duration = preset.spec
                            onDurationChange()
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                customDisclosure
                // The window follows the content's size, so the height itself has to animate. With a
                // transition the window would jump to its final size and cut off or shift the menu.
                CollapsibleContent(isExpanded: model.isCustomExpanded) {
                    customPanel
                        .padding(.top, Theme.Spacing.small)
                }
            }
        }
    }

    private var customDisclosure: some View {
        Button {
            model.isCustomExpanded.toggle()
        } label: {
            HStack {
                Text("Custom / Until")
                    .font(Theme.Fonts.bodyEmphasized)
                    .foregroundColor(Theme.Palette.textPrimary)
                if model.isCustomDurationSelected {
                    Circle()
                        .fill(Theme.Palette.active)
                        .frame(width: 6, height: 6)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                Spacer()
                Image(systemName: "chevron.down")
                    .font(Theme.Fonts.caption)
                    .foregroundColor(Theme.Palette.textSecondary)
                    .rotationEffect(.degrees(model.isCustomExpanded ? 180 : 0))
                    .animation(
                        Theme.Motion.animation(
                            SettingsMotion.collapse(isExpanded: model.isCustomExpanded),
                            reduceMotion: reduceMotion
                        ),
                        value: model.isCustomExpanded
                    )
            }
            .padding(.horizontal, Theme.Spacing.medium)
            .frame(height: 30)
            .card(isSelected: model.isCustomDurationSelected, isHovered: isCustomHovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.985))
        .withoutFocusHighlight()
        .onHover { hovering in
            isCustomHovered = hovering
        }
    }

    private var customPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            customStylePicker
                .padding(.bottom, 10)

            HStack(spacing: Theme.Spacing.small) {
                customInput
                Button {
                    if model.applyCustomInput(now: Date()) {
                        onDurationChange()
                    }
                } label: {
                    Text("Apply")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.control)
                                .fill(Color.white)
                        )
                }
                .buttonStyle(TactileButtonStyle(pressedScale: 0.96))
                .withoutFocusHighlight()
                .keyboardShortcut(.defaultAction)
            }

            CollapsibleContent(isExpanded: model.validationMessage != nil) {
                Text(shownValidationMessage)
                    .font(Theme.Fonts.caption)
                    .foregroundColor(Theme.Palette.critical)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
        .padding(Theme.Spacing.medium)
        .card()
        .onChange(of: model.validationMessage) { message in
            if let message { shownValidationMessage = message }
        }
    }

    private var customStylePicker: some View {
        HStack(spacing: 3) {
            ForEach(CustomDurationStyle.allCases) { style in
                let isSelected = model.customStyle == style
                Button {
                    withAnimation(Theme.Motion.animation(Theme.Motion.snappy, reduceMotion: reduceMotion)) {
                        model.customStyle = style
                        model.clearValidationMessage()
                    }
                } label: {
                    Text(style.rawValue)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundColor(isSelected ? Theme.Palette.textPrimary : Theme.Palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background(
                            ZStack {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(Color.white.opacity(0.14))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6)
                                                .stroke(Color.white.opacity(0.12), lineWidth: 1)
                                        )
                                        .matchedGeometryEffect(id: "activeCustomStyle", in: customStyleNamespace)
                                }
                            }
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .withoutFocusHighlight()
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.control)
                .fill(Theme.Palette.background)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.control)
                .stroke(Theme.Palette.divider, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var customInput: some View {
        switch model.customStyle {
        case .duration:
            TextField("HH:MM", text: $model.customDurationText)
                .textFieldStyle(.plain)
                .focused($isDurationFocused)
                .font(Theme.Fonts.countdown)
                .foregroundColor(Theme.Palette.textPrimary)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.control)
                        .fill(Theme.Palette.background)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.control)
                        .stroke(
                            isDurationFocused ? Color.white.opacity(0.45) : Theme.Palette.divider,
                            lineWidth: 1
                        )
                )
                .animation(Theme.Motion.animation(Theme.Motion.hover, reduceMotion: reduceMotion), value: isDurationFocused)
        case .until:
            CustomUntilTimeField(
                text: $model.untilTimeText,
                meridiem: $model.untilMeridiem,
                namespace: meridiemNamespace
            )
            .onAppear {
                model.seedUntilFieldsIfNeeded()
            }
        }
    }
}

private struct CustomUntilTimeField: View {
    @Binding var text: String
    @Binding var meridiem: Meridiem
    let namespace: Namespace.ID

    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            TextField("07:30", text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .font(Theme.Fonts.countdown)
                .foregroundColor(Theme.Palette.textPrimary)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.control)
                        .fill(Theme.Palette.background)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.control)
                        .stroke(
                            isFocused ? Color.white.opacity(0.45) : Theme.Palette.divider,
                            lineWidth: 1
                        )
                )
                .animation(Theme.Motion.animation(Theme.Motion.hover, reduceMotion: reduceMotion), value: isFocused)

            HStack(spacing: 2) {
                ForEach(Meridiem.allCases) { option in
                    let isSelected = meridiem == option
                    Button {
                        withAnimation(Theme.Motion.animation(Theme.Motion.snappy, reduceMotion: reduceMotion)) {
                            meridiem = option
                        }
                    } label: {
                        Text(option.rawValue)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .foregroundColor(isSelected ? Theme.Palette.textPrimary : Theme.Palette.textSecondary)
                            .frame(width: 34, height: 24)
                            .background(
                                ZStack {
                                    if isSelected {
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(Color.white.opacity(0.14))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 6)
                                                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
                                            )
                                            .matchedGeometryEffect(id: "activeMeridiem", in: namespace)
                                    }
                                }
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .withoutFocusHighlight()
                }
            }
            .padding(3)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.control)
                    .fill(Theme.Palette.background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.control)
                    .stroke(Theme.Palette.divider, lineWidth: 1)
            )
        }
    }
}

private struct PresetChipView: View {
    let preset: DurationPreset
    let isSelected: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Text(preset.label)
                .font(Theme.Fonts.countdown)
                .foregroundColor(Theme.Palette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(chipBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card)
                        .stroke(
                            isHovered && !isSelected ? Theme.Palette.textPrimary.opacity(0.28) : Theme.Palette.divider,
                            lineWidth: 1
                        )
                )
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: Theme.Radius.card)
                            .stroke(Theme.Palette.textPrimary.opacity(0.7), lineWidth: 1)
                            .matchedGeometryEffect(id: "activePresetBorder", in: namespace)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
                .animation(
                    Theme.Motion.animation(Theme.Motion.hover, reduceMotion: reduceMotion),
                    value: isHovered
                )
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.95))
        .withoutFocusHighlight()
        .onHover { hovering in
            isHovered = hovering
        }
    }

    @ViewBuilder
    private var chipBackground: some View {
        ZStack {
            isHovered ? Theme.Palette.surfaceSelected.opacity(0.65) : Theme.Palette.surface
            if isSelected {
                RoundedRectangle(cornerRadius: Theme.Radius.card)
                    .fill(Theme.Palette.surfaceSelected)
                    .matchedGeometryEffect(id: "activePreset", in: namespace)
            }
        }
    }
}
