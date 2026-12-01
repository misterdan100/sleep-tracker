import Foundation
import SleepCore
import UIKit

/// Battery and temperature. `UIDevice` belongs to the main actor.
@MainActor
enum DeviceProbe {
    static func enableBatteryMonitoring() {
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    static func read() -> DeviceReading {
        let device = UIDevice.current
        if !device.isBatteryMonitoringEnabled {
            device.isBatteryMonitoringEnabled = true
        }
        let level = device.batteryLevel
        let battery: String
        switch device.batteryState {
        case .unplugged: battery = "unplugged"
        case .charging: battery = "charging"
        case .full: battery = "full"
        case .unknown: battery = "unknown"
        @unknown default: battery = "unknown"
        }
        return DeviceReading(
            time: Date(),
            batteryLevel: level >= 0 ? Double(level) : nil,
            batteryState: battery,
            thermalState: DeviceInfo.thermalState,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
}

/// Facts about the device and the app that can be read from any thread.
enum DeviceInfo {
    /// Hardware identifier, e.g. `iPhone16,2`.
    static let model: String = {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }()

    static var systemVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    static var thermalState: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    static var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    }
}
