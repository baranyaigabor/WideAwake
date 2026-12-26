import SharedKit
import SwiftUI

/// Content of the menu bar popover: status, mode, duration, live telemetry and footer actions.
struct PopoverView: View {
    @ObservedObject var coordinator: SessionCoordinator
    @StateObject private var model = PopoverModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var isPulseActive = false
    /// Set when shown in the Control Center panel, which has no SwiftUI dismiss.
    var onClose: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            header
            divider
            VStack(spacing: Theme.Spacing.medium) {
                if let message = coordinator.lastErrorMessage {
                    errorBanner(message)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                ModeSelectorView(model: model, onModeChange: applySelectionIfActive)
                DurationSelectorView(model: model, onDurationChange: applySelectionIfActive)
            }
            .padding(Theme.Spacing.large)
            .animation(
                Theme.Motion.animation(Theme.Motion.smooth, reduceMotion: reduceMotion),
                value: coordinator.lastErrorMessage != nil
            )
            divider
            footer
        }
        .frame(width: Theme.popoverWidth)
        .background(Theme.Palette.background)
        .background {
            // The stabilizer would register the Control Center panel as the menu bar popover.
            if onClose == nil {
                PopoverWindowStabilizer()
            }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: synchronizeModel)
        .onChange(of: coordinator.sessionState) { state in
            if state.isActive {
                model.load(from: state)
            }
        }
    }


    private var header: some View {
        HStack(spacing: Theme.Spacing.medium) {
            statusIndicator
            VStack(alignment: .leading, spacing: 2) {
                Text("WideAwake")
                    .font(Theme.Fonts.title)
                    .foregroundColor(Theme.Palette.textPrimary)
                statusText
                    .font(Theme.Fonts.caption)
                    .foregroundColor(Theme.Palette.textSecondary)
                    .contentTransition(.numericText())
                    .animation(
                        Theme.Motion.animation(Theme.Motion.smooth, reduceMotion: reduceMotion),
                        value: coordinator.statusColor
                    )
                    .animation(
                        Theme.Motion.animation(Theme.Motion.smooth, reduceMotion: reduceMotion),
                        value: coordinator.sessionState.isActive
                    )
            }
            Spacer()
            Toggle("", isOn: masterToggle)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Theme.Palette.active)
                .withoutFocusHighlight()
        }
        .padding(Theme.Spacing.large)
    }

    private var statusIndicator: some View {
        let color = Theme.color(for: coordinator.statusColor)
        let shouldPulse = coordinator.sessionState.isActive && !reduceMotion
        return ZStack {
            if shouldPulse {
                Circle()
                    .stroke(color.opacity(0.45), lineWidth: 1.5)
                    .frame(width: 12, height: 12)
                    .scaleEffect(isPulseActive ? 1.65 : 1.0)
                    .opacity(isPulseActive ? 0.0 : 0.7)
                    .animation(
                        .easeInOut(duration: 1.4).repeatForever(autoreverses: true),
                        value: isPulseActive
                    )
                    .onAppear {
                        isPulseActive = true
                    }
                    .onDisappear {
                        isPulseActive = false
                    }
            }
            Circle()
                .fill(color)
                .frame(width: 12, height: 12)
        }
        .frame(width: 16, height: 16)
        .animation(
            Theme.Motion.animation(Theme.Motion.smooth, reduceMotion: reduceMotion),
            value: coordinator.statusColor
        )
        .animation(
            Theme.Motion.animation(Theme.Motion.smooth, reduceMotion: reduceMotion),
            value: coordinator.sessionState.isActive
        )
    }

    private var statusText: Text {
        let state = coordinator.sessionState
        guard state.isActive else { return Text("Off") }
        let mode = Text("\(state.mode.displayName) · ")
        if let remaining = coordinator.remainingSeconds {
            return mode + Text(CountdownFormatter.string(from: remaining)).font(Theme.Fonts.countdown)
        }
        return mode + Text(Self.openEndedDescription(for: state.duration.kind))
    }

    private static func openEndedDescription(for kind: DurationKind) -> String {
        switch kind {
        case .indefinite: return "Indefinite"
        case .processBound: return "While apps run"
        case .countdown, .until: return "Held by running apps"
        }
    }

    private var masterToggle: Binding<Bool> {
        Binding(
            get: { coordinator.sessionState.isActive },
            set: { isOn in
                withAnimation(Theme.Motion.animation(Theme.Motion.smooth, reduceMotion: reduceMotion)) {
                    if isOn {
                        coordinator.start(model.makeRequest())
                    } else {
                        coordinator.stop()
                    }
                }
            }
        )
    }


    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.small) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(Theme.Palette.critical)
            Text(message)
                .font(Theme.Fonts.caption)
                .foregroundColor(Theme.Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                withAnimation(Theme.Motion.animation(Theme.Motion.smooth, reduceMotion: reduceMotion)) {
                    coordinator.clearError()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(Theme.Fonts.caption)
                    .foregroundColor(Theme.Palette.textSecondary)
            }
            .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
            .withoutFocusHighlight()
            .help("Dismiss")
        }
        .padding(Theme.Spacing.medium)
        .background(Theme.Palette.critical.opacity(0.16))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card)
                .stroke(Theme.Palette.critical.opacity(0.7), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
    }


    private var footer: some View {
        HStack {
            FooterIconButton(systemImage: "gearshape", helpText: "Settings") {
                if let onClose {
                    onClose()
                } else {
                    dismiss()
                }
                DispatchQueue.main.async {
                    AppWindowActions.openSettings()
                }
            }
            Spacer()
            FooterIconButton(systemImage: "power", helpText: "Quit") {
                AppWindowActions.quit()
            }
            .keyboardShortcut("q", modifiers: .command)
        }
        .padding(.horizontal, Theme.Spacing.large)
        .padding(.vertical, Theme.Spacing.medium)
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.Palette.divider)
            .frame(height: 1)
    }


    private func synchronizeModel() {
        if coordinator.sessionState.isActive {
            model.load(from: coordinator.sessionState)
        } else {
            model.load(from: coordinator.config.lastProfile)
        }
    }

    private func applySelectionIfActive() {
        guard coordinator.sessionState.isActive else { return }
        coordinator.start(model.makeRequest())
    }
}

private struct FooterIconButton: View {
    let systemImage: String
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(isHovered ? Theme.Palette.textPrimary : Theme.Palette.textSecondary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.control)
                        .fill(isHovered ? Theme.Palette.surfaceSelected : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
        .withoutFocusHighlight()
        .help(helpText)
        .accessibilityLabel(helpText)
        .animation(Theme.Motion.animation(Theme.Motion.hover, reduceMotion: reduceMotion), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

