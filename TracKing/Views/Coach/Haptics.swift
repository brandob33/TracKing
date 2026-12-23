import UIKit

/// A different feel for each timing action, so the coach can tell what happened without
/// looking: a firm hit for GO, a short crisp tick for each finish, a soft double tap for a tie,
/// a warning buzz for undo, light ticks at 3, 2, 1 seconds of rest, and a success pattern when
/// rest is over.
///
/// The motors take a moment to spin up, so timing screens call `prepare()` when they appear,
/// and each tap readies the motor for the next one, keeping every buzz right on the tap.
enum Haptics {
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let notification = UINotificationFeedbackGenerator()

    /// Readies the motors before GO. They stay ready for a few seconds.
    static func prepare() {
        rigid.prepare()
        notification.prepare()
    }

    /// The group is off.
    static func go() {
        rigid.impactOccurred(intensity: 1)
        // Finishes come next.
        rigid.prepare()
    }

    /// One athlete across the line. Short and crisp, so five finishes in two seconds stay distinct.
    static func finish() {
        rigid.impactOccurred(intensity: 0.6)
        rigid.prepare()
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

    /// A light tick for flipping a choice, like marking someone here or out.
    static func selection() {
        light.impactOccurred(intensity: 0.5)
    }

    /// Something finished well, like the last rep of practice.
    static func success() {
        notification.notificationOccurred(.success)
    }
}
