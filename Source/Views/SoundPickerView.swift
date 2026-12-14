//
//  SoundPickerView.swift
//  AlarmClock
//
//  Chooses the sound of a "One sound" alarm:
//    - Default (the system alarm sound)
//    - imported sounds (SoundLibraryService)
//    - Add a sound file… (Files picker) / Add from music library…
//
//  The result goes to `selection` (nil = default, otherwise a file name such as "UUID.wav").
//

import SwiftUI
import UniformTypeIdentifiers
import AVFoundation
import MediaPlayer

struct SoundPickerView: View {
    /// Selected file name; nil = default. Bound to AlarmItem.customSoundName.
    @Binding var selection: String?

    @Environment(\.dismiss) private var dismiss

    @State private var entries: [SoundEntry] = []
    @State private var showingImporter: Bool = false
    @State private var showingMusicPicker: Bool = false
    @State private var isImportingFromMusic: Bool = false
    @State private var importErrorMessage: String?
    @State private var previewPlayer: AVAudioPlayer?

    private let library = SoundLibraryService.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    rowView(
                        title: "Default",
                        subtitle: nil,
                        isSelected: selection == nil,
                        canPreview: false,
                        onSelect: { selection = nil },
                        onPreview: nil
                    )

                    ForEach(entries) { entry in
                        rowView(
                            title: entry.displayName,
                            subtitle: entry.fileName,
                            isSelected: selection == entry.fileName,
                            canPreview: true,
                            onSelect: { selection = entry.fileName },
                            onPreview: { previewSound(entry: entry) }
                        )
                    }
                    .onDelete(perform: deleteEntries)
                } header: {
                    Text("Sounds")
                }

                Section {
                    Button {
                        showingImporter = true
                    } label: {
                        Label("Add a sound file…", systemImage: "plus.circle")
                    }

                    Button {
                        Task { await presentMusicPicker() }
                    } label: {
                        HStack {
                            Label("Add from music library…", systemImage: "music.note.list")
                            Spacer()
                            if isImportingFromMusic {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isImportingFromMusic)
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Files: WAV, AIFF, CAF (recommended), MP3, M4A, AAC, FLAC.")
                        Text("Music library: the song is exported to M4A. **Apple Music subscription songs can't be used because of DRM.** Choose songs synced from a computer or bought without DRM.")
                        Text("MP3 and M4A may not ring on iOS 26.0 (a known bug, better from 26.1).")
                            .foregroundStyle(.tertiary)
                    }
                    .font(.caption2)
                }
            }
            .navigationTitle("Sounds")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        stopPreview()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Close")
                }
            }
            .onAppear { reload() }
            .onDisappear { stopPreview() }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [
                    .audio, .wav, .aiff, .mp3, .mpeg4Audio,
                    UTType(filenameExtension: "caf") ?? .audio,
                    UTType(filenameExtension: "flac") ?? .audio
                ],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result: result)
            }
            .sheet(isPresented: $showingMusicPicker) {
                MusicPickerBridge { mediaItem in
                    handleMusicPick(mediaItem: mediaItem)
                }
                .ignoresSafeArea()
            }
            .alert("Couldn't add the sound",
                   isPresented: Binding(get: { importErrorMessage != nil },
                                        set: { if !$0 { importErrorMessage = nil } }),
                   presenting: importErrorMessage) { _ in
                Button("OK", role: .cancel) { importErrorMessage = nil }
            } message: { msg in
                Text(msg)
            }
        }
    }

    // MARK: - Row

    @ViewBuilder
    private func rowView(
        title: String,
        subtitle: String?,
        isSelected: Bool,
        canPreview: Bool,
        onSelect: @escaping () -> Void,
        onPreview: (() -> Void)?
    ) -> some View {
        HStack {
            Button {
                onSelect()
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isSelected {
                Image(systemName: "checkmark")
                    .foregroundStyle(Color.accentColor)
            }
            if canPreview, let onPreview {
                Button {
                    onPreview()
                } label: {
                    Image(systemName: "play.circle")
                        .foregroundStyle(Color.accentColor)
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Preview")
            }
        }
    }

    // MARK: - Actions

    private func reload() {
        entries = library.entries()
    }

    private func deleteEntries(at offsets: IndexSet) {
        for i in offsets {
            let entry = entries[i]
            // Deleting the selected sound clears the selection.
            if selection == entry.fileName {
                selection = nil
            }
            library.delete(entry)
        }
        reload()
    }

    private func handleImport(result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let sourceURL = urls.first else { return }

            // A plain copy without conversion, so it is synchronous.
            let didStart = sourceURL.startAccessingSecurityScopedResource()
            defer { if didStart { sourceURL.stopAccessingSecurityScopedResource() } }

            if let entry = library.importSound(from: sourceURL) {
                reload()
                selection = entry.fileName
            } else {
                importErrorMessage = "This file couldn't be imported. Supported formats: WAV, AIFF, CAF, MP3, M4A, AAC, FLAC."
            }

        case .failure(let error):
            importErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Music Library Import

    /// Checks the music library permission before opening the picker:
    /// asks when not determined, explains when denied.
    @MainActor
    private func presentMusicPicker() async {
        let status = MPMediaLibrary.authorizationStatus()
        switch status {
        case .authorized:
            showingMusicPicker = true
        case .notDetermined:
            let newStatus = await withCheckedContinuation { (cont: CheckedContinuation<MPMediaLibraryAuthorizationStatus, Never>) in
                MPMediaLibrary.requestAuthorization { s in cont.resume(returning: s) }
            }
            if newStatus == .authorized {
                showingMusicPicker = true
            } else {
                importErrorMessage = "Access to the music library was not allowed. Allow it in Settings > Alarm Clock > Media & Apple Music."
            }
        case .denied, .restricted:
            importErrorMessage = "Access to the music library is denied. Allow it in Settings > Alarm Clock > Media & Apple Music."
        @unknown default:
            importErrorMessage = "The music library permission state is unknown."
        }
    }

    /// Called when a song is picked in MusicPickerBridge.
    /// Exports it to Library/Sounds/{UUID}.m4a with AVAssetExportSession.
    private func handleMusicPick(mediaItem: MPMediaItem) {
        isImportingFromMusic = true
        Task {
            defer {
                Task { @MainActor in isImportingFromMusic = false }
            }
            do {
                let entry = try await library.importFromMediaItem(mediaItem)
                await MainActor.run {
                    reload()
                    selection = entry.fileName
                }
            } catch {
                await MainActor.run {
                    importErrorMessage = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Preview playback

    private func previewSound(entry: SoundEntry) {
        stopPreview()
        let url = library.fileURL(for: entry)
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.prepareToPlay()
            p.play()
            previewPlayer = p
        } catch {
            EventLog.log(.sound, level: .warning, message: "Preview failed for \(entry.displayName): \(error.localizedDescription)")
        }
    }

    private func stopPreview() {
        previewPlayer?.stop()
        previewPlayer = nil
    }
}
