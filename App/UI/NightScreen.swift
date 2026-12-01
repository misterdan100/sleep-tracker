import UIKit

/// The few UIKit switches the night screen needs. All belong to the main actor.
@MainActor
enum NightScreen {
    /// `UIScreen.main` is deprecated since iOS 26: take the screen of the
    /// app's (only) window scene.
    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
    }

    static var brightness: Double? {
        screen.map { Double($0.brightness) }
    }

    /// The value outlives the app until the phone locks, so the caller must
    /// put the old one back when it leaves the night screen.
    static func setBrightness(_ value: Double) {
        screen?.brightness = CGFloat(min(max(value, 0), 1))
    }

    static func keepAwake(_ on: Bool) {
        UIApplication.shared.isIdleTimerDisabled = on
    }

    /// Returns whether monitoring is on afterwards: it stays off on devices
    /// without a proximity sensor.
    static func monitorProximity(_ on: Bool) -> Bool {
        UIDevice.current.isProximityMonitoringEnabled = on
        return UIDevice.current.isProximityMonitoringEnabled
    }

    /// True while something covers the sensor; iOS then turns the panel off.
    static var proximityCovered: Bool {
        UIDevice.current.proximityState
    }
}
