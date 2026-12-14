//
//  AlarmClockApp.swift
//  AlarmClock
//
//  Entry point. The app declares one scene; the scene owns the view hierarchy.
//
//  The app is meant to be installed directly (SideStore). Inside LiveContainer the
//  stop / snooze intents, the custom sounds and the background task do not work, so the
//  app shows LiveContainerBlockedView instead of the alarm list and does nothing else.
//

import SwiftUI

@main
struct AlarmClockApp: App {

    @State private var appState = AlarmAppState()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // The BGAppRefresh handler must be registered before launch finishes.
        // Inside LiveContainer the identifier is not permitted, so it is skipped.
        if !RuntimeEnvironment.isLiveContainer {
            TimeZoneWatcher.registerBackgroundTask()
        }
    }

    var body: some Scene {
        WindowGroup {
            if RuntimeEnvironment.isLiveContainer {
                LiveContainerBlockedView()
            } else {
                AlarmListView()
                    .environment(appState)
                    .task {
                        await appState.bootstrap()
                    }
                    .onChange(of: scenePhase) { _, newPhase in
                        // Coming back to the foreground re-syncs and redraws the next sound.
                        // bootstrap() is idempotent and skips a second call within a few seconds.
                        if newPhase == .active {
                            Task { await appState.bootstrap() }
                        }
                    }
            }
        }
    }
}
