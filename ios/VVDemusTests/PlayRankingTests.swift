import XCTest
@testable import VVDemus

/// The Stats leaderboards' order, which has to be the same every time for the same plays.
final class PlayRankingTests: XCTestCase {

    private func play(_ id: String, artist: String = "A", at seconds: TimeInterval) -> PlayEvent {
        PlayEvent(
            track: Track(videoId: id, title: id, artist: artist, album: nil, thumbnailUrl: nil, durationSeconds: 100),
            playedAt: Date(timeIntervalSince1970: seconds), secondsPlayed: 100
        )
    }

    private func ranked(_ events: [PlayEvent], limit: Int = 10) -> [String] {
        PlayRanking.top(events, by: \.track.videoId, limit: limit).map(\.key)
    }

    func testMorePlaysRankHigher() {
        XCTAssertEqual(ranked([play("a", at: 1), play("b", at: 2), play("b", at: 3)]), ["b", "a"])
    }

    func testATieGoesToTheMoreRecentlyPlayed() {
        XCTAssertEqual(ranked([play("a", at: 5), play("b", at: 9), play("c", at: 1)]), ["b", "a", "c"])
    }

    func testATieOnBothGoesByKey() {
        XCTAssertEqual(ranked([play("b", at: 1), play("a", at: 1)]), ["a", "b"])
    }

    /// The bug itself: the same plays, counted again and again, in any order, rank the same.
    func testTheSamePlaysAlwaysRankTheSame() {
        let events = (0..<30).map { play("s\($0 % 12)", at: TimeInterval($0 % 3)) }
        let first = ranked(events, limit: 5)
        for _ in 0..<50 {
            XCTAssertEqual(ranked(events.shuffled(), limit: 5), first)
        }
    }

    // MARK: - Albums

    private func play(_ id: String, album: String?, artist: String = "A", at seconds: TimeInterval = 0) -> PlayEvent {
        PlayEvent(
            track: Track(videoId: id, title: id, artist: artist, album: album, thumbnailUrl: nil, durationSeconds: 100),
            playedAt: Date(timeIntervalSince1970: seconds), secondsPlayed: 100
        )
    }

    func testAlbumsCountEverySongOnThem() {
        let events = [
            play("1", album: "Discovery"), play("2", album: "Discovery"),
            play("3", album: "Homework"),
        ]
        let top = PlayRanking.topAlbums(events, limit: 10)
        XCTAssertEqual(top.map(\.key.title), ["Discovery", "Homework"])
        XCTAssertEqual(top.map(\.count), [2, 1])
    }

    func testPlaysWithNoAlbumAreLeftOut() {
        let events = [play("1", album: nil), play("2", album: "  "), play("3", album: "X")]
        XCTAssertEqual(PlayRanking.topAlbums(events, limit: 10).map(\.key.title), ["X"])
    }

    func testSameNameByDifferentArtistsIsTwoAlbums() {
        let events = [play("1", album: "Greatest Hits", artist: "Queen"), play("2", album: "Greatest Hits", artist: "ABBA")]
        XCTAssertEqual(PlayRanking.topAlbums(events, limit: 10).count, 2)
    }

    func testAlbumNamesDifferingOnlyInCaseAreOneAlbum() {
        let events = [play("1", album: "Random Access Memories"), play("2", album: "Random Access memories")]
        XCTAssertEqual(PlayRanking.topAlbums(events, limit: 10).map(\.count), [2])
    }

    func testAlbumKeyMatchesACatalogueReleaseLoosely() {
        let key = AlbumKey(title: "Get Lucky", artist: "Daft Punk & Pharrell Williams")
        func release(_ title: String, _ artist: String) -> Album {
            Album(browseId: "MPRE1", title: title, artist: artist, kind: "Single", year: nil, thumbnailUrl: nil, audioPlaylistId: nil)
        }
        XCTAssertTrue(key.matches(release("Get Lucky", "Daft Punk")))
        XCTAssertTrue(key.matches(release("get lucky", "Daft Punk & Pharrell Williams")))
        XCTAssertFalse(key.matches(release("Get Lucky (Remix)", "Daft Punk")))
        XCTAssertFalse(key.matches(release("Get Lucky", "Someone Else")))
    }
}
