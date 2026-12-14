//
//  MusicPickerBridge.swift
//  AlarmClock
//
//  Bridge that shows MPMediaPickerController (the music library picker) from SwiftUI.
//  Used by SoundPickerView to add one song as an alarm sound;
//  multiple selection is off (allowsPickingMultipleItems = false).
//
//  The picked song is exported by SoundLibraryService.importFromMediaItem(_:)
//  to Library/Sounds/{UUID}.m4a with AVAssetExportSession.
//  Apple Music subscription songs fail because of DRM (assetURL == nil).
//

import SwiftUI
import MediaPlayer

/// Music library picker for SwiftUI. Picks one song and returns it through `onPick`.
struct MusicPickerBridge: UIViewControllerRepresentable {
    /// Called with the picked song; not called on cancel.
    var onPick: (MPMediaItem) -> Void

    func makeUIViewController(context: Context) -> MPMediaPickerController {
        let picker = MPMediaPickerController(mediaTypes: .music)
        picker.allowsPickingMultipleItems = false
        picker.showsCloudItems = true   // also list songs from iCloud Music Library
        picker.prompt = "Choose a song for the alarm"
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: MPMediaPickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, MPMediaPickerControllerDelegate {
        let onPick: (MPMediaItem) -> Void

        init(onPick: @escaping (MPMediaItem) -> Void) {
            self.onPick = onPick
        }

        func mediaPicker(_ mediaPicker: MPMediaPickerController,
                         didPickMediaItems mediaItemCollection: MPMediaItemCollection) {
            mediaPicker.dismiss(animated: true) { [weak self] in
                if let first = mediaItemCollection.items.first {
                    self?.onPick(first)
                }
            }
        }

        func mediaPickerDidCancel(_ mediaPicker: MPMediaPickerController) {
            mediaPicker.dismiss(animated: true)
        }
    }
}
