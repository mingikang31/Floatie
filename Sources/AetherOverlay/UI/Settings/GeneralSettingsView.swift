import SwiftUI
import ServiceManagement

@MainActor
struct GeneralSettingsView: View {
    @ObservedObject var settings: AppSettings
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("Startup & Visibility") {
                Toggle("Launch at Login", isOn: Binding(get: { loginStatus == .enabled || loginStatus == .requiresApproval }, set: setLaunchAtLogin))
                loginStatusRow
                Toggle("Show Menu Bar Icon", isOn: $settings.showMenuBarIcon)
                Toggle("Show Dock Icon", isOn: $settings.showDockIcon)
                if !settings.showMenuBarIcon && !settings.showDockIcon {
                    Label("Both icons are hidden. Use your Toggle Overlay hotkey, or relaunch the app, to open Settings again.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Section("Window") {
                Picker("Position", selection: $settings.positionMode) {
                    ForEach(WindowPositionMode.allCases) { Text($0.title).tag($0) }
                }
                Picker("Dismissal", selection: $settings.isPinned) {
                    Text("Sticky: hide on Esc / hotkey only").tag(true)
                    Text("Auto-hide when clicking outside").tag(false)
                }
                Toggle("Float Above Fullscreen Apps", isOn: $settings.floatAboveFullscreen)
                HStack {
                    Text("Opacity")
                    Slider(value: $settings.opacity, in: AppSettings.minOpacity...1)
                    Text("\(Int((settings.opacity * 100).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                }
                Picker("Appearance", selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("Quick Prompt Bar") {
                Picker("Position", selection: $settings.promptBarPosition) {
                    ForEach(PromptBarPosition.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Show by default", isOn: $settings.promptBarVisible)
            }
        }
        .formStyle(.grouped)
        .onAppear { loginStatus = SMAppService.mainApp.status }
        // The user may approve / remove the login item in System Settings while this tab is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
        }
    }

    @ViewBuilder private var loginStatusRow: some View {
        switch loginStatus {
        case .requiresApproval:
            HStack {
                Text("Waiting for approval in System Settings.").font(.caption).foregroundStyle(.orange)
                Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }.controlSize(.small)
            }
        case .notFound:
            Text("Not registered (the app bundle wasn't found by the system). Ad-hoc builds run from build/ often can't register; move a signed copy to /Applications.")
                .font(.caption).foregroundStyle(.secondary)
        case .enabled:
            Text("Enabled.").font(.caption).foregroundStyle(.secondary)
        default:
            Text("Disabled.").font(.caption).foregroundStyle(.secondary)
        }
        if let loginError {
            Text("\(loginError) Ad-hoc builds run from build/ may not be able to register for login.")
                .font(.caption).foregroundStyle(.red)
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        loginError = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = "Couldn't \(on ? "enable" : "disable") launch at login: \(error.localizedDescription)"
        }
        loginStatus = SMAppService.mainApp.status
    }
}
