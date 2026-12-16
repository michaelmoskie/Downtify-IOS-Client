import XCTest
@testable import Downtify

final class DownloadGroupingTests: XCTestCase {
    func testGroupsByArtistIDAndAlbumIDInTrackOrder() {
        let downloads = [
            record(track(id: "b2", title: "Second", artist: "Band", artistID: "a1", album: "Debut", albumID: "al1", number: 2)),
            record(track(id: "b1", title: "First", artist: "Band", artistID: "a1", album: "Debut", albumID: "al1", number: 1)),
            record(track(id: "c1", title: "Other", artist: "Choir", artistID: "a2", album: "Live", albumID: "al2", number: 1))
        ]
        let artists = DownloadGrouping.artists(downloads, library: [:])
        XCTAssertEqual(artists.map(\.title), ["Band", "Choir"])
        XCTAssertEqual(artists[0].items.map(\.track.id), ["b1", "b2"])

        let albums = DownloadGrouping.albums(downloads, library: [:])
        XCTAssertEqual(albums.map(\.title), ["Debut", "Live"])
        XCTAssertEqual(albums[0].subtitle, "Band")
        XCTAssertEqual(albums[0].items.map(\.track.id), ["b1", "b2"])

        let bandAlbums = DownloadGrouping.albums(downloads, library: [:], artistKey: artists[0].id)
        XCTAssertEqual(bandAlbums.map(\.title), ["Debut"])
    }

    func testMissingMetadataFallsIntoUnnamedGroupsListedLast() {
        let downloads = [
            record(track(id: "x", title: "Loose", artist: "", artistID: "", album: "", albumID: "", number: 0)),
            record(track(id: "y", title: "Named", artist: "Zed", artistID: "", album: "Zeta", albumID: "", number: 0))
        ]
        let artists = DownloadGrouping.artists(downloads, library: [:])
        XCTAssertEqual(artists.map(\.title), ["Zed", ""])
        XCTAssertEqual(artists.last?.id, "artist:unknown")

        let albums = DownloadGrouping.albums(downloads, library: [:])
        XCTAssertEqual(albums.map(\.title), ["Zeta", ""])
        XCTAssertEqual(albums.last?.id, "album:unknown")
    }

    func testAlbumArtistGroupsCompilationTogether() {
        let downloads = [
            record(track(id: "1", title: "A", artist: "One", artistID: "", album: "Mix", albumID: "", number: 1, albumArtist: "Various")),
            record(track(id: "2", title: "B", artist: "Two", artistID: "", album: "Mix", albumID: "", number: 2, albumArtist: "Various"))
        ]
        XCTAssertEqual(DownloadGrouping.artists(downloads, library: [:]).map(\.title), ["Various"])
        XCTAssertEqual(DownloadGrouping.albums(downloads, library: [:]).first?.items.count, 2)
    }

    func testPrefersCurrentLibraryMetadata() {
        let saved = track(id: "s", title: "Old Title", artist: "Old", artistID: "", album: "Old Album", albumID: "", number: 1)
        let current = track(id: "s", title: "New Title", artist: "New", artistID: "n", album: "New Album", albumID: "na", number: 1)
        let groups = DownloadGrouping.albums([record(saved)], library: ["s": current])
        XCTAssertEqual(groups.map(\.title), ["New Album"])
        XCTAssertEqual(groups.first?.items.first?.track.title, "New Title")
    }

    func testPlaylistsUseSyncedMembershipOrderAndShareOneFile() {
        let one = record(track(id: "1", title: "One", artist: "A", artistID: "", album: "", albumID: "", number: 0))
        let two = record(track(id: "2", title: "Two", artist: "A", artistID: "", album: "", albumID: "", number: 0))
        let playlists = [
            playlist("road", trackIDs: ["2", "missing", "1", "2"]),
            playlist("gym", trackIDs: ["1"]),
            playlist("empty", trackIDs: ["missing"])
        ]
        let groups = DownloadGrouping.playlists([one, two], library: [:], playlists: playlists)
        XCTAssertEqual(groups.map(\.title), ["road", "gym"])
        XCTAssertEqual(groups[0].items.map(\.track.id), ["2", "1", "2"])
        XCTAssertEqual(Set(groups[0].items.map(\.id)).count, 3, "repeated listings need distinct row IDs")
        XCTAssertEqual(groups[0].items[0].download.id, groups[0].items[2].download.id, "both listings point at one file")
        XCTAssertEqual(groups[1].items.first?.download.id, one.id)
    }

    func testReadyTracksSkipUnfinishedDownloads() {
        let ready = record(track(id: "r", title: "R", artist: "A", artistID: "a", album: "X", albumID: "x", number: 1))
        let pending = record(track(id: "p", title: "P", artist: "A", artistID: "a", album: "X", albumID: "x", number: 2),
                             state: .transferring)
        let failed = record(track(id: "f", title: "F", artist: "A", artistID: "a", album: "X", albumID: "x", number: 3),
                            state: .failed(.network))
        let group = DownloadGrouping.albums([ready, pending, failed], library: [:]).first
        XCTAssertEqual(group?.items.count, 3)
        XCTAssertEqual(group?.readyTracks.map(\.id), ["r"])
    }

    // MARK: - Fixtures

    private func track(id: String, title: String, artist: String, artistID: String, album: String, albumID: String,
                       number: Int, albumArtist: String = "") -> LibraryTrack {
        LibraryTrack(id: id, file: "\(id).mp3", title: title, artist: artist, artists: [],
                     album: album, albumArtist: albumArtist, albumID: albumID, artistID: artistID, trackNumber: number,
                     year: "", duration: 60, codec: "mp3", bitrate: 0, sampleRate: 0, channels: 0, size: 8,
                     added: 0, hasCover: false, isExplicit: false, playlists: [])
    }

    private func record(_ track: LibraryTrack, state: OfflineDownload.State = .ready) -> OfflineDownload {
        let session = DeviceSession(baseAddress: "https://music.local", serverID: "server", serverName: "Music",
                                    deviceID: "device", username: "user", role: nil, token: "t", allowsInsecureHTTP: false)
        return OfflineDownload(id: UUID(), track: track, scope: .init(session), requestedQuality: .original, state: state)
    }

    private func playlist(_ name: String, trackIDs: [String]) -> LibraryPlaylist {
        LibraryPlaylist(name: name, displayName: nil, liked: nil, favorite: nil, trackIDs: trackIDs, cover: nil,
                        owner: nil, mine: true, manual: true, canEditTracks: true, visibility: nil,
                        sharedWithMe: nil, sharedWith: nil, editors: nil)
    }
}
