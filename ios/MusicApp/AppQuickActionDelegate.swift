import MusicCore
import UIKit
@preconcurrency import UserNotifications

@MainActor
final class QuickActionRouter {
    static let shared = QuickActionRouter()

    private var pendingAction: HomeQuickAction?
    private var isUIMounted = false

    private init() {}

    func enqueue(_ shortcutItem: UIApplicationShortcutItem) -> Bool {
        guard let action = HomeQuickAction(rawValue: shortcutItem.type) else {
            return false
        }
        if isUIMounted {
            Task { @MainActor in
                await AppEnvironment.shared.handleQuickAction(action)
            }
        } else {
            pendingAction = action
        }
        return true
    }

    func markUIMountedAndDrain() {
        isUIMounted = true
        guard let action = pendingAction else { return }
        pendingAction = nil
        Task { @MainActor in
            await AppEnvironment.shared.handleQuickAction(action)
        }
    }
}

final class MusicAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let notification = response.notification
        let id = notification.request.identifier
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier, id.hasPrefix("music.alarm.") else { return }
        await AppEnvironment.shared.handleAlarmNotification(identifier: id, deliveredAt: notification.date)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        guard notification.request.identifier.hasPrefix("music.alarm."),
              await !MusicAlarmStore.shared.isStandbyModeActive else { return [] }
        return [.banner, .list, .sound]
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        // Cold-launch shortcutItem is intentionally handled once in MusicSceneDelegate.scene(_:willConnectTo:options:)
        // to avoid duplicate execution when the process was already woken in background by an AppIntent.
        let config = UISceneConfiguration(
            name: connectingSceneSession.configuration.name,
            sessionRole: connectingSceneSession.role
        )
        config.delegateClass = MusicSceneDelegate.self
        return config
    }
}

final class MusicSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        if let shortcutItem = connectionOptions.shortcutItem {
            _ = QuickActionRouter.shared.enqueue(shortcutItem)
        }
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let handled = QuickActionRouter.shared.enqueue(shortcutItem)
        completionHandler(handled)
    }
}
