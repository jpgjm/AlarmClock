//
//  SnoozeAndOpenIntent.swift
//  AlarmClock
//
//  Intent for the secondary (snooze) button of the AlarmKit alert.
//
//  openAppWhenRun is false: perform() stops the alert and registers a one-shot alarm
//  N minutes later (a snooze instance) without bringing the app to the front.
//  The type name keeps "AndOpen" for the same reason as StopAndOpenIntent.
//
//  With secondaryButtonBehavior = .custom, AlarmKit does not silence the alert by itself,
//  so stop() must be called here (unlike the stop intent).
//

import AlarmKit
import AppIntents
import Foundation

struct SnoozeAndOpenIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Snooze"
    static var description = IntentDescription("Stops the alarm and rings again after the set number of minutes.")

    /// false: perform() runs without bringing the app to the front.
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Alarm ID")
    var alarmID: String

    init() {
        self.alarmID = ""
    }

    init(alarmID: String) {
        self.alarmID = alarmID
    }

    func perform() async throws -> some IntentResult {
        guard !RuntimeEnvironment.isLiveContainer else {
            EventLog.log(.snoozePressed, level: .warning, alarmIDString: alarmID,
                         message: "Snooze pressed inside LiveContainer; ignored (not supported)")
            return .result()
        }
        EventLog.log(.snoozePressed, alarmIDString: alarmID, message: "Snooze pressed (app stays closed)")

        // .custom behavior: AlarmKit does not stop the alert, so stop it here.
        if let uuid = UUID(uuidString: alarmID) {
            do {
                try AlarmManager.shared.stop(id: uuid)
                EventLog.log(.snoozePressed, alarmIDString: alarmID, message: "stop() succeeded")
            } catch {
                let ns = error as NSError
                EventLog.log(.snoozePressed, level: .error, alarmIDString: alarmID,
                             message: "stop() failed: \(error.localizedDescription) [domain=\(ns.domain) code=\(ns.code)]")
            }
        }

        // Register the snooze instance N minutes later without opening the app.
        await BackgroundAlarmTasks.createSnoozeInstance(alarmIDString: alarmID)

        return .result()
    }
}
