import SwiftUI
import AppKit
import ServiceManagement

/// The General page: Launch at Login, Language, which tools are added, and
/// diagnostics (reveal the log file). Self-contained — it reads/writes `SMAppService` and `Preferences`
/// directly, refreshing the login-item state on appear.
struct GeneralPage: View {

    @EnvironmentObject private var appState: AppState

    @State private var launchAtLogin = (SMAppService.mainApp.status == .enabled)
    @State private var languageCode: String? = {
        let saved = UserDefaults.standard.string(forKey: Preferences.Key.languageOverride) ?? ""
        return saved.isEmpty ? nil : saved
    }()

    private static let systemTag = "__system__"
    private static let log = FileLog("GeneralPage")

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { launchAtLogin }, set: { setLaunchAtLogin($0) })) {
                    iconLabel("power", .green, L("Launch at Login"))
                }
                Picker(selection: Binding(
                    get: { languageCode ?? Self.systemTag },
                    set: { setLanguage($0 == Self.systemTag ? nil : $0) }
                )) {
                    Text(L("language.followSystem")).tag(Self.systemTag)
                    ForEach(LocalizationOverride.supportedCodes, id: \.self) { code in
                        Text(LocalizationOverride.nativeName(for: code)).tag(code)
                    }
                } label: {
                    iconLabel("globe", .cyan, L("Language"))
                }
            }

            toolSections

            Section {
                LabeledContent {
                    Button(L("diagnostics.revealLog")) {
                        NSWorkspace.shared.activateFileViewerSelecting([FileLog.url])
                    }
                } label: {
                    iconLabel("doc.text", Color(nsColor: .systemGray), L("diagnostics.log.title"))
                }
                Text(L("diagnostics.log.subtitle"))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text(L("Diagnostics"))
            }
        }
        .formStyle(.grouped)
        .navigationTitle(L("General"))
        .onAppear {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    /// Settings › Tools: every built-in tool, grouped like the sidebar, with a
    /// switch. Off means the tool is not created at all — no sidebar row, no
    /// background work, no Dashboard card.
    @ViewBuilder
    private var toolSections: some View {
        ForEach(Array(ToolGroup.allCases.enumerated()), id: \.offset) { index, group in
            let entries = ToolRegistry.all.filter { $0.info.group == group }
            if !entries.isEmpty {
                Section {
                    ForEach(entries, id: \.info.id) { entry in
                        Toggle(isOn: Binding(
                            get: { appState.isAdded(entry.info.id) },
                            set: { appState.setAdded(entry.info.id, $0) }
                        )) {
                            iconLabel(entry.info.symbol, entry.info.color, entry.info.title)
                        }
                    }
                } header: {
                    if index == 0 {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("tools.settings.title"))
                            Text(L("tools.settings.subtitle"))
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(group.settingsTitle).padding(.top, 6)
                        }
                    } else {
                        Text(group.settingsTitle)
                    }
                }
            }
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        let service = SMAppService.mainApp
        do {
            if on { try service.register() } else { try service.unregister() }
        } catch {
            Self.log.error("Failed to toggle launch at login: \(error)")
        }
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    private func setLanguage(_ code: String?) {
        languageCode = code
        Preferences.setLanguageOverride(code)
    }
}

private extension ToolGroup {
    var settingsTitle: String {
        switch self {
        case .selection: return L("tools.group.selection")
        case .liveActivity: return L("tools.group.liveActivity")
        case .system: return L("tools.group.system")
        case .background: return L("tools.group.background")
        case .devices: return L("tools.group.devices")
        }
    }
}
