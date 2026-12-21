import SwiftUI
import UIKit
import Combine
import BackgroundTasks
import UserNotifications

/// Shows a banner even while the app is open. Without this, iOS hides local
/// notifications while the app is in the foreground.
final class MailTrackNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = MailTrackNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }
}

@main
struct MailTrackApp: App {
    @StateObject private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase
    private let pollTimer = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    init() {
        UNUserNotificationCenter.current().delegate = MailTrackNotificationDelegate.shared
        BGTaskScheduler.shared.register(forTaskWithIdentifier: AppModel.refreshTaskID, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                await AppModel.shared.refreshTracker()
                refresh.setTaskCompleted(success: true)
                AppModel.scheduleBackgroundRefresh()
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        Task { await model.onForeground() }
                    } else if phase == .background {
                        AppModel.scheduleBackgroundRefresh()
                    }
                }
                .onReceive(pollTimer) { _ in
                    guard scenePhase == .active, model.account != nil else { return }
                    Task { await model.refreshTracker() }
                }
        }
    }
}
