import Foundation
import Observation
import UIKit
import UserNotifications
import FirebaseCore
import FirebaseAuth
import FirebaseFirestore
import FirebaseMessaging

/// Push notifications for chat. The phone's Firebase Messaging token is saved to
/// `users/{uid}/private/push` (readable only by that person and the server), and the
/// `notifyOnChatMessage` Cloud Function sends each new message to everyone in the chat.
/// Mirrors CommunicAI's setup.
final class AppDelegate: NSObject, UIApplicationDelegate, MessagingDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Firebase is configured in MyApp.init, which runs first. Previews don't configure it.
        if FirebaseApp.app() != nil {
            Messaging.messaging().delegate = self
            Task { await NotificationPermission.registerIfAllowed() }
        }
        return true
    }

    /// Hands Apple's device token to Firebase Messaging, which turns it into an FCM token, and to
    /// Firebase Auth, which otherwise shows a "not a robot" page before texting a sign-in code.
    /// The Auth line needs Firebase 13.3.0 or later: before that it could crash at launch.
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Messaging.messaging().apnsToken = deviceToken
        Auth.auth().setAPNSToken(deviceToken, type: .unknown)
    }

    /// Phone sign-in: Firebase sends a silent push to check the request came from the real app.
    /// It needs this even with notifications turned off, and stops with an error without it.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        _ = Auth.auth().canHandleNotification(userInfo)
        completionHandler(.noData)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        print("Push registration failed: \(error.localizedDescription)")
    }

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        PushTokenStore.shared.currentToken = fcmToken
        PushTokenStore.shared.saveIfPossible()
    }

    /// While the app is open: show a chat message unless that chat is already on screen, and a
    /// new week's plan. Rest alerts stay hidden, since the Track Board already shows and beeps for them.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let info = notification.request.content.userInfo
        if ["week", "safety"].contains(info["type"] as? String) { return [.banner, .list, .sound] }
        guard let chatID = info["chatID"] as? String else { return [] }
        let isOpen = await MainActor.run { NotificationRouter.shared.visibleChatID == chatID }
        return isOpen ? [] : [.banner, .list, .sound]
    }

    /// Tapping a chat notification opens that chat; a new week's plan opens Today.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        if info["type"] as? String == "week" {
            await MainActor.run { NotificationRouter.shared.opensToday = true }
            return
        }
        guard let chatID = info["chatID"] as? String else { return }
        await MainActor.run { NotificationRouter.shared.pendingChatID = chatID }
    }
}

/// Notification permission. iOS only shows its prompt once, so the app asks when someone first
/// opens the Chat tab, when there's something to be notified about, not at first launch.
enum NotificationPermission {
    static func status() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Already allowed: register with Apple so this phone gets a push token.
    static func registerIfAllowed() async {
        let current = await status()
        if current == .authorized || current == .provisional || current == .ephemeral {
            await MainActor.run { UIApplication.shared.registerForRemoteNotifications() }
        }
    }

    /// Shows iOS's "Allow notifications?" prompt if it hasn't been shown yet.
    static func requestIfNeeded() async {
        guard await status() == .notDetermined else {
            await registerIfAllowed()
            return
        }
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])) ?? false
        if granted {
            await MainActor.run { UIApplication.shared.registerForRemoteNotifications() }
        }
    }
}

/// Which chat is on screen (so its own messages don't pop up as banners), and which chat a
/// tapped notification should open. The Chat tab opens it, then clears it.
@MainActor
@Observable
final class NotificationRouter {
    static let shared = NotificationRouter()
    var pendingChatID: String?
    /// A workout to attach to the next message in `pendingChatID`, from "Ask Coaches About This".
    var pendingWorkout: WorkoutReference?
    /// A tapped "new week" notification: switch to the athlete's Today tab.
    var opensToday = false
    @ObservationIgnored var visibleChatID: String?
    private init() {}
}

/// This phone's FCM token, saved to the signed-in person's private document so the Cloud
/// Function can reach them. A list, since someone can be signed in on several phones.
final class PushTokenStore {
    static let shared = PushTokenStore()
    var currentToken: String?
    private init() {}

    func saveIfPossible() {
        guard FirebaseApp.app() != nil, let token = currentToken, let uid = Auth.auth().currentUser?.uid else { return }
        pushDocument(uid).setData(["fcmTokens": FieldValue.arrayUnion([token])], merge: true)
    }

    /// Call before signing out, so the next person on this phone doesn't get their notifications.
    func removeToken(for uid: String) {
        guard FirebaseApp.app() != nil, let token = currentToken else { return }
        pushDocument(uid).setData(["fcmTokens": FieldValue.arrayRemove([token])], merge: true)
    }

    private func pushDocument(_ uid: String) -> DocumentReference {
        Firestore.firestore().collection("users").document(uid).collection("private").document("push")
    }
}
