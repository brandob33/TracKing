import Foundation
import UserNotifications
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Tells the coach when a rest is over even with the phone locked: a notification when each
/// rest ends, and a Live Activity with every running clock on the lock screen and in the
/// Dynamic Island.
final class RestAlerts {
    private var hasAskedPermission = false
    /// Cancelling waits for the system's notification service, and iOS closes an app that keeps the
    /// main thread waiting at launch. One queue in order, so a cancel can't remove a newer alert.
    private let queue = DispatchQueue(label: "RestAlerts", qos: .userInitiated)
    #if canImport(ActivityKit)
    private var activity: Activity<TrackBoardActivityAttributes>?
    private var hasCheckedForEarlierActivity = false
    #endif

    func requestPermissionIfNeeded() {
        guard !hasAskedPermission else { return }
        hasAskedPermission = true
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    }

    func scheduleRestEnd(id: String, title: String, at date: Date) {
        guard date.timeIntervalSinceNow > 1 else { return }
        let requestID = notificationID(id)
        queue.async {
            let content = UNMutableNotificationContent()
            content.title = "\(title): on the line"
            content.body = "Rest is over."
            content.sound = .default
            // Measured here, since the queue may have been waiting.
            let remaining = date.timeIntervalSinceNow
            guard remaining > 0 else { return }
            UNUserNotificationCenter.current().add(UNNotificationRequest(
                identifier: requestID,
                content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: remaining, repeats: false)
            ))
        }
    }

    func cancelRestEnd(id: String) {
        let requestID = notificationID(id)
        queue.async {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [requestID])
        }
    }

    private func notificationID(_ id: String) -> String {
        "rest.\(id)"
    }

    #if canImport(ActivityKit)
    /// Picks up the Live Activity from before the app was closed, which would otherwise stay on
    /// the lock screen with nothing updating it. Any others are ended.
    private func reuseEarlierActivity(workoutTitle: String) {
        guard !hasCheckedForEarlierActivity else { return }
        hasCheckedForEarlierActivity = true
        for earlier in Activity<TrackBoardActivityAttributes>.activities {
            if activity == nil, earlier.activityState == .active, earlier.attributes.workoutTitle == workoutTitle {
                activity = earlier
            } else {
                Task { await earlier.end(nil, dismissalPolicy: .immediate) }
            }
        }
    }
    #endif

    /// Starts, updates, or (when nothing is running or resting) ends the Live Activity.
    func updateLiveActivity(_ lanes: [TrackBoardActivityAttributes.LaneStatus], workoutTitle: String) {
        #if canImport(ActivityKit)
        reuseEarlierActivity(workoutTitle: workoutTitle)
        let state = TrackBoardActivityAttributes.ContentState(lanes: lanes)
        if lanes.isEmpty {
            if let activity {
                self.activity = nil
                Task { await activity.end(nil, dismissalPolicy: .immediate) }
            }
            return
        }
        // Nothing needs updating once every rest and clock has stopped, so no stale date.
        let content = ActivityContent(state: state, staleDate: nil)
        if let activity {
            Task { await activity.update(content) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(
                attributes: TrackBoardActivityAttributes(workoutTitle: workoutTitle),
                content: content,
                pushType: nil
            )
        }
        #endif
    }
}
