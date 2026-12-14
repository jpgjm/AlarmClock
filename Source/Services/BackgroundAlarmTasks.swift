//
//  BackgroundAlarmTasks.swift
//  AlarmClock
//
//  Work done by the stop / snooze intents without opening the app.
//
//  An app intent's perform() runs without bringing the app to the front, so the screen
//  stays dark while the user is asleep. Everything the buttons need is collected here:
//    - AlarmStorage        (reads and writes the alarm list in UserDefaults)
//    - AlarmService        (registers and cancels with AlarmKit)
//    - SoundLibraryService (draws the sound, keeps the history)
//  None of them is tied to the main actor.
//
//  App intents have a time limit. Copying one sound file is normally instant, but a very
//  large file might not finish in time. Each step is logged.
//

import AlarmKit
import Foundation

enum BackgroundAlarmTasks {

    // MARK: - Redraw after stop

    /// Picks a new sound for the next firing of a stopped alarm.
    ///
    /// Order matters:
    ///   1. Register under a new ID first (prepareAlarmSound draws another sound).
    ///   2. Cancel the old ID only after that succeeded.
    /// cancel is processed asynchronously inside AlarmKit; cancel and schedule with the same ID
    /// race and fail with error 0. Different IDs in this order avoid the race.
    static func reshuffleAfterStop(alarmIDString: String) async {
        guard let oldID = UUID(uuidString: alarmIDString) else { return }

        let storage = AlarmStorage.shared
        var alarms = storage.load()

        guard let idx = alarms.firstIndex(where: { $0.id == oldID }) else {
            EventLog.log(.reshuffle, level: .warning, alarmID: oldID, message: "Alarm not found; nothing redrawn")
            return
        }
        let item = alarms[idx]

        // A one-time alarm has no next firing.
        if case .oneShotAt = item.schedule {
            EventLog.log(.reshuffle, alarmID: oldID, message: "One-time alarm; nothing to redraw")
            return
        }

        // Only random alarms change their sound.
        guard item.soundSourceMode == .random else {
            EventLog.log(.reshuffle, alarmID: oldID, message: "Not a random alarm; nothing to redraw")
            return
        }

        let renewed = item.replacingID()
        EventLog.log(.reshuffle, alarmID: oldID,
                     message: "Redraw started (app closed) → new ID \(renewed.id.uuidString)")

        do {
            // 1. Register under the new ID first (draws another sound).
            try await AlarmService.shared.schedule(renewed)

            // 2. Then cancel the old ID.
            AlarmService.shared.cancel(id: oldID)

            // 3. Keep the draw history so the same sound is avoided on the next days.
            SoundLibraryService.shared.migrateHistory(from: oldID, to: renewed.id)

            // 4. Save the list (the next bootstrap reads it).
            alarms[idx] = renewed
            storage.save(alarms)

            EventLog.log(.reshuffle, alarmID: renewed.id,
                         message: "Redraw finished (old ID \(oldID.uuidString) cancelled)")
        } catch {
            // The old registration is still there; the alarm rings with the same sound next time.
            let ns = error as NSError
            EventLog.log(.reshuffle, level: .error, alarmID: oldID,
                         message: "Redraw failed (old registration kept): \(error.localizedDescription) [domain=\(ns.domain) code=\(ns.code)]")
        }
    }

    // MARK: - Snooze

    /// Registers a one-shot alarm N minutes after a snoozed alarm.
    ///
    /// With secondaryButtonBehavior .custom, AlarmKit does not ring again by itself.
    /// Registering draws the sound again, so each snooze can play another sound.
    static func createSnoozeInstance(alarmIDString: String) async {
        guard let sourceID = UUID(uuidString: alarmIDString) else { return }

        let storage = AlarmStorage.shared
        var alarms = storage.load()

        guard let source = alarms.first(where: { $0.id == sourceID }) else {
            EventLog.log(.snoozePressed, level: .warning, alarmID: sourceID, message: "Alarm not found; no snooze registered")
            return
        }

        let rootID = source.snoozeSourceID ?? source.id

        // Keep at most one snooze per original alarm.
        let stale = alarms.filter { $0.isSnoozeInstance && ($0.snoozeSourceID ?? $0.id) == rootID }
        for old in stale {
            AlarmService.shared.cancel(id: old.id)
        }
        alarms.removeAll { $0.isSnoozeInstance && ($0.snoozeSourceID ?? $0.id) == rootID }

        let instance = source.makingSnoozeInstance()
        EventLog.log(.snoozePressed, alarmID: instance.id,
                     message: "Registering snooze (app closed) \(String(format: "%02d:%02d", instance.hour, instance.minute))")

        do {
            try await AlarmService.shared.schedule(instance)
            alarms.append(instance)
            storage.save(alarms)
            EventLog.log(.snoozePressed, alarmID: instance.id,
                         message: "Snooze registered (\(source.snoozeMinutes) min)")
        } catch {
            let ns = error as NSError
            EventLog.log(.snoozePressed, level: .error, alarmID: instance.id,
                         message: "Snooze registration failed: \(error.localizedDescription) [domain=\(ns.domain) code=\(ns.code)]")
        }
    }
}
