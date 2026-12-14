//
//  AlarmAppState.swift
//  AlarmClock
//
//  App-wide state shared by the views through the environment.
//
//    - loads, adds, updates and deletes AlarmItems
//    - syncs AlarmKit after every change
//    - removes snooze instances whose time has passed
//
//  Snooze instances are created by SnoozeAndOpenIntent (BackgroundAlarmTasks) and stored
//  as AlarmItems; the list hides them and shows them in a "Snoozed" section instead.
//

import AlarmKit
import Foundation
import Observation

@MainActor
@Observable
final class AlarmAppState {

    var alarms: [AlarmItem] = []

    /// IDs of alarms that AlarmKit refused to register. The list shows a warning icon for them.
    var failedAlarmIDs: Set<UUID> = []

    /// The latest registration error, shown in the list to help find the cause.
    var lastScheduleFailureMessage: String?

    /// Alarms shown in the list (snooze instances excluded).
    var visibleAlarms: [AlarmItem] {
        alarms.filter { !$0.isSnoozeInstance }
    }

    /// Snooze instances that have not fired yet.
    var pendingSnoozeInstances: [AlarmItem] {
        let now = Date()
        return alarms.filter { $0.isSnoozeInstance && !$0.isExpiredSnoozeInstance(now: now) }
    }

    @ObservationIgnored private let storage = AlarmStorage.shared
    @ObservationIgnored private let alarmService = AlarmService.shared
    @ObservationIgnored private let tzWatcher = TimeZoneWatcher.shared

    // MARK: - Bootstrap

    /// Prevents two bootstraps from running at the same time.
    ///
    /// The app calls bootstrap() from both `.task` and the scenePhase change, so two calls
    /// can arrive right after launch. If the second registers the same IDs before the first
    /// finishes, AlarmKit fails with com.apple.AlarmKit.Alarm error 0.
    @ObservationIgnored private var isBootstrapping = false

    /// When the last bootstrap finished.
    ///
    /// isBootstrapping only blocks concurrent calls. With few alarms the first call finishes
    /// in 10–80 ms, so the scenePhase call right after it would run a second draw. With two
    /// candidates the second draw switches back to the first sound, which cancels the redraw.
    @ObservationIgnored private var lastBootstrapAt: Date?

    /// A bootstrap within this many seconds of the previous one is skipped.
    /// Returning from the background always takes longer than this.
    private static let bootstrapDebounceSeconds: TimeInterval = 3.0

    /// Whether launch information has been logged in this process.
    @ObservationIgnored private var didLogLaunch = false

    func bootstrap() async {
        guard !isBootstrapping else {
            EventLog.log(.bootstrap, message: "Sync already running; skipped")
            return
        }
        if let last = lastBootstrapAt,
           Date().timeIntervalSince(last) < Self.bootstrapDebounceSeconds {
            EventLog.log(.bootstrap, message: "Synced moments ago; skipped (duplicate call)")
            return
        }

        isBootstrapping = true
        defer {
            isBootstrapping = false
            lastBootstrapAt = Date()
        }

        if !didLogLaunch {
            didLogLaunch = true
            EventLog.log(.bootstrap, message: "Launch: \(DeviceInfo.summary)")
        }
        EventLog.log(.bootstrap, message: "Sync started")

        alarms = storage.load()
        EventLog.log(.bootstrap, message: "Loaded \(alarms.count) saved alarm(s)")

        purgeExpiredSnoozeInstances()

        _ = await alarmService.ensureAuthorized()

        // Align AlarmKit with the app: remove registrations the app no longer has and
        // register only alarms that are not registered yet (registered ones are left alone).
        let result = await alarmService.syncSchedule(with: alarms)
        applySyncResult(result)

        // Purging may have changed the list.
        storage.save(alarms)

        let registered = alarmService.currentRegisteredAlarmStatesText().count
        EventLog.log(.bootstrap,
                     level: result.failedIDs.isEmpty ? .info : .warning,
                     message: "Sync finished: app \(alarms.count), AlarmKit \(registered), failed \(result.failedIDs.count)")

        // Time zone correction (three layers).
        tzWatcher.onTimeZoneChanged = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                let r = await self.alarmService.syncSchedule(with: self.alarms)
                self.applySyncResult(r)
            }
        }
        tzWatcher.checkOnLaunch()
        tzWatcher.startObserving()
        tzWatcher.scheduleNextBackgroundRefresh()
    }

    // MARK: - Snooze

    /// Removes snooze instances whose time has passed.
    ///
    /// Also called before every sync: an expired snooze left in the list would be registered
    /// with a past date, which AlarmKit rejects with error 0.
    private func purgeExpiredSnoozeInstances(now: Date = Date()) {
        let expired = alarms.filter { $0.isExpiredSnoozeInstance(now: now) }
        guard !expired.isEmpty else { return }
        for item in expired {
            alarmService.cancel(id: item.id)
            EventLog.log(.purge, alarmID: item.id, message: "Removed a snooze that already fired")
        }
        alarms.removeAll { $0.isExpiredSnoozeInstance(now: now) }
    }

    /// Cancels the snooze of an original alarm (the user tapped Cancel).
    func cancelSnooze(forRootID rootID: UUID) {
        let targets = alarms.filter { $0.isSnoozeInstance && ($0.snoozeSourceID ?? $0.id) == rootID }
        for item in targets {
            alarmService.cancel(id: item.id)
        }
        alarms.removeAll { $0.isSnoozeInstance && ($0.snoozeSourceID ?? $0.id) == rootID }
        persistAndSync()
    }

    // MARK: - CRUD

    /// Adds an alarm or updates an existing one.
    ///
    /// An updated alarm gets a new ID: syncSchedule leaves registered IDs alone, so the same
    /// ID would keep the old registration. cancel(old) and schedule(new) use different IDs,
    /// so they do not race inside AlarmKit.
    func addOrUpdate(_ item: AlarmItem) {
        let timeText = String(format: "%02d:%02d", item.hour, item.minute)

        if let idx = alarms.firstIndex(where: { $0.id == item.id }) {
            let oldID = item.id
            let renewed = item.replacingID()

            // Move the draw history before cancel(): cancel() clears the history of the old ID.
            SoundLibraryService.shared.migrateHistory(from: oldID, to: renewed.id)
            alarmService.cancel(id: oldID)

            alarms[idx] = renewed
            EventLog.log(.update, alarmID: renewed.id,
                         message: "Saved edits \(timeText) / \(item.scheduleLabel()) / old ID \(oldID.uuidString)")
        } else {
            alarms.append(item)
            EventLog.log(.create, alarmID: item.id,
                         message: "Created \(timeText) / \(item.scheduleLabel()) / sound: \(Self.modeText(item.soundSourceMode))")
        }
        persistAndSync()
    }

    /// Mode name for logs and the diagnostics screen.
    static func modeText(_ mode: SoundSourceMode) -> String {
        switch mode {
        case .defaultSound: return "Default"
        case .fixed:        return "One sound"
        case .random:       return "Random"
        }
    }

    func delete(_ id: UUID) {
        EventLog.log(.delete, alarmID: id, message: "Deleted the alarm")

        // Remove its snooze too, so a snooze does not ring for a deleted alarm.
        let related = alarms.filter { $0.isSnoozeInstance && ($0.snoozeSourceID ?? $0.id) == id }
        for item in related {
            alarmService.cancel(id: item.id)
        }
        alarms.removeAll { $0.isSnoozeInstance && ($0.snoozeSourceID ?? $0.id) == id }

        alarms.removeAll { $0.id == id }
        alarmService.cancel(id: id)
        persistAndSync()
    }

    /// Turns an alarm on or off. Turning it on uses a new ID, for the same reason as addOrUpdate.
    func toggleEnabled(_ id: UUID, enabled: Bool) {
        guard let idx = alarms.firstIndex(where: { $0.id == id }) else { return }

        if enabled {
            var item = alarms[idx]
            item.enabled = true
            let renewed = item.replacingID()

            SoundLibraryService.shared.migrateHistory(from: id, to: renewed.id)
            alarmService.cancel(id: id)

            alarms[idx] = renewed
            EventLog.log(.toggle, alarmID: renewed.id, message: "Turned on (new ID) / old ID \(id.uuidString)")
        } else {
            // The registration is removed by the delete loop in syncSchedule.
            alarms[idx].enabled = false
            EventLog.log(.toggle, alarmID: id, message: "Turned off")
        }

        persistAndSync()
    }

    private func persistAndSync() {
        purgeExpiredSnoozeInstances()
        storage.save(alarms)
        Task {
            let result = await alarmService.syncSchedule(with: alarms)
            applySyncResult(result)
        }
    }

    /// Shows registration failures in the list.
    private func applySyncResult(_ result: AlarmSyncResult) {
        failedAlarmIDs = result.failedIDs
        lastScheduleFailureMessage = result.lastFailureMessage
    }

    /// Hides the registration warning.
    func dismissScheduleFailure() {
        failedAlarmIDs.removeAll()
        lastScheduleFailureMessage = nil
    }
}
