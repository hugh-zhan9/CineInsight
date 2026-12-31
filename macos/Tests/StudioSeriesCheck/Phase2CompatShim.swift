import AppKit
import AVKit
import SwiftUI

// Test-only compatibility shim compiled ONLY with StudioPhase2Check so
// StudioPhase2Check/main.swift remains untouched while testing StudioSeriesEditorView.

struct PlayerLaunchRequest: Equatable {
    let id = UUID()
}

extension AppState {
    var videoEditEventToken: Int { 0 }
    var lastVideoEditEvent: VideoEditStateEvent? { nil }
    var videoEditReconnectToken: Int { 0 }
    var activePlayer: PlayerLaunchRequest? { nil }
    func refreshVideoEditStatusCount() async {}
}

struct MPVPlaybackSnapshot {
    var position: Double = 0
    var duration: Double = 0
    var paused: Bool = true
    var eofReached: Bool = false
    var errorMessage: String = ""
}

enum MPVNativePlayerView {
    static func resolveLibraryPath() -> String? { nil }
}

@MainActor
final class MPVPlayerHandle {
    var onLoadError: ((String) -> Void)?
    func load(target: String, start: Double, startPaused: Bool = false) {}
    func play() {}
    func pause() {}
    func seekAbsoluteExact(_ seconds: Double) {}
    func snapshot() -> MPVPlaybackSnapshot? { nil }
    func shutdown() {}
}

struct MPVPlayerRepresentable: NSViewRepresentable {
    let libraryPath: String
    let handle: MPVPlayerHandle
    var onInitFailed: (String) -> Void
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct AVKitFallbackPlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
