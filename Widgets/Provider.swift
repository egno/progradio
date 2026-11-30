import AppKit
import WidgetKit

struct ChannelSnapshot: Sendable {
    let channel: Channel
    let nowPlaying: NowPlaying?
    let artwork: Data?
    /// Nothing is playing, so nothing was fetched: the widget shows just the channel.
    var isIdle = false

    var image: NSImage? { artwork.flatMap(NSImage.init(data:)) }

    static func placeholder(_ channel: Channel) -> ChannelSnapshot {
        ChannelSnapshot(
            channel: channel,
            nowPlaying: NowPlaying(
                channel: channel, isOnline: true,
                track: Track(artist: "Prog Radio", title: "Now Playing"),
                startedAt: nil, artworkURL: nil, history: []),
            artwork: nil)
    }

    static func idle(_ channel: Channel) -> ChannelSnapshot {
        ChannelSnapshot(channel: channel, nowPlaying: nil, artwork: nil, isIdle: true)
    }

    static func load(_ channel: Channel, service: any NowPlayingService) async -> ChannelSnapshot {
        let info = try? await service.nowPlaying(channel)
        var artwork: Data?
        if let url = info?.artworkURL {
            artwork = try? await URLSession.shared.data(from: url).0
        }
        return ChannelSnapshot(channel: channel, nowPlaying: info, artwork: artwork)
    }
}

/// Widgets can't follow the stream live; WidgetKit budgets refreshes, and the app reloads
/// timelines on every track change while it plays.
private let refreshInterval: TimeInterval = 5 * 60

/// While something plays, refresh every few minutes; while stopped, never: the app reloads the widgets
/// when playback starts.
func refreshPolicy(listening: Bool) -> TimelineReloadPolicy {
    listening ? .after(.now.addingTimeInterval(refreshInterval)) : .never
}

struct ChannelEntry: TimelineEntry {
    let date: Date
    let snapshot: ChannelSnapshot
}

struct ChannelProvider: AppIntentTimelineProvider {
    let service: any NowPlayingService = RadioCoService()

    func placeholder(in context: Context) -> ChannelEntry {
        ChannelEntry(date: .now, snapshot: .placeholder(.crimsonHall))
    }

    func snapshot(for configuration: SelectChannelIntent, in context: Context) async -> ChannelEntry {
        let channel = configuration.channel.channel
        if context.isPreview { return ChannelEntry(date: .now, snapshot: .placeholder(channel)) }
        guard Listening.channel != nil else { return ChannelEntry(date: .now, snapshot: .idle(channel)) }
        return ChannelEntry(date: .now, snapshot: await .load(channel, service: service))
    }

    func timeline(for configuration: SelectChannelIntent, in context: Context) async -> Timeline<ChannelEntry> {
        let channel = configuration.channel.channel
        let listening = Listening.channel != nil
        let snapshot = listening ? await ChannelSnapshot.load(channel, service: service) : .idle(channel)
        return Timeline(entries: [ChannelEntry(date: .now, snapshot: snapshot)], policy: refreshPolicy(listening: listening))
    }
}

struct AllChannelsEntry: TimelineEntry {
    let date: Date
    let snapshots: [ChannelSnapshot]
}

struct AllChannelsProvider: TimelineProvider {
    let service: any NowPlayingService = RadioCoService()

    func placeholder(in context: Context) -> AllChannelsEntry {
        AllChannelsEntry(date: .now, snapshots: Channel.allCases.map(ChannelSnapshot.placeholder))
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (AllChannelsEntry) -> Void) {
        if context.isPreview { return completion(placeholder(in: context)) }
        Task { completion(await load()) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<AllChannelsEntry>) -> Void) {
        Task {
            let listening = Listening.channel != nil
            completion(Timeline(entries: [await load()], policy: refreshPolicy(listening: listening)))
        }
    }

    private func load() async -> AllChannelsEntry {
        guard Listening.channel != nil else {
            return AllChannelsEntry(date: .now, snapshots: Channel.allCases.map(ChannelSnapshot.idle))
        }
        var snapshots: [ChannelSnapshot] = []
        for channel in Channel.allCases {
            snapshots.append(await .load(channel, service: service))
        }
        return AllChannelsEntry(date: .now, snapshots: snapshots)
    }
}
