//
//  SoundFolderAccess.swift
//  AlarmClock
//
//  Access to the music folder the user picked in the Files picker.
//
//  The picker returns a security-scoped URL that is valid only for this session.
//  The app keeps a bookmark (bookmarkData()) in the AlarmItem and resolves it whenever it
//  draws a sound, including from the stop / snooze intents that run without the UI.
//  On iOS, bookmarkData() without options embeds a sandbox extension, and resolving it
//  starts access implicitly; startAccessing / stopAccessing are still paired here so the
//  reference count stays balanced.
//
//  iCloud Drive files that are not downloaded are dataless. Reading or copying one makes the
//  kernel wait until it is downloaded: RunningBoard launches every app with
//  MaterializeDatalessFiles = true, and the kernel has no time limit for the wait (see
//  docs/api/systemBehavior.md). An app intent could run out of time while it waits.
//
//  Policy: sound files are downloaded when the folder is picked, never while drawing.
//    - requestDownloads(in:) asks iCloud Drive to download every sound file of the folder
//      right after it is picked (startDownloadingUbiquitousItem, which returns at once).
//    - isDataless(_:) checks the SF_DATALESS flag with lstat, and the draw skips such files.
//      A file removed from the device later (Remove Download in the Files app) is skipped
//      until it is downloaded again (pick the folder again, or Keep Downloaded in the Files
//      app; apps cannot set Keep Downloaded).
//    - Listing the folder itself may still wait for iCloud Drive if the folder's own listing
//      is not on the device (not tested).
//

import Foundation
#if canImport(Darwin)
import Darwin
#endif

enum SoundFolderAccess {

    /// The bookmark and display name of a picked folder.
    struct Selection {
        let bookmark: Data
        let name: String
    }

    enum AccessError: LocalizedError {
        case noAccess

        var errorDescription: String? {
            switch self {
            case .noAccess:
                return "The app was not given access to this folder."
            }
        }
    }

    /// Makes a bookmark for a folder URL returned by the Files picker.
    static func makeSelection(from pickedURL: URL) throws -> Selection {
        let didStart = pickedURL.startAccessingSecurityScopedResource()
        defer { if didStart { pickedURL.stopAccessingSecurityScopedResource() } }
        guard didStart else { throw AccessError.noAccess }

        let bookmark = try pickedURL.bookmarkData()
        return Selection(bookmark: bookmark, name: pickedURL.lastPathComponent)
    }

    /// Resolves the bookmark, runs `body` with the folder URL while access is open, then closes it.
    /// Returns nil when the bookmark cannot be resolved or opened (the reason is logged).
    static func withFolder<T>(_ bookmark: Data, alarmID: UUID? = nil, _ body: (URL) throws -> T) rethrows -> T? {
        var isStale = false
        let url: URL
        do {
            url = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
        } catch {
            EventLog.log(.sound, level: .error, alarmID: alarmID,
                         message: "Could not resolve the music folder bookmark: \(error.localizedDescription)")
            return nil
        }
        if isStale {
            // Still usable this time. Picking the folder again in the alarm refreshes it.
            EventLog.log(.sound, level: .warning, alarmID: alarmID,
                         message: "The music folder bookmark is stale (\(url.lastPathComponent)); pick the folder again if it stops working")
        }

        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }
        if !didStart {
            EventLog.log(.sound, level: .warning, alarmID: alarmID,
                         message: "startAccessingSecurityScopedResource returned false for \(url.lastPathComponent); trying anyway")
        }
        return try body(url)
    }

    // MARK: - Download at pick time

    /// What requestDownloads(in:) did.
    struct DownloadRequest {
        /// Supported sound files found (downloaded or not).
        var soundFiles = 0
        /// Files that are in iCloud Drive (a download was requested for each).
        var requested = 0
        /// Requests that failed (logged one by one).
        var failed = 0
    }

    /// Asks iCloud Drive to download every supported sound file under `folderURL`.
    ///
    /// startDownloadingUbiquitousItem(at:) starts the download and returns without waiting;
    /// for a file that is already downloaded it only syncs with the cloud version.
    /// Files outside iCloud Drive (On My iPhone / iPad) are counted and left alone.
    /// The caller must have opened access to the folder (withFolder).
    /// Runs on the calling thread; call it off the main thread (listing a folder whose own
    /// listing is not downloaded waits for iCloud Drive).
    static func requestDownloads(in folderURL: URL) -> DownloadRequest {
        var result = DownloadRequest()
        let fm = FileManager.default
        // Hidden files are included to find the older ".name.icloud" placeholders.
        guard let enumerator = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isUbiquitousItemKey, .isRegularFileKey],
            options: []
        ) else { return result }

        for case let url as URL in enumerator {
            var target = url
            let name = url.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                // Older layout: ".song.mp3.icloud" stands for "song.mp3".
                let realName = String(name.dropFirst().dropLast(".icloud".count))
                target = url.deletingLastPathComponent().appendingPathComponent(realName)
            } else if name.hasPrefix(".") {
                continue
            }
            guard SoundLibraryService.alarmKitSupportedExtensions.contains(target.pathExtension.lowercased()) else { continue }
            result.soundFiles += 1

            let isUbiquitous = (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) ?? false
            guard isUbiquitous || target != url else { continue }
            do {
                try fm.startDownloadingUbiquitousItem(at: target)
                result.requested += 1
            } catch {
                result.failed += 1
                EventLog.log(.sound, level: .warning,
                             message: "Could not request the download of \(target.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return result
    }

    // MARK: - Dataless check (no download)

    /// Whether the file is dataless (its content is not on the device).
    ///
    /// Reads the SF_DATALESS flag (0x40000000, xnu bsd/sys/stat.h) with lstat. That lstat does
    /// not download the file is inferred from the xnu source (downloads start from
    /// vfs_materialize_item, called by the file system on content access); not tested on a
    /// device. Other platforms (the Linux tests) always return false.
    static func isDataless(_ url: URL) -> Bool {
        #if canImport(Darwin)
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return (info.st_flags & 0x4000_0000) != 0
        #else
        return false
        #endif
    }
}
