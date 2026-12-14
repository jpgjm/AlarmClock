//
//  LogView.swift
//  AlarmClock
//
//  Log screen (opened from Diagnostics): entries with their level, a category filter, and export.
//
//  Sharing uses ShareSheet (UIActivityViewController in a `.sheet`) instead of ShareLink:
//  on iPad, ShareLink opens a popover anchored to the button, which can run off the screen.
//

import SwiftUI

struct LogView: View {
    @State private var logs: [LogEntry] = []
    /// What to share; the sheet is open while this is not nil.
    @State private var shareTarget: ShareTarget?
    /// Message when the export failed.
    @State private var exportError: String?
    @State private var showClearConfirm = false

    /// Category filter; nil shows everything.
    @State private var filter: String?

    /// Logs after the filter.
    private var visibleLogs: [LogEntry] {
        guard let filter else { return logs }
        return logs.filter { $0.category == filter }
    }

    /// Only categories that occur in the log are offered as filters.
    private var availableCategories: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for entry in logs where !seen.contains(entry.category) {
            seen.insert(entry.category)
            ordered.append(entry.category)
        }
        return ordered.sorted()
    }

    var body: some View {
        List {
            if logs.isEmpty {
                ContentUnavailableView {
                    Label("No entries", systemImage: "list.bullet.rectangle")
                } description: {
                    Text("Creating, registering and stopping alarms is recorded here.")
                }
                .listRowBackground(Color.clear)
            } else {
                if !availableCategories.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                filterChip(title: "All", value: nil)
                                ForEach(availableCategories, id: \.self) { category in
                                    filterChip(title: category, value: category)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("Filter")
                    }
                }

                Section {
                    ForEach(visibleLogs) { entry in
                        row(for: entry)
                    }
                } header: {
                    Text(filter == nil
                         ? "\(visibleLogs.count) entries, newest first"
                         : "\(filter!): \(visibleLogs.count) entries")
                } footer: {
                    Text("The share button writes the log to a text file and opens the share sheet. The file also stays in the Files app under Alarm Clock > Log.")
                        .font(.caption2)
                }
            }
        }
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Writes the file, then opens the share sheet.
            ToolbarItem(placement: .primaryAction) {
                Button {
                    exportAndShare()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share log")
                .disabled(logs.isEmpty)
            }

            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        reload()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label("Clear log", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
            }
        }
        .onAppear { reload() }
        .sheet(item: $shareTarget) { target in
            ShareSheet(items: [target.url])
        }
        .confirmationDialog("Clear the whole log?", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                EventLog.clear()
                reload()
            }
            Button("Cancel", role: .cancel) { }
        }
        .alert("Couldn't export the log",
               isPresented: Binding(get: { exportError != nil },
                                    set: { if !$0 { exportError = nil } }),
               presenting: exportError) { _ in
            Button("OK", role: .cancel) { exportError = nil }
        } message: { msg in
            Text(msg)
        }
    }

    // MARK: - Parts

    @ViewBuilder
    private func filterChip(title: String, value: String?) -> some View {
        let isSelected = (filter == value)
        Button {
            filter = value
        } label: {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? Color.accentColor : Color(.tertiarySystemFill))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func row(for entry: LogEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(entry.level)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(levelColor(entry.level))
                Text(entry.category)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(categoryColor(entry.category))
                Spacer()
                Text(timeText(entry.timestamp))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.secondary)
            }
            if !entry.message.isEmpty {
                Text(entry.message)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let id = entry.alarmID, !id.isEmpty {
                Text("id: \(id)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 3)
    }

    // MARK: - Helpers

    private func reload() {
        logs = EventLog.entries()
    }

    /// Writes the log to a file and opens the share sheet.
    private func exportAndShare() {
        if let url = EventLog.writeExportFile() {
            shareTarget = ShareTarget(url: url)
        } else {
            exportError = "The log file couldn't be created. Check the free storage."
        }
    }

    private func categoryColor(_ category: String) -> Color {
        switch category {
        case EventLog.Category.scheduleNG.rawValue:  return .red
        case EventLog.Category.scheduleOK.rawValue:  return .green
        case EventLog.Category.stopPressed.rawValue: return .orange
        case EventLog.Category.snoozePressed.rawValue: return .orange
        case EventLog.Category.reshuffle.rawValue:   return .blue
        case EventLog.Category.purge.rawValue:       return .purple
        default:                                     return .primary
        }
    }

    private func levelColor(_ level: String) -> Color {
        switch level {
        case EventLog.Level.error.rawValue:   return .red
        case EventLog.Level.warning.rawValue: return .orange
        default:                              return .secondary
        }
    }

    private func timeText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "H:mm:ss.SSS"
        return f.string(from: date)
    }
}
