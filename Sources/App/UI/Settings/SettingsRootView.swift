import SwiftUI

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case guards = "Guards"
    case triggers = "Triggers"
    case notifications = "Notifications"
    case system = "System & CLI"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .guards: return "shield.lefthalf.filled"
        case .triggers: return "bolt.horizontal"
        case .notifications: return "bell"
        case .system: return "terminal"
        }
    }
}

/// Settings window with a custom dark pill tab bar and five configuration panes.
struct SettingsRootView: View {
    static let windowWidth: CGFloat = 620
    static let windowHeight: CGFloat = 512

    @ObservedObject var coordinator: SessionCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedTab: SettingsTab = .general
    @Namespace private var tabNamespace

    init(coordinator: SessionCoordinator) {
        _coordinator = ObservedObject(wrappedValue: coordinator)
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)
            SettingsDivider()
            paneContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(selectedTab)
                .transition(.opacity)
            if let message = coordinator.lastErrorMessage {
                SettingsDivider()
                ErrorBanner(message: message, onDismiss: coordinator.clearError)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(
            SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion),
            value: coordinator.lastErrorMessage != nil
        )
        .frame(width: Self.windowWidth, height: Self.windowHeight)
        .background(SettingsPalette.background)
        .preferredColorScheme(.dark)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(SettingsTab.allCases) { tab in
                SettingsTabButton(
                    tab: tab,
                    isSelected: selectedTab == tab,
                    namespace: tabNamespace
                ) {
                    withAnimation(SettingsMotion.animation(SettingsMotion.snappy, reduceMotion: reduceMotion)) {
                        selectedTab = tab
                    }
                }
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(SettingsPalette.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(SettingsPalette.divider, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var paneContent: some View {
        switch selectedTab {
        case .general:
            GeneralSettingsView(coordinator: coordinator)
        case .guards:
            GuardsSettingsView(coordinator: coordinator)
        case .triggers:
            TriggersSettingsView(coordinator: coordinator)
        case .notifications:
            NotificationsSettingsView(coordinator: coordinator)
        case .system:
            CLISettingsView(coordinator: coordinator)
        }
    }
}

private struct SettingsTabButton: View {
    let tab: SettingsTab
    let isSelected: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 11, weight: .medium))
                Text(tab.rawValue)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundColor(isSelected ? SettingsPalette.primaryText : (isHovered ? SettingsPalette.primaryText.opacity(0.85) : SettingsPalette.secondaryText))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .background(
                ZStack {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 7)
                            .fill(Color.white.opacity(0.14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
                            )
                            .matchedGeometryEffect(id: "activeSettingsTab", in: namespace)
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 7)
                            .fill(Color.white.opacity(0.06))
                    }
                }
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disableFocusRing()
        .animation(SettingsMotion.animation(SettingsMotion.hover, reduceMotion: reduceMotion), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private extension View {
    @ViewBuilder
    func disableFocusRing() -> some View {
        if #available(macOS 14.0, *) {
            self.focusEffectDisabled()
        } else {
            self.focusable(false)
        }
    }
}

/// Dismissible red strip that shows the latest error reported by the coordinator.
private struct ErrorBanner: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(BadgeTone.red.color)
            Text(message)
                .font(.system(size: 11))
                .foregroundColor(SettingsPalette.primaryText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Dismiss", action: onDismiss)
                .buttonStyle(SettingsButtonStyle())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(BadgeTone.red.color.opacity(0.16))
    }
}
