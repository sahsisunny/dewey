import AppKit
import SwiftUI

public enum AutoSortModeSetting: String, CaseIterable, Identifiable, Sendable {
    case reviewFirst = "Review First"
    case autoSortHighConfidence = "Auto-Sort High Confidence"
    case paused = "Paused"

    public var id: String { rawValue }
}

public enum SensitiveHandlingSetting: String, CaseIterable, Identifiable, Sendable {
    case moveToPrivateVault = "Move to Private Folder"
    case askBeforeMoving = "Queue for Review First"
    case neverTouch = "Never Move Sensitive Files"

    public var id: String { rawValue }
}

public enum MenuBarIconStyleSetting: String, CaseIterable, Identifiable, Sendable {
    case monochrome = "Monochrome"
    case colored = "Colored"
    case minimal = "Minimal"

    public var id: String { rawValue }
}

public struct SettingsView: View {
    @Binding public var managedFolders: [URL]
    @Binding public var useTitleCase: Bool
    @Binding public var includeAmountInNames: Bool
    @Binding public var dateAtStart: Bool
    @Binding public var autoSortMode: AutoSortModeSetting
    @Binding public var quietHoursEnabled: Bool
    @Binding public var quietHoursStart: Date
    @Binding public var quietHoursEnd: Date
    @Binding public var notificationsEnabled: Bool
    @Binding public var sensitiveHandling: SensitiveHandlingSetting
    @Binding public var launchAtLogin: Bool
    @Binding public var iconStyle: MenuBarIconStyleSetting

    public let cacheCount: Int
    public let onAddFolder: () -> Void
    public let onRemoveFolder: (URL) -> Void
    public let onClearCache: () -> Void
    public let onShowOnboarding: () -> Void
    public let onExportData: () -> Void
    public let onResetData: () -> Void

    @State private var showResetConfirmation: Bool = false

    public init(
        managedFolders: Binding<[URL]>,
        useTitleCase: Binding<Bool>,
        includeAmountInNames: Binding<Bool>,
        dateAtStart: Binding<Bool>,
        autoSortMode: Binding<AutoSortModeSetting>,
        quietHoursEnabled: Binding<Bool>,
        quietHoursStart: Binding<Date>,
        quietHoursEnd: Binding<Date>,
        notificationsEnabled: Binding<Bool>,
        sensitiveHandling: Binding<SensitiveHandlingSetting>,
        launchAtLogin: Binding<Bool>,
        iconStyle: Binding<MenuBarIconStyleSetting>,
        cacheCount: Int = 0,
        onAddFolder: @escaping () -> Void = {},
        onRemoveFolder: @escaping (URL) -> Void = { _ in },
        onClearCache: @escaping () -> Void = {},
        onShowOnboarding: @escaping () -> Void = {},
        onExportData: @escaping () -> Void = {},
        onResetData: @escaping () -> Void = {}
    ) {
        self._managedFolders = managedFolders
        self._useTitleCase = useTitleCase
        self._includeAmountInNames = includeAmountInNames
        self._dateAtStart = dateAtStart
        self._autoSortMode = autoSortMode
        self._quietHoursEnabled = quietHoursEnabled
        self._quietHoursStart = quietHoursStart
        self._quietHoursEnd = quietHoursEnd
        self._notificationsEnabled = notificationsEnabled
        self._sensitiveHandling = sensitiveHandling
        self._launchAtLogin = launchAtLogin
        self._iconStyle = iconStyle
        self.cacheCount = cacheCount
        self.onAddFolder = onAddFolder
        self.onRemoveFolder = onRemoveFolder
        self.onClearCache = onClearCache
        self.onShowOnboarding = onShowOnboarding
        self.onExportData = onExportData
        self.onResetData = onResetData
    }

    public var body: some View {
        VStack(spacing: 0) {
            heroHeader
            Divider()

            Form {
                Section("Managed Folders") {
                    if managedFolders.isEmpty {
                        Text("No folders added yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(managedFolders, id: \.self) { folder in
                            HStack {
                                Image(systemName: "folder.fill")
                                    .foregroundStyle(DeweyTheme.forestSage)
                                Text(folder.path(percentEncoded: false))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button {
                                    onRemoveFolder(folder)
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }

                    Button("Add Folder…", action: onAddFolder)
                }

                Section("Naming Format") {
                    Toggle("Use Title Case", isOn: $useTitleCase)
                    Toggle("Place Date at Start of Name", isOn: $dateAtStart)
                    Toggle("Include Amount in Name (e.g. INR 1,500)", isOn: $includeAmountInNames)
                }

                Section("Auto-Sort & Notifications") {
                    Picker("Auto-Sort Mode", selection: $autoSortMode) {
                        ForEach(AutoSortModeSetting.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }

                    Toggle("Enable Quiet Hours", isOn: $quietHoursEnabled)

                    if quietHoursEnabled {
                        DatePicker("Quiet Hours Start", selection: $quietHoursStart, displayedComponents: .hourAndMinute)
                        DatePicker("Quiet Hours End", selection: $quietHoursEnd, displayedComponents: .hourAndMinute)
                    }

                    Toggle("Show Sort Notifications (with Undo)", isOn: $notificationsEnabled)
                }

                Section("Privacy & Sensitivity") {
                    Picker("Sensitive Documents", selection: $sensitiveHandling) {
                        ForEach(SensitiveHandlingSetting.allCases) { handling in
                            Text(handling.rawValue).tag(handling)
                        }
                    }
                }

                Section("System & Cache") {
                    Toggle("Launch Dewey at Login", isOn: $launchAtLogin)

                    Picker("Menu Bar Icon Style", selection: $iconStyle) {
                        ForEach(MenuBarIconStyleSetting.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Content & Naming Cache")
                            Text("\(cacheCount) cached item(s) for instant re-scans")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Clear Cache", action: onClearCache)
                            .buttonStyle(.bordered)
                    }
                }

                Section("About") {
                    LabeledContent("Developer", value: "Sunny Sahsi")
                    LabeledContent("Version", value: "1.0.0 (com.sunnysahsi.dewey)")
                    HStack {
                        Text("Portfolio")
                        Spacer()
                        if let url = URL(string: "https://sunnysahsi.com") {
                            Link(destination: url) {
                                Label("sunnysahsi.com", systemImage: "arrow.up.right.square")
                            }
                        }
                    }
                    Text("100% on-device. Dewey never uploads your files and never deletes user data.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Data & Onboarding") {
                    HStack(spacing: 12) {
                        Button("Show Onboarding", action: onShowOnboarding)
                        Button("Export Settings…", action: onExportData)
                        Spacer()
                        Button("Reset All Data…", role: .destructive) {
                            showResetConfirmation = true
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .background(DeweyTheme.canvasBackground)
        .confirmationDialog(
            "Reset All Dewey Data?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset All Data", role: .destructive, action: onResetData)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears saved folder bookmarks, caches, and preferences. Your user files are never touched.")
        }
    }

    private var heroHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "gearshape.fill")
                        .font(.caption)
                        .foregroundStyle(DeweyTheme.forestSage)
                    Text("SETTINGS")
                        .font(.caption2.weight(.semibold))
                        .tracking(1.2)
                        .foregroundStyle(DeweyTheme.secondaryText)
                }

                Text("Preferences & Developer")
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                    .foregroundStyle(DeweyTheme.primaryText)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}
