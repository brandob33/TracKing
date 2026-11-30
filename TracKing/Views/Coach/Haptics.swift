import UIKit

/// A different feel for each timing action, so the coach can tell what happened without
/// looking: a firm hit for GO, a short crisp tick for each finish, a soft double tap for a tie,
/// a warning buzz for undo, light ticks at 3, 2, 1 seconds of rest, and a success pattern when
/// rest is over.
enum Haptics {
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let notification = UINotificationFeedbackGenerator()

    /// The group is off.
    static func go() {
        rigid.impactOccurred(intensity: 1)
    }

    /// One athlete across the line. Short and crisp, so five finishes in two seconds stay distinct.
    static func finish() {
        rigid.impactOccurred(intensity: 0.6)
    }

    /// Two athletes across together.
    static func tie() {
        soft.impactOccurred(intensity: 0.8)
        Task {
            try? await Task.sleep(for: .milliseconds(90))
            soft.impactOccurred(intensity: 0.8)
        }
    }

    /// The last finish was taken back.
    static func undo() {
        notification.notificationOccurred(.warning)
    }

    /// One of the last three seconds of rest.
    static func countdownTick() {
        light.impactOccurred(intensity: 0.7)
    }

    /// Rest is over: the group is due on the line.
    static func restOver() {
        notification.notificationOccurred(.success)
    }
}
