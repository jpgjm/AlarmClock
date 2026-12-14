//
//  ShareSheet.swift
//  AlarmClock
//
//  Shows UIActivityViewController (the share sheet) from SwiftUI.
//
//  Why not ShareLink: on iPad, ShareLink opens a popover anchored to the button. Near the
//  screen edge the popover runs off the screen and hides AirDrop and the app icons, and
//  SwiftUI offers no way to move it. UIActivityViewController inside a `.sheet` is shown in
//  the middle of the screen on iPad as well.
//
//  Usage:
//    .sheet(item: $shareItem) { item in
//        ShareSheet(items: [item.url])
//    }
//

import SwiftUI
import UIKit

/// Wrapper that makes a URL usable with `.sheet(item:)` (URL is not Identifiable).
struct ShareTarget: Identifiable {
    let id = UUID()
    let url: URL
}

struct ShareSheet: UIViewControllerRepresentable {
    /// What to share (file URLs, text, …).
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        // Inside a sheet, it fills the sheet on iPad instead of opening a popover.
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
