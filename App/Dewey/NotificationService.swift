import Foundation
import UserNotifications

@MainActor
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    nonisolated static let categoryIdentifier = "DEWEY_SORT_CATEGORY"
    nonisolated static let undoActionIdentifier = "DEWEY_UNDO_ACTION"

    var onUndoRequested: (@MainActor () -> Void)?
    private var hasConfigured = false

    func configure(onUndoRequested: @escaping @MainActor () -> Void) {
        self.onUndoRequested = onUndoRequested
        guard !hasConfigured else { return }
        hasConfigured = true

        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let undoAction = UNNotificationAction(
            identifier: Self.undoActionIdentifier,
            title: "Undo",
            options: []
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryIdentifier,
            actions: [undoAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    func requestAuthorizationIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
    }

    func postRenameNotification(oldName: String, newName: String, isSensitive: Bool) async {
        await requestAuthorizationIfNeeded()

        let content = UNMutableNotificationContent()
        content.title = "Dewey"
        if isSensitive {
            // F11 / F19: Private files never show names in notifications.
            content.body = "A private file was queued for review."
        } else {
            content.body = "Renamed \(oldName) to \(newName)"
            content.categoryIdentifier = Self.categoryIdentifier
        }
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == Self.undoActionIdentifier {
            Task { @MainActor [weak self] in
                self?.onUndoRequested?()
            }
        }
        completionHandler()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}

