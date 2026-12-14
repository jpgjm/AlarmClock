//
//  LiveContainerBlockedView.swift
//  AlarmClock
//
//  Shown instead of the app when it runs inside LiveContainer.
//  An alert explains it on every launch; after it is closed the screen still blocks the app.
//

import SwiftUI

struct LiveContainerBlockedView: View {
    @State private var showsNotice = true

    var body: some View {
        ContentUnavailableView {
            Label("Not available in LiveContainer", systemImage: "exclamationmark.triangle")
        } description: {
            Text("Alarm Clock is made to be installed directly, for example with SideStore. Inside LiveContainer the alarm buttons and custom sounds don't work, so the app can't be used here.")
        }
        .alert("Not made for LiveContainer", isPresented: $showsNotice) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Install Alarm Clock directly (for example with SideStore) to use it.")
        }
        .onAppear {
            EventLog.log(.bootstrap, level: .warning, message: "Launched inside LiveContainer; the app is blocked")
        }
    }
}
