//
//  EventLog.swift
//  AlarmClock
//
//  Timeline of what happened to which alarm and when, for diagnosis.
//
//  When an alarm does not ring, the log shows at which step it broke
//  (create → register → fire → stop → register again).
//
//  Design:
//    - Static functions on an enum, so the app intents (not on the main actor) can call it.
//    - Stored in UserDefaults, shared by the app and the intents.
//    - At most maxEntries entries; the oldest are dropped.
//    - Can be written to Documents/Log/ as text, reachable from the Files app and the share sheet.
//

import Foundation

/// One log entry.
struct LogEntry: Codable, Identifiable {
    var id: UUID
    var timestamp: Date
    /// EventLog.Level.rawValue
    var level: String
    /// EventLog.Category.rawValue
    var category: String
    /// Related alarm ID, if any.
    var alarmID: String?
    var message: String

    init(level: String, category: String, alarmID: String?, message: String) {
        self.id = UUID()
        self.timestamp = Date()
        self.level = level
        self.category = category
        self.alarmID = alarmID
        self.message = message
    }
}

enum EventLog {

    /// Severity of an entry.
    enum Level: String, CaseIterable {
        case info = "Info"
        case warning = "Warning"
        case error = "Error"
    }

    /// What happened. Used for colors and the filter.
    enum Category: String {
        case bootstrap     = "Launch"
        case create        = "Create"
        case update        = "Edit"
        case delete        = "Delete"
        case toggle        = "Toggle"
        case scheduleOK    = "Registered"
        case scheduleNG    = "Registration failed"
        case cancel        = "Unregistered"
        case stopPressed   = "Stop button"
        case snoozePressed = "Snooze button"
        case reshuffle     = "Redraw"
        case purge         = "Cleanup"
        case sound         = "Sound"

        /// Level used when the caller does not give one.
        var defaultLevel: Level {
            self == .scheduleNG ? .error : .info
        }
    }

    private static let storageKey = "EventLog.entries"
    private static let maxEntries = 600

    /// Keeps concurrent writes from corrupting the list.
    private static let lock = NSLock()

    // MARK: - Recording

    static func log(_ category: Category, level: Level? = nil, alarmID: UUID? = nil, message: String = "") {
        log(category, level: level, alarmIDString: alarmID?.uuidString, message: message)
    }

    /// Variant taking the ID as a string (the app intents hold the ID as a String).
    static func log(_ category: Category, level: Level? = nil, alarmIDString: String?, message: String = "") {
        let resolvedLevel = level ?? category.defaultLevel
        let entry = LogEntry(
            level: resolvedLevel.rawValue,
            category: category.rawValue,
            alarmID: alarmIDString,
            message: message
        )

        lock.lock()
        defer { lock.unlock() }

        var all = loadRaw()
        all.append(entry)
        if all.count > maxEntries {
            all.removeFirst(all.count - maxEntries)
        }
        saveRaw(all)

        debugPrint("[\(resolvedLevel.rawValue)] [\(category.rawValue)] \(alarmIDString.map { String($0.prefix(8)) } ?? "-") \(message)")
    }

    // MARK: - Reading

    /// Entries, newest first.
    static func entries() -> [LogEntry] {
        loadRaw().reversed()
    }

    static func count() -> Int {
        loadRaw().count
    }

    static func clear() {
        lock.lock()
        defer { lock.unlock() }
        UserDefaults.standard.removeObject(forKey: storageKey)
    }

    // MARK: - Export

    /// The log as readable text, oldest first.
    static func exportText() -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"

        var lines: [String] = []
        lines.append("AlarmClock diagnostic log")
        lines.append("Exported: \(df.string(from: Date()))")
        lines.append("Entries: \(count())")
        lines.append(String(repeating: "-", count: 60))

        for e in loadRaw() {
            let time = df.string(from: e.timestamp)
            let idPart = e.alarmID ?? "-"
            lines.append("\(time)  \(e.level)  [\(e.category)]  id=\(idPart)")
            if !e.message.isEmpty {
                lines.append("    \(e.message)")
            }
        }

        return lines.joined(separator: "\n")
    }

    /// Writes the log to `Documents/Log/` and returns the file URL.
    ///
    /// Documents is shown in the Files app (UIFileSharingEnabled), so the file can also be
    /// opened there. The Log subfolder keeps it apart from the user's music folders.
    static func writeExportFile() -> URL? {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }

        let logDir = docs.appendingPathComponent("Log", isDirectory: true)
        if !fm.fileExists(atPath: logDir.path) {
            do {
                try fm.createDirectory(at: logDir, withIntermediateDirectories: true)
            } catch {
                debugPrint("[EventLog] failed to create Log directory: \(error)")
                return nil
            }
        }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd-HHmmss"
        let name = "AlarmClock-log-\(df.string(from: Date())).txt"
        let url = logDir.appendingPathComponent(name)

        do {
            try exportText().data(using: .utf8)?.write(to: url)
            return url
        } catch {
            debugPrint("[EventLog] export failed: \(error)")
            return nil
        }
    }

    // MARK: - Storage

    private static func loadRaw() -> [LogEntry] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let list = try? JSONDecoder().decode([LogEntry].self, from: data) else {
            return []
        }
        return list
    }

    private static func saveRaw(_ entries: [LogEntry]) {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}
