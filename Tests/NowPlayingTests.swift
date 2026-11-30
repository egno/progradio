import XCTest

final class NowPlayingTests: XCTestCase {
    func testDecodesRadioCoStatus() throws {
        let json = #"""
        {"status":"online","current_track":{"title":"Rush - Heresy","start_time":"2026-11-05T15:37:28+00:00",
        "artwork_url":"https://x/100.jpg","artwork_url_large":"https://x/600.jpg"},
        "history":[{"title":"Rush - Heresy"},{"title":"Jethro Tull - Uniform"},{"title":"Untitled"}]}
        """#
        let info = try NowPlaying.decode(Data(json.utf8), channel: .crimsonHall)
        XCTAssertTrue(info.isOnline)
        XCTAssertEqual(info.track, Track(artist: "Rush", title: "Heresy"))
        XCTAssertEqual(info.artworkURL, URL(string: "https://x/600.jpg"))
        XCTAssertNotNil(info.startedAt)
        XCTAssertEqual(info.history, [Track(artist: "Jethro Tull", title: "Uniform"), Track(artist: "", title: "Untitled")])
    }

    func testHistorySkipsStationBreaks() throws {
        let json = #"""
        {"status":"online","current_track":{"title":"Prog Radio - Bronze Buffalo 3"},
        "history":[{"title":"Prog Radio - Bronze Buffalo 3"},{"title":"Renaissance - On the Frontier"},
        {"title":"PROG RADIO - Bronze Buffalo 12"},{"title":"King Crimson - Starless"}]}
        """#
        let info = try NowPlaying.decode(Data(json.utf8), channel: .wizardsForest)
        XCTAssertEqual(info.track?.isStationBreak, true)
        XCTAssertEqual(info.history, [Track(artist: "Renaissance", title: "On the Frontier"),
                                      Track(artist: "King Crimson", title: "Starless")])
    }

    func testDecodesOfflineStation() throws {
        let info = try NowPlaying.decode(Data(#"{"status":"offline","current_track":null}"#.utf8), channel: .dragonsTower)
        XCTAssertFalse(info.isOnline)
        XCTAssertNil(info.track)
        XCTAssertEqual(info.history, [])
    }

    func testTrackSplitsOnFirstSeparatorOnly() {
        XCTAssertEqual(Track(radioTitle: "Yes - Close to the Edge - Live"), Track(artist: "Yes", title: "Close to the Edge - Live"))
    }

    func testServiceUsesStationStatusURL() async throws {
        let http = FakeHTTP(body: #"{"status":"online","current_track":{"title":"A - B"}}"#)
        let info = try await RadioCoService(http: http).nowPlaying(.wizardsForest)
        XCTAssertEqual(Set(http.requested), [URL(string: "https://public.radio.co/stations/s95a101d27/status")!,
                                             URL(string: "https://public.radio.co/api/v2/s95a101d27/track/current")!])
        XCTAssertEqual(info.track, Track(artist: "A", title: "B"))
        XCTAssertNil(info.album, "the status body isn't a v2 payload, so the album is just left out")
    }

    func testDecodesAlbumForTheSameTrack() throws {
        let json = #"{"data":{"title":"Rick Wakeman - Catherine Parr","track_album":"The Six Wives Of Henry VIII"}}"#
        let track = Track(artist: "Rick Wakeman", title: "Catherine Parr")
        XCTAssertEqual(try NowPlaying.decodeAlbum(Data(json.utf8), track: track), "The Six Wives Of Henry VIII")
        XCTAssertNil(try NowPlaying.decodeAlbum(Data(json.utf8), track: Track(artist: "Yes", title: "Roundabout")))
        XCTAssertNil(try NowPlaying.decodeAlbum(Data(#"{"data":{"title":"A - B","track_album":" "}}"#.utf8),
                                                track: Track(artist: "A", title: "B")))
    }

    func testDecodesDurationForTheSameTrack() throws {
        let json = #"{"data":{"title":"Yes - Close to the Edge","track_playout_duration":1100000,"track_duration":1127000}}"#
        let track = Track(artist: "Yes", title: "Close to the Edge")
        XCTAssertEqual(try NowPlaying.decodeDuration(Data(json.utf8), track: track), 1100)
        XCTAssertNil(try NowPlaying.decodeDuration(Data(json.utf8), track: Track(artist: "Yes", title: "Roundabout")))
        XCTAssertEqual(try NowPlaying.decodeDuration(Data(#"{"data":{"title":"A - B","track_duration":90000}}"#.utf8),
                                                    track: Track(artist: "A", title: "B")), 90)
        XCTAssertNil(try NowPlaying.decodeDuration(Data(#"{"data":{"title":"A - B","track_duration":0}}"#.utf8),
                                                  track: Track(artist: "A", title: "B")))
    }

    func testProgressIsClampedToTheTrack() {
        let start = Date(timeIntervalSince1970: 1_000)
        var info = NowPlaying(channel: .crimsonHall, isOnline: true, track: Track(artist: "A", title: "B"),
                              startedAt: start, artworkURL: nil, history: [])
        XCTAssertNil(info.progress(at: start), "no length, no progress")
        info.duration = 200
        XCTAssertEqual(info.progress(at: start.addingTimeInterval(50)), 0.25)
        XCTAssertEqual(info.progress(at: start.addingTimeInterval(-5)), 0, "clocks can disagree a little")
        XCTAssertEqual(info.progress(at: start.addingTimeInterval(500)), 1, "the next track is a poll away")
    }

    func testPollsRightAfterTheTrackEnds() {
        let start = Date(timeIntervalSince1970: 1_000)
        let interval = Duration.seconds(20)
        func delay(_ info: NowPlaying?, at offset: TimeInterval) -> Duration {
            NowPlaying.pollDelay(for: info, interval: interval, now: start.addingTimeInterval(offset))
        }
        var info = NowPlaying(channel: .crimsonHall, isOnline: true, track: Track(artist: "A", title: "B"),
                              startedAt: start, artworkURL: nil, history: [])
        XCTAssertEqual(delay(nil, at: 0), interval)
        XCTAssertEqual(delay(info, at: 0), interval, "no length, usual interval")
        info.duration = 300
        XCTAssertEqual(delay(info, at: 0), interval, "far from the end")
        XCTAssertEqual(delay(info, at: 290), .seconds(13), "end plus grace")
        XCTAssertEqual(delay(info, at: 299), .seconds(5), "never quicker than this")
        XCTAssertEqual(delay(info, at: 310), .seconds(5), "status still stale")
        XCTAssertEqual(delay(info, at: 400), interval, "gives up on a length that was wrong")
    }

    func testAppLinkRoundTrips() {
        let links: [AppLink] = [.play(.dragonsTower), .toggle(.crimsonHall), .toggle(nil), .stop, .open]
        for link in links { XCTAssertEqual(AppLink(url: link.url), link) }
        XCTAssertNil(AppLink(url: URL(string: "progradio://play/nope")!))
        XCTAssertNil(AppLink(url: URL(string: "https://play/crimson")!))
    }
}

private final class FakeHTTP: HTTPClient, @unchecked Sendable {
    let body: String
    private let lock = NSLock()
    private var _requested: [URL] = []
    var requested: [URL] { lock.withLock { _requested } }
    init(body: String) { self.body = body }
    func get(_ url: URL) async throws -> Data {
        lock.withLock { _requested.append(url) }
        return Data(body.utf8)
    }
}
