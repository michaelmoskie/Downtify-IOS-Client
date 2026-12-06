import XCTest
@testable import Downtify

@MainActor
final class TrackShareLinkTests: XCTestCase {
    private func track(_ id: String) -> LibraryTrack {
        LibraryTrack(id: id, file: "a.mp3", title: "Song", artist: "Artist", artists: ["Artist"], album: "Album",
                     albumArtist: "Artist", albumID: "al", artistID: "ar", trackNumber: 1, year: "2020", duration: 100,
                     codec: "mp3", bitrate: 320, sampleRate: 44100, channels: 2, size: 1, added: 0, hasCover: false,
                     isExplicit: false, playlists: [])
    }

    private func server(_ id: String) -> SessionPresentationCoordinator.Destination {
        .library(.init(name: "S", username: "u", serverID: id, deviceID: "d"))
    }

    func testRoundTrip() throws {
        let link = TrackShareLink(serverID: "srv 1", trackID: "t&1=x")
        XCTAssertEqual(TrackShareLink(url: link.url), link)
    }

    func testRejectsMalformedLinks() {
        for raw in ["https://track?sid=a&id=b", "downtify://pair?sid=a&id=b", "downtify://track?sid=a",
                    "downtify://track?id=b", "downtify://track?sid=&id=b", "downtify://track?sid=a&sid=c&id=b",
                    "downtify://track/x?sid=a&id=b", "downtify://track?sid=a&id=b#frag"] {
            XCTAssertNil(TrackShareLink(url: URL(string: raw)!), raw)
        }
    }

    func testWaitsUntilSignedInAndLibraryLoaded() {
        let link = TrackShareLink(serverID: "s", trackID: "t")
        XCTAssertEqual(TrackShareResolver.resolve(link, destination: .loading, tracks: [], state: .loading), .waiting)
        XCTAssertEqual(TrackShareResolver.resolve(link, destination: .connection(recoverableError: nil), tracks: [],
                                                  state: .empty), .waiting)
        XCTAssertEqual(TrackShareResolver.resolve(link, destination: server("s"), tracks: [], state: .loading), .waiting)
        XCTAssertEqual(TrackShareResolver.resolve(link, destination: server("s"), tracks: [], state: .refreshing), .waiting)
    }

    func testResolvesOutcomes() {
        let link = TrackShareLink(serverID: "s", trackID: "t")
        XCTAssertEqual(TrackShareResolver.resolve(link, destination: server("other"), tracks: [track("t")], state: .ready),
                       .wrongServer)
        XCTAssertEqual(TrackShareResolver.resolve(link, destination: server("s"), tracks: [track("x")], state: .ready),
                       .notFound)
        XCTAssertEqual(TrackShareResolver.resolve(link, destination: server("s"), tracks: [track("t")], state: .ready),
                       .play(track("t")))
        // A cached track is playable even while a refresh is running.
        XCTAssertEqual(TrackShareResolver.resolve(link, destination: server("s"), tracks: [track("t")], state: .refreshing),
                       .play(track("t")))
    }

    func testInboxHoldsLinkUntilResolvable() {
        let inbox = ShareLinkInbox()
        var played: [LibraryTrack] = []
        XCTAssertFalse(inbox.receive(URL(string: "downtify://pair?url=x")!))
        XCTAssertTrue(inbox.receive(TrackShareLink(serverID: "s", trackID: "t").url))
        inbox.apply(destination: .loading, tracks: [], state: .loading) { played.append($0) }
        XCTAssertNotNil(inbox.pending)
        inbox.apply(destination: server("s"), tracks: [track("t")], state: .ready) { played.append($0) }
        XCTAssertEqual(played, [track("t")])
        XCTAssertNil(inbox.pending)
        XCTAssertNil(inbox.alert)
    }

    func testInboxReportsWrongServerAndMissingTrack() {
        let inbox = ShareLinkInbox()
        inbox.receive(TrackShareLink(serverID: "s", trackID: "t").url)
        inbox.apply(destination: server("other"), tracks: [], state: .ready) { _ in XCTFail() }
        XCTAssertNotNil(inbox.alert)
        XCTAssertNil(inbox.pending)
        inbox.alert = nil
        inbox.receive(TrackShareLink(serverID: "s", trackID: "t").url)
        inbox.apply(destination: server("s"), tracks: [], state: .ready) { _ in XCTFail() }
        XCTAssertNotNil(inbox.alert)
    }
}
