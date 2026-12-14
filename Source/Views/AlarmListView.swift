//
//  AlarmListView.swift
//  AlarmClock
//
//  Alarm list. The switch turns an alarm on or off, tapping a row edits it, "+" adds one.
//  Snooze instances are not listed; pending ones appear in the "Snoozed" section.
//

import SwiftUI

struct AlarmListView: View {
    @Environment(AlarmAppState.self) private var appState

    @State private var editingItem: AlarmItem?
    @State private var isNew: Bool = false
    @State private var showDiagnostics: Bool = false

    var body: some View {
        NavigationStack {
            List {
                // AlarmKit refused a registration. The affected alarm will not ring.
                if !appState.failedAlarmIDs.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label("Couldn't register an alarm", systemImage: "exclamationmark.triangle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.red)
                                Spacer()
                                Button {
                                    appState.dismissScheduleFailure()
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Dismiss")
                            }
                            Text("The marked alarm won't ring. Open it and save it again, or delete it and create it again.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let msg = appState.lastScheduleFailureMessage, !msg.isEmpty {
                                Text(msg)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.red.opacity(0.9))
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if !appState.pendingSnoozeInstances.isEmpty {
                    Section("Snoozed") {
                        ForEach(appState.pendingSnoozeInstances) { snooze in
                            HStack {
                                Image(systemName: "moon.zzz.fill")
                                    .foregroundStyle(.orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(String(format: "%02d:%02d", snooze.hour, snooze.minute))
                                        .font(.title3.monospacedDigit())
                                    if !snooze.label.isEmpty {
                                        Text(snooze.label)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Button("Cancel") {
                                    appState.cancelSnooze(forRootID: snooze.snoozeSourceID ?? snooze.id)
                                }
                                .buttonStyle(.borderless)
                                .font(.footnote)
                            }
                        }
                    }
                }

                if appState.visibleAlarms.isEmpty {
                    ContentUnavailableView {
                        Label("No alarms yet", systemImage: "alarm")
                    } description: {
                        Text("Tap + to add an alarm.")
                    }
                    .listRowBackground(Color.clear)
                }
                ForEach(appState.visibleAlarms) { alarm in
                    row(for: alarm)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            isNew = false
                            editingItem = alarm
                        }
                }
                .onDelete { indexSet in
                    let ids = indexSet.map { appState.visibleAlarms[$0].id }
                    for id in ids {
                        appState.delete(id)
                    }
                }
            }
            .navigationTitle("Alarms")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showDiagnostics = true
                    } label: {
                        Image(systemName: "stethoscope")
                    }
                    .accessibilityLabel("Diagnostics")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isNew = true
                        editingItem = AlarmItem.defaultForNewAlarm()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add alarm")
                }
            }
            .sheet(item: $editingItem) { item in
                AlarmEditView(item: item, isNew: isNew)
            }
            .sheet(isPresented: $showDiagnostics) {
                DiagnosticsView()
            }
        }
    }

    @ViewBuilder
    private func row(for alarm: AlarmItem) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(String(format: "%02d:%02d", alarm.hour, alarm.minute))
                        .font(.system(size: 34, weight: .light, design: .rounded))
                        .foregroundStyle(alarm.enabled ? .primary : .secondary)
                    if appState.failedAlarmIDs.contains(alarm.id) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .accessibilityLabel("Registration failed")
                    }
                }
                if !alarm.label.isEmpty {
                    Text(alarm.label)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(alarm.scheduleLabel())
                    .font(.caption)
                    .foregroundStyle(.tertiary)

                soundSummaryLabel(for: alarm)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { alarm.enabled },
                set: { appState.toggleEnabled(alarm.id, enabled: $0) }
            ))
            .labelsHidden()
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func soundSummaryLabel(for alarm: AlarmItem) -> some View {
        switch alarm.soundSourceMode {
        case .defaultSound:
            EmptyView()

        case .fixed:
            if let sn = alarm.customSoundName, !sn.isEmpty {
                let name = SoundLibraryService.shared.entry(byFileName: sn)?.displayName ?? sn
                Label(name, systemImage: "bell.badge")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

        case .random:
            let summary = RandomSourceSummary.text(for: alarm)
            if !summary.isEmpty {
                Label(summary, systemImage: "shuffle")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }
}

/// Short description of a random alarm's sources, shared by the list and the editor.
enum RandomSourceSummary {
    static func text(useFolder: Bool, folderName: String?, hasFolder: Bool, soundCount: Int) -> String {
        var parts: [String] = []
        if useFolder {
            parts.append(hasFolder ? "Folder: \(folderName ?? "?")" : "Folder: not picked")
        }
        if soundCount > 0 {
            parts.append(soundCount == 1 ? "1 sound" : "\(soundCount) sounds")
        }
        return parts.joined(separator: " + ")
    }

    static func text(for alarm: AlarmItem) -> String {
        text(useFolder: alarm.randomSourceUseFolder,
             folderName: alarm.folderName,
             hasFolder: alarm.folderBookmark != nil,
             soundCount: alarm.randomSourceLibraryFileNames.count)
    }
}
