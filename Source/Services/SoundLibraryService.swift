//
//  SoundLibraryService.swift
//  AlarmClock
//
//  Manages the sound files passed to AlarmKit's `AlertConfiguration.AlertSound.named("file.ext")`.
//
//  Location:
//    `Library/Sounds/` in the app's container. AlarmKit looks there by default, so a file
//    placed there is found by its name alone (WWDC25 session 230).
//    Imported sounds are stored as `{UUID}.{ext}`; their display names are kept in UserDefaults.
//    A sound drawn from the user's folder is copied to `prepared-{alarmID}.{ext}`.
//
//  Formats:
//    wav / aiff / caf and flac were confirmed on a device. mp3 / m4a / aac should work;
//    iOS 26.0 had a reported bug with them (better from 26.1).
//

import AVFoundation
import Foundation
import MediaPlayer

/// One imported sound.
/// - fileName: file name in `Library/Sounds/` with extension (for example "abc123.wav"),
///   passed as is to AlarmKit's `.named(fileName)`.
/// - displayName: original name without extension, for the UI.
struct SoundEntry: Codable, Identifiable, Equatable {
    var id: UUID
    var fileName: String
    var displayName: String

    /// The string passed to AlarmKit's `.named(_:)`; same as fileName.
    var alarmKitName: String { fileName }
}

/// Result of a random draw, with enough detail for the log (which sound, how many candidates).
struct PreparedSound {
    /// File name passed to AlarmKit's `.named(_:)`.
    let alarmKitName: String
    /// Name of the drawn sound (the display name for imported sounds).
    let sourceName: String
    /// Number of candidates.
    let candidateCount: Int
    /// Number of candidates left out because they were played recently.
    let excludedCount: Int
    /// Extension of the file passed to AlarmKit.
    let deliveredExtension: String
}

/// Sound management.
///
/// Used by the app intents (without the UI) as well, hence `@unchecked Sendable`.
/// It holds only FileManager, UserDefaults and constants, which are thread-safe.
final class SoundLibraryService: @unchecked Sendable {
    static let shared = SoundLibraryService()

    private let fm = FileManager.default
    private let defaults = UserDefaults.standard
    private let metadataKey = "SoundLibrary.entries"

    /// Prefix of the per-alarm draw history keys ("SoundHistory.<alarm ID>").
    private let historyKeyPrefix = "SoundHistory."

    /// How many recent sounds the history keeps. Larger values avoid repeats over more days,
    /// but have less effect when a folder has few candidates.
    private let maxHistorySize = 10

    // MARK: - Paths

    /// `Library/Sounds/`, created on first use.
    private var soundsDirectory: URL {
        let soundsURL = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sounds", isDirectory: true)
        if !fm.fileExists(atPath: soundsURL.path) {
            try? fm.createDirectory(at: soundsURL, withIntermediateDirectories: true)
        }
        return soundsURL
    }

    /// File URL of an imported sound (for preview playback).
    func fileURL(for entry: SoundEntry) -> URL {
        soundsDirectory.appendingPathComponent(entry.fileName)
    }

    /// Extensions that can be passed to AlarmKit.
    ///
    /// FLAC is played by AlarmKit as is (confirmed on a device). Converting it to m4a took
    /// 3–4 seconds, which risked the app intent time limit, so there is no conversion.
    static let alarmKitSupportedExtensions: Set<String> = [
        "wav", "aiff", "aif", "caf", "mp3", "m4a", "aac", "flac"
    ]

    // MARK: - Imported sounds

    /// Imported sounds in display order. Files named "prepared-…" are not listed.
    func entries() -> [SoundEntry] {
        guard let data = defaults.data(forKey: metadataKey),
              let list = try? JSONDecoder().decode([SoundEntry].self, from: data) else {
            return []
        }
        // Drop entries whose file is gone.
        let alive = list.filter { entry in
            fm.fileExists(atPath: soundsDirectory.appendingPathComponent(entry.fileName).path)
        }
        if alive.count != list.count {
            saveEntries(alive)
        }
        return alive
    }

    func entry(byFileName name: String) -> SoundEntry? {
        entries().first { $0.fileName == name }
    }

    // MARK: - Import from the music library

    enum MusicImportError: Error, LocalizedError {
        case noAssetURL           // assetURL is nil (DRM-protected or not downloaded)
        case exportFailed(String) // AVAssetExportSession failed
        case fileSystemError(Error)

        var errorDescription: String? {
            switch self {
            case .noAssetURL:
                return "This song is an Apple Music subscription song or is not downloaded to this device, so it can't be used as an alarm sound. Choose a song synced from a computer or one without DRM."
            case .exportFailed(let msg):
                return "Couldn't export the song: \(msg)"
            case .fileSystemError(let e):
                return "Couldn't save the file: \(e.localizedDescription)"
            }
        }
    }

    /// Exports a music library song to Library/Sounds/{UUID}.m4a and adds it as an imported sound.
    ///
    /// Display name: "Title - Artist" (either part may be missing).
    /// Apple Music subscription songs fail (assetURL is nil or DRM blocks the export).
    func importFromMediaItem(_ mediaItem: MPMediaItem) async throws -> SoundEntry {
        guard let assetURL = mediaItem.assetURL else {
            throw MusicImportError.noAssetURL
        }

        let uuid = UUID()
        let destName = "\(uuid.uuidString).m4a"
        let destURL = soundsDirectory.appendingPathComponent(destName)
        if fm.fileExists(atPath: destURL.path) {
            try? fm.removeItem(at: destURL)
        }

        let asset = AVURLAsset(url: assetURL)
        guard let exporter = AVAssetExportSession(
            asset: asset,
            presetName: AVAssetExportPresetAppleM4A
        ) else {
            throw MusicImportError.exportFailed("Couldn't create AVAssetExportSession")
        }
        exporter.outputURL = destURL
        exporter.outputFileType = .m4a

        await exporter.export()

        switch exporter.status {
        case .completed:
            break
        case .failed:
            throw MusicImportError.exportFailed(exporter.error?.localizedDescription ?? "Unknown error")
        case .cancelled:
            throw MusicImportError.exportFailed("Cancelled")
        default:
            throw MusicImportError.exportFailed("Status \(exporter.status.rawValue)")
        }

        let title = (mediaItem.title ?? "").trimmingCharacters(in: .whitespaces)
        let artist = (mediaItem.artist ?? "").trimmingCharacters(in: .whitespaces)
        let displayName: String
        if !title.isEmpty && !artist.isEmpty {
            displayName = "\(title) - \(artist)"
        } else if !title.isEmpty {
            displayName = title
        } else if !artist.isEmpty {
            displayName = artist
        } else {
            displayName = uuid.uuidString
        }

        let entry = SoundEntry(id: uuid, fileName: destName, displayName: displayName)
        var all = entries()
        all.append(entry)
        saveEntries(all)
        return entry
    }

    // MARK: - Prepared alarm sound (random draw)

    /// File name prefix of the sound drawn for one alarm. Not listed by entries().
    private static let preparedPrefix = "prepared-"

    /// Prefix of temporary files used while replacing a prepared sound.
    /// The leading dot keeps them hidden and out of the scan.
    private static let temporaryPrefix = ".tmp-"

    /// Draws one sound for an alarm from its sources.
    ///
    /// Sources:
    ///   - useFolder + folderBookmark: the folder the user picked (searched recursively)
    ///   - libraryFileNames: imported sounds already in Library/Sounds
    ///
    /// A sound from the folder is copied to Library/Sounds/prepared-{alarmID}.{ext}, where
    /// AlarmKit can find it. An imported sound is already there and is used as is.
    /// Recently played sounds are left out (draw history, keyed by file name).
    ///
    /// - Parameters:
    ///   - alarmID: AlarmItem.id (key of the prepared file)
    ///   - historyKeyID: key of the draw history; nil uses alarmID. Snooze instances pass the
    ///     original alarm's ID so that "alarm → snooze 1 → snooze 2" avoids repeats.
    /// - Returns: what was prepared, or nil when there is no candidate or the copy failed.
    func prepareAlarmSound(
        alarmID: UUID,
        historyKeyID: UUID? = nil,
        useFolder: Bool,
        folderBookmark: Data?,
        libraryFileNames: Set<String>
    ) async -> PreparedSound? {
        let historyID = historyKeyID ?? alarmID

        // The folder must stay open while it is scanned and while the drawn file is copied.
        return withSourceFolder(useFolder: useFolder, folderBookmark: folderBookmark, alarmID: alarmID) { folderURL in
            let gathered = gatherCandidates(
                folderURL: folderURL,
                libraryFileNames: libraryFileNames,
                allowedExtensions: nil
            )
            let candidates = gathered.urls
            if gathered.notDownloaded > 0 {
                EventLog.log(.sound, level: .warning, alarmID: alarmID,
                             message: "Skipped \(gathered.notDownloaded) file(s) that are not downloaded (no download while drawing)")
            }
            guard !candidates.isEmpty else {
                EventLog.log(.sound, alarmID: alarmID,
                             message: "No candidate (folder \(folderURL == nil ? "not available" : "empty or not downloaded"), imported sounds \(libraryFileNames.count))")
                return nil
            }

            guard let draw = pickWithHistory(candidates: candidates, historyID: historyID) else {
                return nil
            }
            let picked = draw.picked
            let sourceName = entry(byFileName: picked.lastPathComponent)?.displayName
                ?? picked.lastPathComponent

            let pickedDir = picked.deletingLastPathComponent().standardizedFileURL
            if pickedDir.path == soundsDirectory.standardizedFileURL.path {
                // Imported sound: AlarmKit can read it where it is. Remove an old prepared copy.
                removePreparedFiles(alarmID: alarmID)
                return PreparedSound(
                    alarmKitName: picked.lastPathComponent,
                    sourceName: sourceName,
                    candidateCount: candidates.count,
                    excludedCount: draw.excludedCount,
                    deliveredExtension: picked.pathExtension.lowercased()
                )
            }

            // From the folder: copy to Library/Sounds/prepared-{alarmID}.{ext} (no conversion).
            let ext = picked.pathExtension.lowercased()
            let destName = "\(Self.preparedPrefix)\(alarmID.uuidString).\(ext)"
            let destURL = soundsDirectory.appendingPathComponent(destName)
            removePreparedFiles(alarmID: alarmID)
            do {
                try fm.copyItem(at: picked, to: destURL)
            } catch {
                EventLog.log(.sound, level: .error, alarmID: alarmID,
                             message: "Could not copy \(picked.lastPathComponent): \(error.localizedDescription)")
                return nil
            }
            return PreparedSound(
                alarmKitName: destName,
                sourceName: sourceName,
                candidateCount: candidates.count,
                excludedCount: draw.excludedCount,
                deliveredExtension: ext
            )
        }
    }

    // MARK: - Draw internals

    /// Opens the picked folder (when the folder is part of the draw) for the duration of `body`.
    /// `body` gets nil when the folder is not used or cannot be opened.
    private func withSourceFolder<T>(
        useFolder: Bool,
        folderBookmark: Data?,
        alarmID: UUID?,
        _ body: (URL?) -> T
    ) -> T {
        guard useFolder, let folderBookmark else { return body(nil) }
        if let result = SoundFolderAccess.withFolder(folderBookmark, alarmID: alarmID, { body($0) }) {
            return result
        }
        return body(nil)
    }

    /// Collects candidates.
    ///
    /// Files of the folder that are not downloaded (dataless) are left out and counted in
    /// `notDownloaded`; drawing never downloads (SoundFolderAccess).
    ///
    /// - Parameter allowedExtensions: nil allows every supported extension. A value limits the
    ///   candidates to those extensions (refreshPreparedSound must keep the file name).
    private func gatherCandidates(
        folderURL: URL?,
        libraryFileNames: Set<String>,
        allowedExtensions: Set<String>?
    ) -> (urls: [URL], notDownloaded: Int) {
        let allowed = allowedExtensions ?? Self.alarmKitSupportedExtensions
        var candidates: [URL] = []
        var notDownloaded = 0

        if let folderURL {
            let scan = folderSoundFiles(in: folderURL)
            candidates += scan.downloaded.filter { allowed.contains($0.pathExtension.lowercased()) }
            notDownloaded = scan.notDownloaded.filter { allowed.contains($0.pathExtension.lowercased()) }.count
        }

        for name in libraryFileNames {
            let url = soundsDirectory.appendingPathComponent(name)
            guard allowed.contains(url.pathExtension.lowercased()) else { continue }
            if fm.fileExists(atPath: url.path) {
                candidates.append(url)
            }
        }

        return (candidates, notDownloaded)
    }

    /// Supported sound files in a folder and its subfolders, split into downloaded files and
    /// files that are not downloaded. Hidden files (also the older ".name.icloud" placeholders)
    /// are skipped.
    private func folderSoundFiles(in folderURL: URL) -> (downloaded: [URL], notDownloaded: [URL]) {
        guard let enumerator = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return ([], []) }

        var downloaded: [URL] = []
        var notDownloaded: [URL] = []
        for case let url as URL in enumerator {
            guard Self.alarmKitSupportedExtensions.contains(url.pathExtension.lowercased()) else { continue }
            if url.lastPathComponent.hasPrefix(Self.preparedPrefix) { continue }
            if SoundFolderAccess.isDataless(url) {
                notDownloaded.append(url)
            } else {
                downloaded.append(url)
            }
        }
        return (downloaded, notDownloaded)
    }

    /// Picks one candidate at random, leaving out recent ones, and updates the history.
    private func pickWithHistory(candidates: [URL], historyID: UUID) -> (picked: URL, excludedCount: Int)? {
        guard !candidates.isEmpty else { return nil }

        let history = loadHistory(alarmID: historyID)
        let excludeCount: Int
        if candidates.count <= 1 {
            excludeCount = 0
        } else {
            let ideal = min(history.count, candidates.count / 2)
            excludeCount = min(ideal, candidates.count - 1)
        }
        let excludeSet = Set(history.prefix(excludeCount))

        var filtered = candidates.filter { !excludeSet.contains($0.lastPathComponent) }
        if filtered.isEmpty {
            // The history left nothing; ignore it.
            filtered = candidates
        }

        guard let picked = filtered.randomElement() else { return nil }

        var newHistory = [picked.lastPathComponent]
            + history.filter { $0 != picked.lastPathComponent }
        if newHistory.count > maxHistorySize {
            newHistory = Array(newHistory.prefix(maxHistorySize))
        }
        saveHistory(alarmID: historyID, history: newHistory)

        return (picked, excludeCount)
    }

    // MARK: - Replace the prepared sound without touching the registration

    /// For an alarm that is already registered, overwrites the content of its prepared file
    /// with another sound. The registration is not touched.
    ///
    /// Registering again under a new ID can race with cancel inside AlarmKit (error 0).
    /// Keeping the file name and replacing only the content avoids that; AlarmKit reads the
    /// file again each time the alarm fires.
    ///
    /// Limits:
    ///   - Only alarms that have `prepared-{alarmID}.{ext}`. An imported sound used directly
    ///     must not be overwritten.
    ///   - The extension cannot change (the registered file name must stay), so only
    ///     candidates with the same extension are used.
    ///   - The file is written to a temporary file first and swapped in with replaceItemAt,
    ///     so a firing during the swap never reads a half-written file.
    ///
    /// - Returns: what was swapped in, or nil when not applicable, no candidate, or failed.
    func refreshPreparedSound(
        alarmID: UUID,
        historyKeyID: UUID? = nil,
        useFolder: Bool,
        folderBookmark: Data?,
        libraryFileNames: Set<String>
    ) async -> PreparedSound? {
        // Remove leftovers of an interrupted swap (a FLAC can be tens of MB).
        sweepTemporaryFiles()

        guard let current = currentPreparedFile(alarmID: alarmID) else {
            return nil
        }
        let ext = current.pathExtension.lowercased()
        let historyID = historyKeyID ?? alarmID

        return withSourceFolder(useFolder: useFolder, folderBookmark: folderBookmark, alarmID: alarmID) { folderURL in
            let candidates = gatherCandidates(
                folderURL: folderURL,
                libraryFileNames: libraryFileNames,
                allowedExtensions: [ext]
            ).urls
            // With one candidate or none, the sound would not change.
            guard candidates.count > 1 else { return nil }

            guard let draw = pickWithHistory(candidates: candidates, historyID: historyID) else {
                return nil
            }
            if draw.picked.standardizedFileURL == current.standardizedFileURL {
                return nil
            }

            let tmpURL = soundsDirectory
                .appendingPathComponent("\(Self.temporaryPrefix)\(UUID().uuidString).\(ext)")
            do {
                try? fm.removeItem(at: tmpURL)
                try fm.copyItem(at: draw.picked, to: tmpURL)
                _ = try fm.replaceItemAt(current, withItemAt: tmpURL)
            } catch {
                EventLog.log(.sound, level: .error, alarmID: alarmID,
                             message: "Could not replace the prepared sound: \(error.localizedDescription)")
                try? fm.removeItem(at: tmpURL)
                return nil
            }

            let sourceName = entry(byFileName: draw.picked.lastPathComponent)?.displayName
                ?? draw.picked.lastPathComponent
            return PreparedSound(
                alarmKitName: current.lastPathComponent,
                sourceName: sourceName,
                candidateCount: candidates.count,
                excludedCount: draw.excludedCount,
                deliveredExtension: ext
            )
        }
    }

    /// Size and modification time of the current prepared file, for the diagnostics screen.
    ///
    /// The file name is fixed (`prepared-{alarmID}.{ext}`), so the song name is not known;
    /// a change in size or time shows that the sound was replaced.
    func currentPreparedSoundDescription(alarmID: UUID) -> String? {
        guard let url = currentPreparedFile(alarmID: alarmID) else { return nil }
        let attrs = try? fm.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        let modified = attrs?[.modificationDate] as? Date

        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        guard let modified else { return sizeText }

        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "H:mm:ss"
        return "\(sizeText), updated \(f.string(from: modified))"
    }

    /// Removes `.tmp-*` files left by an interrupted swap.
    private func sweepTemporaryFiles() {
        guard let contents = try? fm.contentsOfDirectory(atPath: soundsDirectory.path) else {
            return
        }
        for name in contents where name.hasPrefix(Self.temporaryPrefix) {
            try? fm.removeItem(at: soundsDirectory.appendingPathComponent(name))
        }
    }

    /// The prepared file of an alarm (any extension), or nil.
    private func currentPreparedFile(alarmID: UUID) -> URL? {
        let prefix = "\(Self.preparedPrefix)\(alarmID.uuidString)."
        guard let contents = try? fm.contentsOfDirectory(atPath: soundsDirectory.path),
              let name = contents.first(where: { $0.hasPrefix(prefix) }) else {
            return nil
        }
        return soundsDirectory.appendingPathComponent(name)
    }

    /// Removes the prepared file and the draw history of an alarm (called by AlarmService.cancel).
    func cleanupPreparedSound(alarmID: UUID) {
        removePreparedFiles(alarmID: alarmID)
        clearHistory(alarmID: alarmID)
    }

    /// Removes only the prepared file (the history stays).
    private func removePreparedFiles(alarmID: UUID) {
        let prefix = "\(Self.preparedPrefix)\(alarmID.uuidString)."
        if let contents = try? fm.contentsOfDirectory(atPath: soundsDirectory.path) {
            for name in contents where name.hasPrefix(prefix) {
                try? fm.removeItem(at: soundsDirectory.appendingPathComponent(name))
            }
        }
    }

    // MARK: - Draw history

    /// Recently drawn file names (lastPathComponent), newest first.
    /// Files with the same name in different subfolders count as one; good enough in practice.
    func loadHistory(alarmID: UUID) -> [String] {
        defaults.stringArray(forKey: historyKey(alarmID: alarmID)) ?? []
    }

    private func saveHistory(alarmID: UUID, history: [String]) {
        defaults.set(history, forKey: historyKey(alarmID: alarmID))
    }

    func clearHistory(alarmID: UUID) {
        defaults.removeObject(forKey: historyKey(alarmID: alarmID))
    }

    /// Moves the draw history to a new ID (an edited alarm gets a new ID).
    func migrateHistory(from oldID: UUID, to newID: UUID) {
        guard oldID != newID else { return }
        let history = loadHistory(alarmID: oldID)
        guard !history.isEmpty else {
            clearHistory(alarmID: oldID)
            return
        }
        saveHistory(alarmID: newID, history: history)
        clearHistory(alarmID: oldID)
    }

    private func historyKey(alarmID: UUID) -> String {
        "\(historyKeyPrefix)\(alarmID.uuidString)"
    }

    // MARK: - Import from a file

    /// Imports a file picked in the Files picker.
    ///
    /// - Parameter sourceURL: security-scoped URL. The caller must call
    ///   `startAccessingSecurityScopedResource()` first.
    /// - Returns: the new entry, or nil on failure.
    @discardableResult
    func importSound(from sourceURL: URL) -> SoundEntry? {
        let ext = sourceURL.pathExtension.lowercased()
        guard Self.alarmKitSupportedExtensions.contains(ext) else {
            EventLog.log(.sound, level: .warning, message: "Import skipped: unsupported extension .\(ext)")
            return nil
        }

        let uuid = UUID()
        let destName = "\(uuid.uuidString).\(ext)"
        let destURL = soundsDirectory.appendingPathComponent(destName)

        let originalName = sourceURL.deletingPathExtension().lastPathComponent
        let displayName = originalName.isEmpty ? uuid.uuidString : originalName

        do {
            if fm.fileExists(atPath: destURL.path) {
                try fm.removeItem(at: destURL)
            }
            try fm.copyItem(at: sourceURL, to: destURL)
        } catch {
            EventLog.log(.sound, level: .error, message: "Import failed for \(sourceURL.lastPathComponent): \(error.localizedDescription)")
            return nil
        }

        let entry = SoundEntry(id: uuid, fileName: destName, displayName: displayName)
        var all = entries()
        all.append(entry)
        saveEntries(all)
        return entry
    }

    /// Deletes an imported sound (file and entry).
    func delete(_ entry: SoundEntry) {
        try? fm.removeItem(at: soundsDirectory.appendingPathComponent(entry.fileName))
        saveEntries(entries().filter { $0.id != entry.id })
    }

    // MARK: - Diagnostics

    /// Whether a file with this name exists in Library/Sounds.
    func soundFileExists(named name: String) -> Bool {
        guard !name.isEmpty else { return false }
        return fm.fileExists(atPath: soundsDirectory.appendingPathComponent(name).path)
    }

    /// Number of candidates for a random draw (no draw is made).
    /// 0 means the alarm falls back to the default sound.
    func candidateCount(useFolder: Bool, folderBookmark: Data?, libraryFileNames: Set<String>) -> Int {
        withSourceFolder(useFolder: useFolder, folderBookmark: folderBookmark, alarmID: nil) { folderURL in
            gatherCandidates(folderURL: folderURL, libraryFileNames: libraryFileNames, allowedExtensions: nil).urls.count
        }
    }

    /// Sound files in the picked folder: how many are downloaded and how many are not.
    /// nil when the folder cannot be opened. Nothing is downloaded.
    func folderDownloadState(folderBookmark: Data) -> (downloaded: Int, notDownloaded: Int)? {
        SoundFolderAccess.withFolder(folderBookmark) { folderURL in
            let scan = folderSoundFiles(in: folderURL)
            return (scan.downloaded.count, scan.notDownloaded.count)
        }
    }

    // MARK: - Persistence

    private func saveEntries(_ entries: [SoundEntry]) {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: metadataKey)
        }
    }
}
