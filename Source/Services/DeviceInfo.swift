//
//  DeviceInfo.swift
//  AlarmClock
//
//  App version and device information, logged once per launch so that a shared log
//  shows which build ran on which device (there is no Xcode console).
//

import Foundation
import UIKit

enum DeviceInfo {

    /// "AlarmClock 1.2.1 (47) / iPad12,1 / iPadOS 27.2.1 / Direct installation"
    @MainActor
    static var summary: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        let device = UIDevice.current
        return "AlarmClock \(version) (\(build)) / \(modelIdentifier) / \(device.systemName) \(device.systemVersion) / \(RuntimeEnvironment.summary)"
    }

    /// Hardware model identifier such as "iPhone17,1".
    static var modelIdentifier: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafeBytes(of: &systemInfo.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}
