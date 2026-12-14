//
//  AlarmStorage.swift
//  AlarmClock
//
//  Saves the alarm list as Codable JSON in UserDefaults.
//  AlarmKit keeps its own registrations, but the app's settings (sound source, folder,
//  snooze) exist only here, so this storage is the single source of truth.
//

import Foundation

/// Alarm list persistence.
///
/// Used by the app intents as well, hence `@unchecked Sendable`.
/// It holds only UserDefaults and constant keys, which are thread-safe.
final class AlarmStorage: @unchecked Sendable {
    static let shared = AlarmStorage()

    private let key = "alarms_v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> [AlarmItem] {
        guard let data = defaults.data(forKey: key) else { return [] }
        do {
            return try JSONDecoder().decode([AlarmItem].self, from: data)
        } catch {
            EventLog.log(.bootstrap, level: .error, message: "Could not read the saved alarms: \(error)")
            return []
        }
    }

    func save(_ alarms: [AlarmItem]) {
        do {
            defaults.set(try JSONEncoder().encode(alarms), forKey: key)
        } catch {
            EventLog.log(.bootstrap, level: .error, message: "Could not save the alarms: \(error)")
        }
    }

    // MARK: - Time zone tracking (shared by the three time zone checks)

    private let tzKey = "lastKnownTimeZone"

    var lastKnownTimeZoneIdentifier: String? {
        get { defaults.string(forKey: tzKey) }
        set { defaults.set(newValue, forKey: tzKey) }
    }
}
