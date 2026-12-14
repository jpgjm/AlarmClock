//
//  TimeZoneWatcher.swift
//  AlarmClock
//
//  Keeps one-shot alarms (registered as AlarmKit `.fixed(Date)`, an absolute time) from
//  firing at the wrong local time after a time zone change. Three layers detect the change
//  and trigger a new sync:
//
//    1. At launch: compare the saved time zone with the current one.
//    2. In the background: BGAppRefreshTask (com.example.alarmclock.tz-recheck) runs the same check.
//    3. While running: NSSystemTimeZoneDidChange triggers it immediately.
//
//  The BGAppRefreshTask handler is registered in AlarmClockApp.init.
//

import BackgroundTasks
import Foundation

@MainActor
final class TimeZoneWatcher {
    static let shared = TimeZoneWatcher()

    /// "<bundle ID>.tz-recheck", resolved at run time.
    ///
    /// Info.plist lists "com.example.alarmclock.tz-recheck"; SideStore appends the team ID to
    /// the bundle ID at install time and rewrites identifiers under the bundle ID the same way
    /// (SideStore commit bdafadbf). A hard-coded string would no longer match and register()
    /// would return false.
    /// nonisolated so that registerBackgroundTask() (nonisolated static) can read it.
    nonisolated static let bgTaskIdentifier: String = {
        let bundleID = Bundle.main.bundleIdentifier ?? "alarmclock"
        return bundleID + ".tz-recheck"
    }()

    /// Called when the time zone changed. The caller runs AlarmService.syncSchedule().
    var onTimeZoneChanged: (() -> Void)?

    private let storage = AlarmStorage.shared
    private var tzObserver: NSObjectProtocol?

    // MARK: - Layer 1: at launch

    func checkOnLaunch() {
        let current = TimeZone.current.identifier
        let last = storage.lastKnownTimeZoneIdentifier
        storage.lastKnownTimeZoneIdentifier = current
        if let last, last != current {
            EventLog.log(.bootstrap, message: "Time zone changed: \(last) → \(current)")
            onTimeZoneChanged?()
        }
    }

    // MARK: - Layer 3: while running

    func startObserving() {
        stopObserving()
        tzObserver = NotificationCenter.default.addObserver(
            forName: .NSSystemTimeZoneDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let current = TimeZone.current.identifier
                self.storage.lastKnownTimeZoneIdentifier = current
                EventLog.log(.bootstrap, message: "Time zone changed while running: \(current)")
                self.onTimeZoneChanged?()
            }
        }
    }

    func stopObserving() {
        if let o = tzObserver {
            NotificationCenter.default.removeObserver(o)
            tzObserver = nil
        }
    }

    // MARK: - Layer 2: BGAppRefreshTask

    /// Registers the BGTaskScheduler handler. Call once, from `@main App.init()`.
    nonisolated static func registerBackgroundTask() {
        let ok = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.bgTaskIdentifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                Self.shared.handleBackgroundRefresh(task: refreshTask)
            }
        }
        if !ok {
            EventLog.log(.bootstrap, level: .warning,
                         message: "BGTaskScheduler.register returned false for \(Self.bgTaskIdentifier)")
        }
    }

    /// Requests the next background refresh (about an hour later; the system decides when).
    func scheduleNextBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.bgTaskIdentifier)
        request.earliestBeginDate = Date().addingTimeInterval(60 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            EventLog.log(.bootstrap, level: .warning, message: "BGTaskScheduler.submit failed: \(error)")
        }
    }

    private func handleBackgroundRefresh(task: BGAppRefreshTask) {
        // Chain the next request.
        scheduleNextBackgroundRefresh()

        task.expirationHandler = {
            // Nothing to cancel; the work below is short.
        }

        let current = TimeZone.current.identifier
        let last = storage.lastKnownTimeZoneIdentifier
        storage.lastKnownTimeZoneIdentifier = current
        if let last, last != current {
            EventLog.log(.bootstrap, message: "Time zone changed (background check): \(last) → \(current)")
            onTimeZoneChanged?()
        }
        task.setTaskCompleted(success: true)
    }
}
