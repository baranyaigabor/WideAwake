import SharedKit
import SwiftUI

/// Channel setup, event selection and anti-spam cooldown for remote notifications.
struct NotificationsSettingsView: View {
    private static let cooldownRange = 0...240

    @ObservedObject var coordinator: SessionCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SettingsPage {
            ntfySection
            discordSection
            telegramSection
            eventsSection
        }
    }

    private var ntfySection: some View {
        let ntfy = coordinator.config.notifications.ntfy
        return SettingsSection(title: "ntfy") {
            SettingsToggleRow("Enable ntfy", isOn: coordinator.binding(\.notifications.ntfy.isEnabled))
            SettingsDivider()
            Group {
                TextField("Server URL, for example https://ntfy.sh", text: coordinator.binding(\.notifications.ntfy.serverURL))
                    .settingsField()
                TextField("Topic", text: coordinator.binding(\.notifications.ntfy.topic))
                    .settingsField()
                SettingsRow("Authentication") {
                    SettingsDropdown(
                        options: Array(NtfyAuthMethod.allCases),
                        selection: coordinator.binding(\.notifications.ntfy.authMethod),
                        label: { Self.title(for: $0) },
                        width: 190
                    )
                }
                if ntfy.authMethod == .basic {
                    TextField("Username", text: coordinator.binding(\.notifications.ntfy.basicUsername))
                        .settingsField()
                        .transition(SettingsMotion.reveal(reduceMotion: reduceMotion))
                }
                if ntfy.authMethod != .none {
                    SecretFieldRow(
                        coordinator: coordinator,
                        key: .ntfyAuthToken,
                        title: ntfy.authMethod == .basic ? "Password" : "Access token",
                        placeholder: ntfy.authMethod == .basic ? "Password" : "tk_..."
                    )
                    .transition(SettingsMotion.reveal(reduceMotion: reduceMotion))
                }
                TestNotificationRow(coordinator: coordinator, channel: .ntfy)
            }
        }
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: ntfy.isEnabled)
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: ntfy.authMethod)
    }

    private var discordSection: some View {
        let isEnabled = coordinator.config.notifications.discord.isEnabled
        return SettingsSection(title: "Discord") {
            SettingsToggleRow("Enable Discord", isOn: coordinator.binding(\.notifications.discord.isEnabled))
            SettingsDivider()
            Group {
                SecretFieldRow(
                    coordinator: coordinator,
                    key: .discordWebhookURL,
                    title: "Webhook URL",
                    placeholder: "https://discord.com/api/webhooks/..."
                )
                TestNotificationRow(coordinator: coordinator, channel: .discord)
            }
        }
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: isEnabled)
    }

    private var telegramSection: some View {
        let isEnabled = coordinator.config.notifications.telegram.isEnabled
        return SettingsSection(title: "Telegram") {
            SettingsToggleRow("Enable Telegram", isOn: coordinator.binding(\.notifications.telegram.isEnabled))
            SettingsDivider()
            Group {
                SecretFieldRow(
                    coordinator: coordinator,
                    key: .telegramBotToken,
                    title: "Bot token",
                    placeholder: "123456:ABC-DEF..."
                )
                TextField("Chat ID", text: coordinator.binding(\.notifications.telegram.chatID))
                    .settingsField()
                SettingsToggleRow(
                    "Silent messages",
                    detail: "Delivers without a notification sound.",
                    isOn: coordinator.binding(\.notifications.telegram.isSilent)
                )
                TestNotificationRow(coordinator: coordinator, channel: .telegram)
            }
        }
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: isEnabled)
    }

    private var eventsSection: some View {
        let cooldown = coordinator.config.notifications.cooldownMinutes
        return SettingsSection(
            title: "Events",
            footnote: "Alerts of the same type are suppressed during the cooldown. Test messages ignore it."
        ) {
            ForEach(NotificationEventType.allCases, id: \.self) { type in
                SettingsToggleRow(type.displayName, isOn: eventBinding(for: type))
            }
            SettingsDivider()
            SettingsRow("Cooldown") {
                Stepper(
                    value: coordinator.binding(\.notifications.cooldownMinutes),
                    in: Self.cooldownRange
                ) {
                    Text("\(cooldown) min")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundColor(SettingsPalette.primaryText)
                        .contentTransition(.numericText())
                        .frame(minWidth: 60, alignment: .trailing)
                }
            }
        }
        .animation(SettingsMotion.animation(SettingsMotion.snappy, reduceMotion: reduceMotion), value: cooldown)
    }

    private func eventBinding(for type: NotificationEventType) -> Binding<Bool> {
        Binding(
            get: { coordinator.config.notifications.enabledEvents.contains(type) },
            set: { isEnabled in
                coordinator.updateConfig { config in
                    if isEnabled {
                        config.notifications.enabledEvents.insert(type)
                    } else {
                        config.notifications.enabledEvents.remove(type)
                    }
                }
            }
        )
    }

    private static func title(for method: NtfyAuthMethod) -> String {
        switch method {
        case .none: return "None"
        case .bearer: return "Access token"
        case .basic: return "Username and password"
        }
    }
}

/// Write-only field for one Keychain secret. The stored value is never shown again.
private struct SecretFieldRow: View {
    @ObservedObject var coordinator: SessionCoordinator
    let key: SecretKey
    let title: String
    let placeholder: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft = ""
    @State private var isStored = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(SettingsPalette.primaryText)
                Spacer()
                SettingsBadge(isStored ? "Stored in Keychain" : "Not set", tone: isStored ? .green : .gray)
            }
            HStack(spacing: 8) {
                SecureField(isStored ? "Enter a new value to replace it" : placeholder, text: $draft)
                    .settingsField()
                    .onSubmit(save)
                Button("Save", action: save)
                    .buttonStyle(SettingsButtonStyle(kind: .prominent))
                    .disabled(trimmedDraft.isEmpty)
                if isStored {
                    Button("Remove", action: remove)
                        .buttonStyle(SettingsButtonStyle(kind: .destructive))
                        .transition(.opacity)
                }
            }
            if let failure {
                Text(failure)
                    .font(.system(size: 11))
                    .foregroundColor(BadgeTone.red.color)
                    .transition(SettingsMotion.reveal(reduceMotion: reduceMotion))
            }
        }
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: isStored)
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: failure)
        .onAppear {
            isStored = coordinator.hasSecret(for: key)
        }
    }

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        guard !trimmedDraft.isEmpty else { return }
        perform { try coordinator.saveSecret(trimmedDraft, for: key) }
        draft = ""
    }

    private func remove() {
        perform { try coordinator.deleteSecret(for: key) }
    }

    private func perform(_ operation: () throws -> Void) {
        do {
            try operation()
            failure = nil
        } catch {
            failure = "The Keychain rejected the change: \(error.localizedDescription)"
        }
        isStored = coordinator.hasSecret(for: key)
    }
}

/// "Send Test" button with an inline result for one channel.
private struct TestNotificationRow: View {
    @ObservedObject var coordinator: SessionCoordinator
    let channel: NotificationChannel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSending = false
    @State private var result: ChannelDeliveryResult?

    var body: some View {
        HStack(spacing: 10) {
            Button("Send Test", action: send)
                .buttonStyle(SettingsButtonStyle())
                .disabled(isSending)
            if isSending {
                ProgressView()
                    .controlSize(.small)
                    .transition(.opacity)
            }
            resultView
                .transition(SettingsMotion.reveal(reduceMotion: reduceMotion))
            Spacer(minLength: 0)
        }
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: isSending)
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: resultKey)
    }

    private var resultKey: String {
        guard let outcome = result?.outcome else { return "none" }
        switch outcome {
        case .delivered: return "delivered"
        case .failed(let reason): return "failed:\(reason)"
        }
    }

    @ViewBuilder
    private var resultView: some View {
        switch result?.outcome {
        case .delivered?:
            SettingsBadge("Test delivered", tone: .green)
        case .failed(let reason)?:
            Text("Failed: \(reason)")
                .font(.system(size: 11))
                .foregroundColor(BadgeTone.red.color)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        case nil:
            EmptyView()
        }
    }

    private func send() {
        isSending = true
        result = nil
        Task {
            result = await coordinator.sendTestNotification(channel: channel)
            isSending = false
        }
    }
}
