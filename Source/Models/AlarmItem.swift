//
//  AlarmItem.swift
//  AlarmClock
//
//  One alarm as the user edits it. Its id is the AlarmKit alarm ID (1:1).
//
//  Sound source modes:
//    - .defaultSound: the system alarm sound (the default for new alarms)
//    - .fixed: one imported sound (customSoundName)
//    - .random: one sound drawn from a folder the user picked and / or imported sounds
//
//  Schedule kinds:
//    - .weekly(days): every week on the given days  → AlarmKit .relative + .weekly
//    - .oneShotAt(date): once at a specific date and time  → AlarmKit .fixed(Date)
//

import Foundation

/// How the alarm picks its sound when it fires.
enum SoundSourceMode: String, Codable {
    /// The system alarm sound.
    case defaultSound
    /// The one sound in customSoundName.
    case fixed
    /// One sound drawn at random from several sources:
    /// - the folder in folderBookmark (searched recursively) when randomSourceUseFolder is true
    /// - the imported sounds listed in randomSourceLibraryFileNames
    case random
}

struct AlarmItem: Codable, Identifiable, Equatable {
    let id: UUID
    var hour: Int
    var minute: Int
    var schedule: Schedule
    var enabled: Bool
    var label: String
    var snoozeEnabled: Bool
    var snoozeMinutes: Int

    // MARK: - Sound

    var soundSourceMode: SoundSourceMode

    /// .fixed: file name in Library/Sounds, passed as is to AlarmKit's `.named(_:)`.
    var customSoundName: String?

    /// .random: whether the picked folder is part of the draw.
    var randomSourceUseFolder: Bool

    /// .random: security-scoped bookmark of the folder the user picked in the Files picker.
    /// nil while no folder has been picked. The alarm then plays the default sound
    /// unless imported sounds are also selected.
    var folderBookmark: Data?

    /// .random: name of the picked folder, for display only.
    var folderName: String?

    /// .random: imported sounds (file names in Library/Sounds) that are part of the draw.
    var randomSourceLibraryFileNames: Set<String>

    // MARK: - Snooze instance
    //
    // Pressing snooze registers a one-shot alarm N minutes later (a snooze instance).
    // It is stored as an AlarmItem because syncSchedule() removes AlarmKit registrations
    // that have no item in the app. Snooze instances are hidden from the list and
    // removed once their time has passed.

    /// true for a one-shot alarm created by snooze.
    var isSnoozeInstance: Bool

    /// ID of the original alarm. Snooze instances share its draw history, and there is
    /// at most one snooze instance per original alarm. Snoozing a snooze instance keeps
    /// pointing at the first original alarm.
    var snoozeSourceID: UUID?

    // MARK: - Schedule

    enum Schedule: Codable, Equatable {
        /// ISO weekdays: 1 = Monday … 7 = Sunday.
        case weekly(days: Set<Int>)
        case oneShotAt(date: Date)
    }

    // MARK: - Init

    init(
        id: UUID = UUID(),
        hour: Int,
        minute: Int,
        schedule: Schedule,
        enabled: Bool = true,
        label: String = "",
        snoozeEnabled: Bool = true,
        snoozeMinutes: Int = 5,
        soundSourceMode: SoundSourceMode = .defaultSound,
        customSoundName: String? = nil,
        randomSourceUseFolder: Bool = false,
        folderBookmark: Data? = nil,
        folderName: String? = nil,
        randomSourceLibraryFileNames: Set<String> = [],
        isSnoozeInstance: Bool = false,
        snoozeSourceID: UUID? = nil
    ) {
        self.id = id
        self.hour = hour
        self.minute = minute
        self.schedule = schedule
        self.enabled = enabled
        self.label = label
        self.snoozeEnabled = snoozeEnabled
        self.snoozeMinutes = snoozeMinutes
        self.soundSourceMode = soundSourceMode
        self.customSoundName = customSoundName
        self.randomSourceUseFolder = randomSourceUseFolder
        self.folderBookmark = folderBookmark
        self.folderName = folderName
        self.randomSourceLibraryFileNames = randomSourceLibraryFileNames
        self.isSnoozeInstance = isSnoozeInstance
        self.snoozeSourceID = snoozeSourceID
    }

    // MARK: - Convenience

    /// A copy with a new ID and the same settings.
    ///
    /// AlarmKit does not always fire an alarm whose ID was used for an earlier registration
    /// (schedule() reports no error, but it never rings). An edited alarm is therefore
    /// registered again under a new ID.
    func replacingID(with newID: UUID = UUID()) -> AlarmItem {
        var copy = AlarmItem(
            id: newID,
            hour: hour,
            minute: minute,
            schedule: schedule
        )
        copy.enabled = enabled
        copy.label = label
        copy.snoozeEnabled = snoozeEnabled
        copy.snoozeMinutes = snoozeMinutes
        copy.soundSourceMode = soundSourceMode
        copy.customSoundName = customSoundName
        copy.randomSourceUseFolder = randomSourceUseFolder
        copy.folderBookmark = folderBookmark
        copy.folderName = folderName
        copy.randomSourceLibraryFileNames = randomSourceLibraryFileNames
        copy.isSnoozeInstance = isSnoozeInstance
        copy.snoozeSourceID = snoozeSourceID
        return copy
    }

    /// The snooze instance that rings N minutes after `now`.
    ///
    /// All sound settings are kept. The ID is new, so in .random mode a new sound is drawn
    /// (the draw history is shared with the original alarm through snoozeSourceID).
    func makingSnoozeInstance(now: Date = Date(), calendar: Calendar = .current) -> AlarmItem {
        let fireDate = now.addingTimeInterval(TimeInterval(snoozeMinutes * 60))
        let comps = calendar.dateComponents([.hour, .minute], from: fireDate)

        var instance = replacingID()
        instance.hour = comps.hour ?? 0
        instance.minute = comps.minute ?? 0
        instance.schedule = .oneShotAt(date: fireDate)
        instance.enabled = true
        // Mark it as a snooze once; a snooze of a snooze keeps the label.
        if !isSnoozeInstance {
            instance.label = label.isEmpty ? "Snooze" : "\(label) (snooze)"
        }
        instance.isSnoozeInstance = true
        instance.snoozeSourceID = snoozeSourceID ?? id
        return instance
    }

    /// Whether this is a snooze instance whose time has passed. Always false for normal alarms.
    func isExpiredSnoozeInstance(now: Date = Date()) -> Bool {
        guard isSnoozeInstance else { return false }
        guard case .oneShotAt(let date) = schedule else { return false }
        return date < now
    }

    /// Defaults for a new alarm: the current time, every day, the default sound,
    /// snooze on (5 minutes).
    static func defaultForNewAlarm(now: Date = Date(), calendar: Calendar = .current) -> AlarmItem {
        let comps = calendar.dateComponents([.hour, .minute], from: now)
        return AlarmItem(
            hour: comps.hour ?? 7,
            minute: comps.minute ?? 0,
            schedule: .weekly(days: [1, 2, 3, 4, 5, 6, 7]),
            soundSourceMode: .defaultSound
        )
    }

    /// Short schedule text for the UI.
    func scheduleLabel() -> String {
        switch schedule {
        case .weekly(let days):
            return Self.weekdaysDisplayLabel(days: days)
        case .oneShotAt(let date):
            return "\(Self.dateText(date)) only"
        }
    }

    /// Date text such as "Dec 15 (Tue)". English is used regardless of the device language.
    static func dateText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d (EEE)"
        return f.string(from: date)
    }

    /// Short weekday names, index 0 = Monday.
    static let weekdayShortNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    /// The chosen days in order, such as "Mon, Wed, Fri" (always listed, also for all seven).
    static func weekdaysDisplayLabel(days: Set<Int>) -> String {
        days.sorted().map { weekdayShortNames[$0 - 1] }.joined(separator: ", ")
    }
}
