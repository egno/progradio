import AppKit
import MediaPlayer

/// Publishes the current track to Control Center's Now Playing module and the media keys.
@MainActor
final class SystemNowPlaying {
    private let player: RadioPlayer

    init(player: RadioPlayer) {
        self.player = player
        registerCommands()
        player.onChange = { [weak self] in self?.update() }
        update()
    }

    private func registerCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            self?.player.play()
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            self?.player.stop()
            return .success
        }
        center.stopCommand.addTarget { [weak self] _ in
            self?.player.stop()
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.player.toggle()
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            self?.player.step(1)
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            self?.player.step(-1)
            return .success
        }
        // The song's progress is shown, but a live stream can't seek.
        center.changePlaybackPositionCommand.isEnabled = false
    }

    private func update() {
        let center = MPNowPlayingInfoCenter.default()
        guard player.isActive else {
            center.playbackState = .stopped
            center.nowPlayingInfo = nil
            return
        }
        let track = player.current?.track
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track?.title ?? player.channel.name,
            MPMediaItemPropertyArtist: track?.artist ?? "Prog Radio",
            MPMediaItemPropertyAlbumTitle: "Prog Radio · \(player.channel.name)",
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyPlaybackRate: player.state == .playing ? 1.0 : 0.0,
        ]
        // With the song's start and length known, Control Center shows how far in it is (and keeps the bar moving
        // itself from the playback rate); without them it's just a live stream.
        if let current = player.current, let elapsed = current.elapsed(at: .now), let duration = current.duration {
            info[MPMediaItemPropertyPlaybackDuration] = duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
            info[MPNowPlayingInfoPropertyIsLiveStream] = false
        } else {
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
        }
        if let image = player.currentArtwork {
            info[MPMediaItemPropertyArtwork] = Self.artwork(image)
        }
        center.nowPlayingInfo = info
        center.playbackState = player.state == .playing ? .playing : .paused
    }

    /// MediaPlayer calls the request handler on its own queue, so it must not inherit main-actor isolation.
    nonisolated private static func artwork(_ image: NSImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
