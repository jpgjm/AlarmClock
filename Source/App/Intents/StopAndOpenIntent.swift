//
//  StopAndOpenIntent.swift
//  AlarmClock
//
//  Intent for the stop button of the AlarmKit alert.
//
//  openAppWhenRun is false: the app does not come to the front (the screen stays dark
//  while the user is asleep). perform() runs without the app's UI and redraws the sound
//  for the next firing.
//
//  The type name still says "AndOpen" because AlarmKit stores the intent type with each
//  registration; renaming it would leave existing registrations with an unresolvable intent.
//
//  stop() is not called here: by the time the stop intent runs, AlarmKit has already
//  silenced the alert, and calling stop() then always fails (AlarmKitCore.Alarm.AlarmError 0).
//

import AlarmKit
import AppIntents
import Foundation

struct StopAndOpenIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop"
    static var description = IntentDescription("Stops the alarm and picks the sound for the next time.")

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
            EventLog.log(.stopPressed, level: .warning, alarmIDString: alarmID,
                         message: "Stop pressed inside LiveContainer; ignored (not supported)")
            return .result()
        }
        EventLog.log(.stopPressed, alarmIDString: alarmID, message: "Stop pressed (app stays closed)")

        // Pick the sound for the next firing without opening the app.
        await BackgroundAlarmTasks.reshuffleAfterStop(alarmIDString: alarmID)

        return .result()
    }
}
