import Foundation
import ServiceManagement

public struct DeweySettings: Codable, Equatable, Sendable {
    public var autoSortModeRaw: String
    public var quietHoursEnabled: Bool
    public var quietHoursStartHour: Int
    public var quietHoursEndHour: Int
    public var preferredLanguage: String
    public var includeAmountInNames: Bool
    public var dateAtStart: Bool
    public var launchAtLogin: Bool
    public var notificationsEnabled: Bool
    public var iconStyle: String
    public var useExistingFolders: Bool
    public var analyticsOptIn: Bool

    public init(
        autoSortModeRaw: String = "manual",
        quietHoursEnabled: Bool = false,
        quietHoursStartHour: Int = 22,
        quietHoursEndHour: Int = 7,
        preferredLanguage: String = "system",
        includeAmountInNames: Bool = true,
        dateAtStart: Bool = true,
        launchAtLogin: Bool = false,
        notificationsEnabled: Bool = true,
        iconStyle: String = "default",
        useExistingFolders: Bool = true,
        analyticsOptIn: Bool = false
    ) {
        self.autoSortModeRaw = autoSortModeRaw
        self.quietHoursEnabled = quietHoursEnabled
        self.quietHoursStartHour = quietHoursStartHour
        self.quietHoursEndHour = quietHoursEndHour
        self.preferredLanguage = preferredLanguage
        self.includeAmountInNames = includeAmountInNames
        self.dateAtStart = dateAtStart
        self.launchAtLogin = launchAtLogin
        self.notificationsEnabled = notificationsEnabled
        self.iconStyle = iconStyle
        self.useExistingFolders = useExistingFolders
        self.analyticsOptIn = analyticsOptIn
    }
}

public actor SettingsStore {
    private let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = appSupport
                .appendingPathComponent("Dewey", isDirectory: true)
                .appendingPathComponent("settings.json")
        }
    }

    public func load() throws -> DeweySettings {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return DeweySettings()
        }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        return try decoder.decode(DeweySettings.self, from: data)
    }

    public func save(_ settings: DeweySettings) throws {
        let parentDir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try data.write(to: fileURL, options: .atomic)
    }

    @discardableResult
    public func update(_ transform: @Sendable (inout DeweySettings) -> Void) throws -> DeweySettings {
        var current = try load()
        transform(&current)
        try save(current)
        return current
    }

    public func exportData() throws -> Data {
        let current = try load()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(current)
    }

    public func resetAllData() throws {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
        var current = try load()
        current.launchAtLogin = enabled
        try save(current)
    }
}
