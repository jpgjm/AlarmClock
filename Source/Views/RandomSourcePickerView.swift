//
//  RandomSourcePickerView.swift
//  AlarmClock
//
//  Chooses what a random alarm draws from:
//    - a folder the user picks in the Files picker (searched recursively), on or off
//    - imported sounds, one checkbox each
//
//  The folder is kept as a security-scoped bookmark (SoundFolderAccess). Right after a folder
//  is picked, its iCloud Drive files are requested for download; drawing skips sound files that
//  are not downloaded instead of downloading them.
//

import SwiftUI
import UniformTypeIdentifiers

struct RandomSourcePickerView: View {
    @Binding var useFolder: Bool
    @Binding var folderBookmark: Data?
    @Binding var folderName: String?
    @Binding var libraryFileNames: Set<String>

    @Environment(\.dismiss) private var dismiss
    @State private var entries: [SoundEntry] = []
    @State private var showFolderImporter = false
    @State private var folderError: String?
    /// Downloaded / not downloaded sound files in the picked folder.
    @State private var folderState: (downloaded: Int, notDownloaded: Int)?
    /// Result of the download request made after the last pick.
    @State private var downloadNote: String?

    private let library = SoundLibraryService.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Draw from a folder", isOn: $useFolder)
                    if useFolder {
                        Button {
                            showFolderImporter = true
                        } label: {
                            HStack {
                                Image(systemName: "folder")
                                Text(folderBookmark == nil ? "Choose a folder" : (folderName ?? "Folder"))
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        if let folderState, folderBookmark != nil {
                            HStack {
                                Text(stateText(folderState))
                                    .font(.caption)
                                    .foregroundStyle(folderState.downloaded == 0 ? .orange : .secondary)
                                Spacer()
                                Button("Refresh") { countFolderSounds() }
                                    .font(.caption)
                                    .buttonStyle(.borderless)
                            }
                        }
                        if let downloadNote {
                            Text(downloadNote)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Folder")
                } footer: {
                    if useFolder {
                        Text("Every supported file in the folder and its subfolders is a candidate (WAV, AIFF or CAF recommended; MP3, M4A, AAC and FLAC also work). Files in iCloud Drive are downloaded when you pick the folder. Files that are not on the device when a sound is drawn are skipped, so the alarm doesn't wait for a download. If files are removed from the device later, pick the folder again, or choose Keep Downloaded for the folder in the Files app.")
                            .font(.caption)
                    }
                }

                Section {
                    if entries.isEmpty {
                        Text("No imported sounds yet. You can add them on the sound screen of the One sound option.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        HStack {
                            Button("Select all") {
                                libraryFileNames = Set(entries.map { $0.fileName })
                            }
                            Spacer()
                            Button("Deselect all") {
                                libraryFileNames.removeAll()
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.footnote)

                        ForEach(entries) { entry in
                            Toggle(isOn: bindingFor(entry)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.displayName)
                                        .lineLimit(1)
                                    Text(entry.fileName)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Imported sounds (\(libraryFileNames.count) of \(entries.count))")
                } footer: {
                    Text("Sound files and music library songs you imported can be added to the draw one by one.")
                        .font(.caption)
                }

                Section {
                    HStack {
                        Image(systemName: summaryIsEmpty ? "exclamationmark.triangle" : "info.circle")
                            .foregroundStyle(summaryIsEmpty ? .orange : .secondary)
                        Text(summaryLine)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Draw from")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                entries = library.entries()
                countFolderSounds()
            }
            .fileImporter(
                isPresented: $showFolderImporter,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                handleFolderPick(result)
            }
            .alert("Couldn't use this folder",
                   isPresented: Binding(get: { folderError != nil },
                                        set: { if !$0 { folderError = nil } }),
                   presenting: folderError) { _ in
                Button("OK", role: .cancel) { folderError = nil }
            } message: { msg in
                Text(msg)
            }
        }
    }

    private var summaryIsEmpty: Bool {
        let folderReady = useFolder && folderBookmark != nil
        return !folderReady && libraryFileNames.isEmpty
    }

    private var summaryLine: String {
        if summaryIsEmpty {
            return "Nothing to draw from yet. Choose a folder or at least one sound; until then the alarm plays the default sound."
        }
        let text = RandomSourceSummary.text(
            useFolder: useFolder,
            folderName: folderName,
            hasFolder: folderBookmark != nil,
            soundCount: libraryFileNames.count
        )
        return "Draws from: \(text)"
    }

    private func handleFolderPick(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let selection = try SoundFolderAccess.makeSelection(from: url)
                folderBookmark = selection.bookmark
                folderName = selection.name
                EventLog.log(.sound, message: "Picked the music folder \(selection.name)")
                requestDownloads(selection.bookmark)
            } catch {
                EventLog.log(.sound, level: .error, message: "Could not keep access to \(url.lastPathComponent): \(error.localizedDescription)")
                folderError = error.localizedDescription
            }
        case .failure(let error):
            folderError = error.localizedDescription
        }
    }

    /// Requests the download of the folder's iCloud Drive files, off the main thread
    /// (listing a folder that is not downloaded waits for iCloud Drive).
    private func requestDownloads(_ bookmark: Data) {
        downloadNote = "Requesting downloads…"
        Task.detached {
            let request = SoundFolderAccess.withFolder(bookmark) { SoundFolderAccess.requestDownloads(in: $0) }
            await MainActor.run {
                if let request {
                    EventLog.log(.sound, level: request.failed > 0 ? .warning : .info,
                                 message: "Download requested for \(request.requested) of \(request.soundFiles) sound file(s), \(request.failed) failed")
                    downloadNote = request.requested == 0
                        ? "No files in iCloud Drive; nothing to download."
                        : "Download requested for \(request.requested) file(s) from iCloud Drive. Tap Refresh to see the progress."
                } else {
                    downloadNote = nil
                }
                countFolderSounds()
            }
        }
    }

    /// Counts the downloaded and not downloaded sounds in the picked folder.
    private func countFolderSounds() {
        guard let folderBookmark else {
            folderState = nil
            return
        }
        folderState = library.folderDownloadState(folderBookmark: folderBookmark)
    }

    private func stateText(_ state: (downloaded: Int, notDownloaded: Int)) -> String {
        let total = state.downloaded + state.notDownloaded
        let sounds = total == 1 ? "1 sound" : "\(total) sounds"
        return state.notDownloaded == 0
            ? "\(sounds) in this folder, all on this device"
            : "\(sounds) in this folder, \(state.notDownloaded) not downloaded yet (skipped when drawing)"
    }

    private func bindingFor(_ entry: SoundEntry) -> Binding<Bool> {
        Binding(
            get: { libraryFileNames.contains(entry.fileName) },
            set: { on in
                if on {
                    libraryFileNames.insert(entry.fileName)
                } else {
                    libraryFileNames.remove(entry.fileName)
                }
            }
        )
    }
}
