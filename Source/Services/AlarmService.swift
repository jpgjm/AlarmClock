//
//  AlarmService.swift
//  AlarmClock
//
//  Thin wrapper around AlarmKit:
//    - authorization (`AlarmManager.shared.requestAuthorization()`)
//    - AlarmItem.Schedule → AlarmKit Alarm.Schedule
//    - building the AlarmConfiguration
//    - schedule / cancel / sync
//
//  Buttons of the alert:
//    - stop: StopAndOpenIntent (redraws the sound for the next firing without opening the app)
//    - snooze (only when snooze is on): secondaryButtonBehavior = .custom with
//      SnoozeAndOpenIntent, which registers a one-shot alarm N minutes later.
//      countdownDuration is not used.
//

import AlarmKit
import ActivityKit
import AppIntents
import Foundation
import SwiftUI

/// AlarmKit requires metadata on AlarmAttributes. No countdown presentation is used,
/// so it is empty.
struct AlarmClockMetadata: AlarmMetadata {}

/// Result of a sync, used to show failures in the UI.
struct AlarmSyncResult {
    /// Alarms AlarmKit refused to register.
    var failedIDs: Set<UUID> = []
    /// The latest failure (with domain and code).
    var lastFailureMessage: String?
}

/// AlarmKit wrapper.
///
/// Not tied to the main actor: the stop / snooze intents use it without the UI.
/// Its only state is `manager` (AlarmManager.shared, a constant), hence `@unchecked Sendable`.
final class AlarmService: @unchecked Sendable {
    static let shared = AlarmService()

    private let manager = AlarmManager.shared

    // MARK: - Authorization

    /// Asks for authorization when not determined yet.
    /// - Returns: whether alarms are authorized.
    func ensureAuthorized() async -> Bool {
        switch manager.authorizationState {
        case .authorized:
            return true
        case .denied:
            EventLog.log(.bootstrap, level: .warning, message: "Alarm permission is denied")
            return false
        case .notDetermined:
            do {
                let state = try await manager.requestAuthorization()
                return state == .authorized
            } catch {
                EventLog.log(.bootstrap, level: .error, message: "requestAuthorization failed: \(error.localizedDescription)")
                return false
            }
        @unknown default:
            return false
        }
    }

    // MARK: - Scheduling

    /// Applies the app's alarm list to AlarmKit.
    ///
    /// - Registrations the app no longer has (or has turned off) are cancelled.
    /// - Alarms that are not registered yet are registered.
    /// - Registered alarms are left alone (registering the same ID right after a cancel races
    ///   inside AlarmKit and fails with error 0). For random alarms, only the content of the
    ///   prepared file is replaced, so every launch still redraws the next sound.
    @discardableResult
    func syncSchedule(with items: [AlarmItem]) async -> AlarmSyncResult {
        var result = AlarmSyncResult()

        let existing = Set(((try? manager.alarms) ?? []).map { $0.id })
        let desiredEnabled = items.filter { $0.enabled }
        let desiredIds = Set(desiredEnabled.map { $0.id })

        // cancel(id:) removes the registration; stop(id:) only silences a ringing alert.
        for id in existing where !desiredIds.contains(id) {
            try? manager.cancel(id: id)
            SoundLibraryService.shared.cleanupPreparedSound(alarmID: id)
            EventLog.log(.cancel, alarmID: id, message: "Unregistered (missing or turned off in the app)")
        }

        for item in desiredEnabled {
            let timeText = String(format: "%02d:%02d", item.hour, item.minute)

            if existing.contains(item.id) {
                await refreshSoundIfNeeded(for: item)
                EventLog.log(.scheduleOK, alarmID: item.id, message: "Already registered; skipped (\(timeText))")
                continue
            }

            // AlarmKit rejects `.fixed(Date)` in the past with error 0, so a one-shot alarm
            // whose time has passed is not registered.
            if case .oneShotAt(let fireDate) = item.schedule, fireDate < Date() {
                EventLog.log(.scheduleOK, alarmID: item.id,
                             message: "Not registered: the time (\(AlarmItem.dateText(fireDate)) \(timeText)) has passed")
                continue
            }

            do {
                try await schedule(item)
                EventLog.log(.scheduleOK, alarmID: item.id,
                             message: "Registered \(timeText) / \(item.scheduleLabel())")
            } catch {
                let ns = error as NSError
                let msg = "\(error.localizedDescription) [domain=\(ns.domain) code=\(ns.code)]"
                EventLog.log(.scheduleNG, alarmID: item.id, message: msg)
                result.failedIDs.insert(item.id)
                result.lastFailureMessage = msg
            }
        }

        return result
    }

    /// Replaces the content of a registered random alarm's prepared file (the registration is
    /// not touched). Does nothing for other modes or when there is nothing to swap.
    private func refreshSoundIfNeeded(for item: AlarmItem) async {
        guard item.soundSourceMode == .random else { return }

        guard let refreshed = await SoundLibraryService.shared.refreshPreparedSound(
            alarmID: item.id,
            historyKeyID: item.snoozeSourceID,
            useFolder: item.randomSourceUseFolder,
            folderBookmark: item.folderBookmark,
            libraryFileNames: item.randomSourceLibraryFileNames
        ) else {
            return
        }

        EventLog.log(.reshuffle, alarmID: item.id,
                     message: "Replaced the sound, registration kept: \(refreshed.sourceName) [.\(refreshed.deliveredExtension)] (\(refreshed.candidateCount) candidates, \(refreshed.excludedCount) left out by history)")
    }

    /// Registers one alarm with AlarmKit.
    ///
    /// Sound:
    ///   - .defaultSound → the system alarm sound
    ///   - .fixed → the imported sound; the default sound when none is selected
    ///   - .random → a sound drawn by prepareAlarmSound(); the default sound when there is
    ///     no candidate (for example no folder picked yet)
    ///
    /// No cancel() here: cancel is processed asynchronously inside AlarmKit and would race with
    /// this schedule(). Edits use a new ID instead (AlarmItem.replacingID), and the old ID is
    /// removed by the delete loop in syncSchedule.
    func schedule(_ item: AlarmItem) async throws {
        let alarmSchedule = Self.buildAlarmKitSchedule(from: item)
        let title = LocalizedStringResource(stringLiteral: item.label.isEmpty ? "Alarm" : item.label)

        let stopButton = AlarmButton(
            text: "Stop",
            textColor: .white,
            systemImageName: "stop.circle.fill"
        )

        let alertPresentation: AlarmPresentation.Alert
        let secondaryIntent: SnoozeAndOpenIntent?

        if item.snoozeEnabled {
            let snoozeButton = AlarmButton(
                text: "Snooze",
                textColor: .white,
                systemImageName: "moon.zzz.fill"
            )
            alertPresentation = AlarmPresentation.Alert(
                title: title,
                stopButton: stopButton,
                secondaryButton: snoozeButton,
                secondaryButtonBehavior: .custom
            )
            secondaryIntent = SnoozeAndOpenIntent(alarmID: item.id.uuidString)
        } else {
            alertPresentation = AlarmPresentation.Alert(
                title: title,
                stopButton: stopButton
            )
            secondaryIntent = nil
        }

        let attributes = AlarmAttributes<AlarmClockMetadata>(
            presentation: AlarmPresentation(alert: alertPresentation),
            tintColor: .orange
        )

        let soundConfig: AlertConfiguration.AlertSound
        switch item.soundSourceMode {
        case .defaultSound:
            soundConfig = .default

        case .fixed:
            if let name = item.customSoundName, !name.isEmpty {
                soundConfig = .named(name)
                EventLog.log(.sound, alarmID: item.id, message: "One sound: \(name)")
            } else {
                soundConfig = .default
                EventLog.log(.sound, level: .warning, alarmID: item.id,
                             message: "No sound selected; using the default sound")
            }

        case .random:
            if let prepared = await SoundLibraryService.shared.prepareAlarmSound(
                alarmID: item.id,
                // Snooze instances share the draw history with the original alarm.
                historyKeyID: item.snoozeSourceID,
                useFolder: item.randomSourceUseFolder,
                folderBookmark: item.folderBookmark,
                libraryFileNames: item.randomSourceLibraryFileNames
            ) {
                soundConfig = .named(prepared.alarmKitName)
                EventLog.log(.sound, alarmID: item.id,
                             message: "Drew \(prepared.sourceName) [.\(prepared.deliveredExtension)] (\(prepared.candidateCount) candidates, \(prepared.excludedCount) left out by history)")
            } else {
                soundConfig = .default
                EventLog.log(.sound, level: .warning, alarmID: item.id,
                             message: "No candidate to draw; using the default sound")
            }
        }

        let configuration = AlarmManager.AlarmConfiguration<AlarmClockMetadata>(
            countdownDuration: nil,
            schedule: alarmSchedule,
            attributes: attributes,
            stopIntent: StopAndOpenIntent(alarmID: item.id.uuidString),
            secondaryIntent: secondaryIntent,
            sound: soundConfig
        )

        _ = try await manager.schedule(id: item.id, configuration: configuration)
    }

    /// Removes an alarm's registration from AlarmKit (cancel, not stop).
    func cancel(id: UUID) {
        try? manager.cancel(id: id)
        SoundLibraryService.shared.cleanupPreparedSound(alarmID: id)
        EventLog.log(.cancel, alarmID: id, message: "Unregistered")
    }

    // MARK: - Diagnostics

    /// Registered alarm ID → state text, for the diagnostics screen.
    func currentRegisteredAlarmStatesText() -> [UUID: String] {
        let current = (try? manager.alarms) ?? []
        var out: [UUID: String] = [:]
        for a in current {
            out[a.id] = String(describing: a.state)
        }
        return out
    }

    /// Authorization state text, for the diagnostics screen.
    func authorizationStateText() -> String {
        switch manager.authorizationState {
        case .authorized:    return "authorized"
        case .denied:        return "denied"
        case .notDetermined: return "notDetermined"
        @unknown default:    return "unknown"
        }
    }

    /// Cancels AlarmKit registrations that have no alarm in the app.
    ///
    /// - Parameter keepingIDs: alarms that exist in the app
    /// - Returns: number of registrations removed
    @discardableResult
    func purgeOrphanRegistrations(keepingIDs: Set<UUID>) -> Int {
        let current = (try? manager.alarms) ?? []
        var removed = 0
        for a in current where !keepingIDs.contains(a.id) {
            try? manager.cancel(id: a.id)
            SoundLibraryService.shared.cleanupPreparedSound(alarmID: a.id)
            EventLog.log(.purge, alarmID: a.id, message: "Removed an orphan registration (state: \(String(describing: a.state)))")
            removed += 1
        }
        return removed
    }

    // MARK: - Conversion

    /// App schedule → AlarmKit Alarm.Schedule.
    ///
    /// - .weekly(days): `.relative` with `.weekly([Locale.Weekday])`
    /// - .oneShotAt(date): `.fixed(Date)` (an absolute time; TimeZoneWatcher re-syncs on a
    ///   time zone change)
    private static func buildAlarmKitSchedule(from item: AlarmItem) -> Alarm.Schedule {
        switch item.schedule {
        case .weekly(let days):
            let time = Alarm.Schedule.Relative.Time(hour: item.hour, minute: item.minute)
            // ISO weekday (1 = Monday … 7 = Sunday) → Locale.Weekday
            let weekdays: [Locale.Weekday] = days.sorted().compactMap { d in
                switch d {
                case 1: return .monday
                case 2: return .tuesday
                case 3: return .wednesday
                case 4: return .thursday
                case 5: return .friday
                case 6: return .saturday
                case 7: return .sunday
                default: return nil
                }
            }
            let recurrence: Alarm.Schedule.Relative.Recurrence = weekdays.isEmpty
                ? .never
                : .weekly(weekdays)
            return .relative(Alarm.Schedule.Relative(time: time, repeats: recurrence))

        case .oneShotAt(let date):
            return .fixed(date)
        }
    }
}
