import Foundation

struct Track: Equatable, Sendable {
    let artist: String
    let title: String

    /// radio.co titles look like "Artist - Song"; a band name may itself contain " - " rarely,
    /// so only the first separator splits.
    init(radioTitle: String) {
        let parts = radioTitle.components(separatedBy: " - ")
        if parts.count >= 2 {
            artist = parts[0].trimmingCharacters(in: .whitespaces)
            title = parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces)
        } else {
            artist = ""
            title = radioTitle.trimmingCharacters(in: .whitespaces)
        }
    }

    init(artist: String, title: String) {
        self.artist = artist
        self.title = title
    }

    /// Station IDs and promos are tagged with the station itself as the artist,
    /// e.g. "Prog Radio - Bronze Buffalo 3".
    var isStationBreak: Bool {
        artist.caseInsensitiveCompare("Prog Radio") == .orderedSame
    }
}

struct NowPlaying: Equatable, Sendable {
    let channel: Channel
    let isOnline: Bool
    let track: Track?
    let startedAt: Date?
    let artworkURL: URL?
    let history: [Track]
    /// From radio.co's v2 API; the status payload doesn't carry it.
    var album: String? = nil
    /// How long the current track plays, also from the v2 API.
    var duration: TimeInterval? = nil

    /// How far into the current track `date` is, from 0 to 1; nil when the start or length isn't known.
    func progress(at date: Date) -> Double? {
        guard let elapsed = elapsed(at: date), let duration else { return nil }
        return elapsed / duration
    }

    /// When the current track should end, by the station's clock.
    var endsAt: Date? {
        guard track != nil, let startedAt, let duration, duration > 0 else { return nil }
        return startedAt.addingTimeInterval(duration)
    }

    /// How long after a track's scheduled end to ask for the next one, since radio.co's status catches up a moment late.
    static let trackChangeGrace: TimeInterval = 3
    /// The quickest re-poll while a track has ended but the status still shows it.
    static let minimumPollDelay: TimeInterval = 5

    /// Waits the usual `interval`, but polls right after the track should end so the next one shows up on time.
    /// If the status still has the old track then, it tries again every few seconds for one interval before
    /// giving up on the length (a live show or a wrong length shouldn't keep it polling fast).
    static func pollDelay(for info: NowPlaying?, interval: Duration, now: Date) -> Duration {
        let seconds = TimeInterval(interval.components.seconds)
        guard let endsAt = info?.endsAt else { return interval }
        let untilChange = endsAt.timeIntervalSince(now) + trackChangeGrace
        guard untilChange > -seconds else { return interval }
        return .seconds(min(max(untilChange, minimumPollDelay), seconds))
    }

    /// Seconds into the current track, never past its end.
    func elapsed(at date: Date) -> TimeInterval? {
        guard track != nil, let startedAt, let duration, duration > 0 else { return nil }
        return min(max(date.timeIntervalSince(startedAt), 0), duration)
    }
}

extension NowPlaying {
    /// Decodes the radio.co `/stations/{id}/status` payload.
    static func decode(_ data: Data, channel: Channel) throws -> NowPlaying {
        let status = try JSONDecoder().decode(StatusDTO.self, from: data)
        let current = status.current_track
        return NowPlaying(
            channel: channel,
            isOnline: status.status == "online",
            track: current.map { Track(radioTitle: $0.title) },
            startedAt: current?.start_time.flatMap(Self.parseDate),
            artworkURL: (current?.artwork_url_large ?? current?.artwork_url).flatMap(URL.init(string:)),
            // The first history entry is the current track; station breaks aren't songs.
            history: (status.history ?? []).dropFirst().map { Track(radioTitle: $0.title) }.filter { !$0.isStationBreak }
        )
    }

    /// The album from radio.co's v2 `/{station}/track/current`, if it describes `track` (the two endpoints can
    /// disagree for a moment when a track changes).
    static func decodeAlbum(_ data: Data, track: Track?) throws -> String? {
        let current = try JSONDecoder().decode(CurrentTrackDTO.self, from: data).data
        guard let track, current.title.map(Track.init(radioTitle:)) == track, let album = current.track_album?.trimmingCharacters(in: .whitespaces),
              !album.isEmpty else { return nil }
        return album
    }

    /// The track's length from the v2 `/{station}/track/current`, if it describes `track`. The playout length
    /// allows for crossfades, so it's preferred over the file's.
    static func decodeDuration(_ data: Data, track: Track?) throws -> TimeInterval? {
        let current = try JSONDecoder().decode(CurrentTrackDTO.self, from: data).data
        guard let track, current.title.map(Track.init(radioTitle:)) == track,
              let milliseconds = current.track_playout_duration ?? current.track_duration, milliseconds > 0 else { return nil }
        return TimeInterval(milliseconds) / 1000
    }

    private static func parseDate(_ string: String) -> Date? {
        try? Date(string, strategy: .iso8601)
    }
}

private struct StatusDTO: Decodable {
    struct TrackDTO: Decodable {
        let title: String
        let start_time: String?
        let artwork_url: String?
        let artwork_url_large: String?
    }
    struct HistoryDTO: Decodable { let title: String }

    let status: String
    let current_track: TrackDTO?
    let history: [HistoryDTO]?
}

private struct CurrentTrackDTO: Decodable {
    struct TrackDTO: Decodable {
        let title: String?
        let track_album: String?
        let track_playout_duration: Int?
        let track_duration: Int?
    }
    let data: TrackDTO
}
