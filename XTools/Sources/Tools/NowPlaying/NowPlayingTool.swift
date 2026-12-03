import SwiftUI

/// The Now Playing tool: shows which apps are currently playing audio to an
/// output device (the audio-output locks `coreaudiod` holds per client), and
/// lets you quit one to stop it.
///
/// Self-contained in `Sources/Tools/NowPlaying/`. Read-only scanner + on-demand
/// actions, so no app-lifetime background work (no `activate()`).
final class NowPlayingTool: XToolModule {

    static let info = ToolInfo(id: "now-playing", titleKey: "tool.nowplaying.title", symbol: "waveform", color: .pink, group: .liveActivity)

    private lazy var store = NowPlayingStore()

    func makeRootView() -> AnyView { AnyView(NowPlayingView(store: store)) }
}
