import Foundation

public enum SidebarSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case inbox
    case folders
    case history
    case search
    case cleanUp
    case privateVault
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .inbox:
            "Inbox"
        case .folders:
            "Folders"
        case .history:
            "History"
        case .search:
            "Search"
        case .cleanUp:
            "Clean Up"
        case .privateVault:
            "Private Vault"
        case .settings:
            "Settings"
        }
    }

    public var systemImage: String {
        switch self {
        case .inbox:
            "tray.full"
        case .folders:
            "folder"
        case .history:
            "clock.arrow.circlepath"
        case .search:
            "magnifyingglass"
        case .cleanUp:
            "sparkles"
        case .privateVault:
            "lock.shield"
        case .settings:
            "gearshape"
        }
    }
}

