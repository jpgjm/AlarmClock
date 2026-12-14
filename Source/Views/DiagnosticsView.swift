//
//  DiagnosticsView.swift
//  AlarmClock
//
//  Shows what AlarmKit actually has registered.
//
//  "The app shows the alarm, but it doesn't ring" can only be traced when the AlarmKit side
//  is visible. This screen shows:
//    - the app version, device and permission state
//    - every alarm registered with AlarmKit (ID and state)
//    - the app's alarms matched against them
//        * in both       → fine
//        * app only      → registration failed (won't ring)
//        * AlarmKit only → orphan registration (an unexpected alarm may ring)
//    - the sound each alarm will use, and whether the file exists
//

import AlarmKit
import SwiftUI

struct DiagnosticsView: View {
    @Environment(AlarmAppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var registered: [UUID: String] = [:]   // AlarmKit ID → state text
    @State private var authState: String = "-"
    @State private var refreshedAt: Date = Date()
    @State private var logCount: Int = 0
    @State private var deviceSummary: String = ""

    var body: some View {
        NavigationStack {
            List {
                Section("App") {
                    Text(deviceSummary)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    LabeledContent("Alarm permission", value: authState)
                }

                Section {
                    LabeledContent("Alarms in the app", value: "\(appState.alarms.count)")
                    LabeledContent("Registered with AlarmKit", value: "\(registered.count)")
                    LabeledContent("Updated", value: timeText(refreshedAt))
                } header: {
                    Text("Summary")
                } footer: {
                    Text("If AlarmKit has fewer registrations than the app has turned-on alarms, some registrations failed.")
                        .font(.caption2)
                }

                Section("Alarms") {
                    ForEach(appState.alarms) { alarm in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(String(format: "%02d:%02d", alarm.hour, alarm.minute))
                                    .font(.headline.monospacedDigit())
                                if !alarm.label.isEmpty {
                                    Text(alarm.label)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                statusBadge(for: alarm)
                            }
                            Text("id: \(alarm.id.uuidString)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                            if let state = registered[alarm.id] {
                                Text("AlarmKit state: \(state)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Text("On: \(alarm.enabled ? "yes" : "no") / Sound: \(AlarmAppState.modeText(alarm.soundSourceMode))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            soundFileStatus(for: alarm)
                        }
                        .padding(.vertical, 2)
                    }
                }

                // Registrations left in AlarmKit with no alarm in the app.
                let orphans = registered.keys.filter { id in
                    !appState.alarms.contains(where: { $0.id == id })
                }
                if !orphans.isEmpty {
                    Section {
                        ForEach(orphans, id: \.self) { id in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(id.uuidString)
                                    .font(.caption2.monospaced())
                                    .lineLimit(1)
                                Text("state: \(registered[id] ?? "-")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button(role: .destructive) {
                            purgeOrphans()
                        } label: {
                            Label("Remove all orphan registrations", systemImage: "trash")
                        }
                    } header: {
                        Text("Orphan registrations (\(orphans.count))")
                    } footer: {
                        Text("These are registered with AlarmKit but have no alarm in the app. Too many of them can reach the alarm limit, and new alarms then can't be registered.")
                            .font(.caption2)
                    }
                }

                Section {
                    NavigationLink {
                        LogView()
                    } label: {
                        Label("View log (\(logCount))", systemImage: "list.bullet.rectangle")
                    }
                } header: {
                    Text("Log")
                } footer: {
                    Text("Creating, registering and stopping alarms, in order. The log can be exported as a text file from that screen.")
                        .font(.caption2)
                }
            }
            .navigationTitle("Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Refresh")
                }
            }
            .onAppear { reload() }
        }
    }

    // MARK: - Helpers

    private func reload() {
        registered = AlarmService.shared.currentRegisteredAlarmStatesText()
        authState = AlarmService.shared.authorizationStateText()
        logCount = EventLog.count()
        deviceSummary = DeviceInfo.summary
        refreshedAt = Date()
    }

    private func purgeOrphans() {
        let keep = Set(appState.alarms.map { $0.id })
        AlarmService.shared.purgeOrphanRegistrations(keepingIDs: keep)
        reload()
    }

    @ViewBuilder
    private func statusBadge(for alarm: AlarmItem) -> some View {
        if !alarm.enabled {
            badge("Off", color: .gray)
        } else if registered[alarm.id] != nil {
            badge("Registered", color: .green)
        } else {
            badge("Not registered", color: .red)
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.2))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    /// Whether the sound the alarm will use exists.
    @ViewBuilder
    private func soundFileStatus(for alarm: AlarmItem) -> some View {
        switch alarm.soundSourceMode {
        case .defaultSound:
            Text("Sound: system default")
                .font(.caption2)
                .foregroundStyle(.tertiary)

        case .fixed:
            if let name = alarm.customSoundName, !name.isEmpty {
                let exists = SoundLibraryService.shared.soundFileExists(named: name)
                Text("Sound: \(name) \(exists ? "(found)" : "(missing)")")
                    .font(.caption2.monospaced())
                    .foregroundStyle(exists ? Color.secondary : Color.red)
                    .lineLimit(1)
            } else {
                Text("Sound: none selected (plays the system default)")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

        case .random:
            let count = SoundLibraryService.shared.candidateCount(
                useFolder: alarm.randomSourceUseFolder,
                folderBookmark: alarm.folderBookmark,
                libraryFileNames: alarm.randomSourceLibraryFileNames
            )
            Text("Candidates: \(count)\(count == 0 ? " (plays the system default)" : "")")
                .font(.caption2)
                .foregroundStyle(count == 0 ? Color.orange : Color.secondary)

            // The prepared file changes when the next sound is redrawn, without ringing.
            if let next = SoundLibraryService.shared.currentPreparedSoundDescription(alarmID: alarm.id) {
                Text("Next sound file: \(next)")
                    .font(.caption2)
                    .foregroundStyle(.blue)
                    .lineLimit(2)
            }
        }
    }

    private func timeText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "H:mm:ss"
        return f.string(from: date)
    }
}
