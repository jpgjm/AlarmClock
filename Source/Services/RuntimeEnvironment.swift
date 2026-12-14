//
//  RuntimeEnvironment.swift
//  AlarmClock
//
//  Tells whether the app runs as a LiveContainer guest.
//
//  The app is meant to be installed directly. Inside LiveContainer, AlarmKit sees
//  LiveContainer as the owner of the alarms, so the stop / snooze intents are not
//  resolved, custom sounds are looked up in LiveContainer's container, and the
//  background task identifier is not permitted. The app therefore refuses to run there
//  (LiveContainerBlockedView).
//
//  Detection: LiveContainer saves the original HOME in LC_HOME_PATH before replacing it
//  (LiveContainer/LCBootstrap.m: setenv("LC_HOME_PATH", getenv("HOME"), 0)).
//  A direct installation never has this variable.
//

import Foundation

enum RuntimeEnvironment {

    /// Environment variable in which LiveContainer saves the host's HOME.
    private static let lcHomePathKey = "LC_HOME_PATH"

    /// Whether the app runs as a LiveContainer guest. Fixed for the life of the process.
    static let isLiveContainer: Bool = {
        ProcessInfo.processInfo.environment[lcHomePathKey] != nil
    }()

    /// One line for logs.
    static var summary: String {
        isLiveContainer ? "LiveContainer guest (not supported)" : "Direct installation"
    }
}
