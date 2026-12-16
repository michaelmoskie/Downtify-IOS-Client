import Foundation

/// How the On This Device list is organized (#201).
enum DownloadOrganization: String, CaseIterable, Identifiable, Hashable {
    case songs, artists, albums, playlists
    var id: String { rawValue }
}

/// One downloaded song shown inside a group. A playlist can list the same song more than once; each listing is
/// its own item, but every item points at the song's single file on the device.
struct DownloadGroupItem: Identifiable, Equatable {
    let id: String
    let download: OfflineDownload
    /// The latest synced metadata when the library has it, otherwise what was saved with the download.
    let track: LibraryTrack
}

struct DownloadGroup: Identifiable, Equatable {
    enum Kind: String, Hashable { case artist, album, playlist }

    let id: String
    let kind: Kind
    /// Empty when the songs carry no artist or album name; the view shows a localized placeholder.
    let title: String
    let subtitle: String
    let items: [DownloadGroupItem]

    var readyTracks: [LibraryTrack] { items.filter { $0.download.state == .ready }.map(\.track) }
}

/// Builds artist, album and playlist groups from the downloads of the current account. Grouping reads saved
/// metadata only, so it works offline; nothing is downloaded or stored twice.
enum DownloadGrouping {
    static func resolvedTrack(_ download: OfflineDownload, library: [String: LibraryTrack]) -> LibraryTrack {
        library[download.track.id] ?? download.track
    }

    static func artistName(_ track: LibraryTrack) -> String {
        let albumArtist = track.albumArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        return albumArtist.isEmpty ? track.artist.trimmingCharacters(in: .whitespacesAndNewlines) : albumArtist
    }

    static func artistKey(_ track: LibraryTrack) -> String {
        if !track.artistID.isEmpty { return "artist:id:\(track.artistID)" }
        let name = CatalogNameMatch.normalize(artistName(track))
        return name.isEmpty ? "artist:unknown" : "artist:name:\(name)"
    }

    static func albumKey(_ track: LibraryTrack) -> String {
        if !track.albumID.isEmpty { return "album:id:\(track.albumID)" }
        let album = CatalogNameMatch.normalize(track.album)
        guard !album.isEmpty else { return "album:unknown" }
        return "album:name:\(CatalogNameMatch.normalize(artistName(track)))|\(album)"
    }

    static func artists(_ downloads: [OfflineDownload], library: [String: LibraryTrack]) -> [DownloadGroup] {
        let items = downloads.map { DownloadGroupItem(id: $0.id.uuidString, download: $0, track: resolvedTrack($0, library: library)) }
        return Dictionary(grouping: items) { artistKey($0.track) }.map { key, members in
            let sorted = members.sorted(by: albumOrder)
            return DownloadGroup(id: key, kind: .artist, title: artistName(sorted[0].track), subtitle: "", items: sorted)
        }.sorted(by: groupOrder)
    }

    /// Albums of all downloads, or only of the artist with `artistKey`.
    static func albums(_ downloads: [OfflineDownload], library: [String: LibraryTrack],
                       artistKey: String? = nil) -> [DownloadGroup] {
        var items = downloads.map { DownloadGroupItem(id: $0.id.uuidString, download: $0, track: resolvedTrack($0, library: library)) }
        if let artistKey { items = items.filter { Self.artistKey($0.track) == artistKey } }
        return Dictionary(grouping: items) { albumKey($0.track) }.map { key, members in
            let sorted = members.sorted(by: trackOrder)
            let first = sorted[0].track
            return DownloadGroup(id: key, kind: .album, title: first.album.trimmingCharacters(in: .whitespacesAndNewlines),
                                 subtitle: artistName(first), items: sorted)
        }.sorted(by: groupOrder)
    }

    /// Every downloaded song in each playlist, from the last synced playlist membership, in playlist order.
    /// Playlists with no downloaded songs are left out.
    static func playlists(_ downloads: [OfflineDownload], library: [String: LibraryTrack],
                          playlists: [LibraryPlaylist]) -> [DownloadGroup] {
        let byTrackID = Dictionary(downloads.map { ($0.track.id, $0) }, uniquingKeysWith: { first, _ in first })
        return playlists.compactMap { playlist in
            let items = playlist.trackIDs.enumerated().compactMap { position, trackID -> DownloadGroupItem? in
                guard let download = byTrackID[trackID] else { return nil }
                return DownloadGroupItem(id: "\(download.id.uuidString):\(position)", download: download,
                                         track: resolvedTrack(download, library: library))
            }
            guard !items.isEmpty else { return nil }
            return DownloadGroup(id: "playlist:\(playlist.name)", kind: .playlist, title: playlist.title,
                                 subtitle: playlist.owner.flatMap { playlist.mine == false && !$0.isEmpty ? $0 : nil } ?? "",
                                 items: items)
        }
    }

    private static func groupOrder(_ lhs: DownloadGroup, _ rhs: DownloadGroup) -> Bool {
        // Unnamed groups go last.
        if lhs.title.isEmpty != rhs.title.isEmpty { return rhs.title.isEmpty }
        let order = lhs.title.localizedStandardCompare(rhs.title)
        return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
    }

    private static func trackOrder(_ lhs: DownloadGroupItem, _ rhs: DownloadGroupItem) -> Bool {
        let left = lhs.track.trackNumber > 0 ? lhs.track.trackNumber : Int.max
        let right = rhs.track.trackNumber > 0 ? rhs.track.trackNumber : Int.max
        if left != right { return left < right }
        let title = lhs.track.title.localizedStandardCompare(rhs.track.title)
        return title == .orderedSame ? lhs.track.id < rhs.track.id : title == .orderedAscending
    }

    private static func albumOrder(_ lhs: DownloadGroupItem, _ rhs: DownloadGroupItem) -> Bool {
        let album = lhs.track.album.localizedStandardCompare(rhs.track.album)
        if album != .orderedSame { return album == .orderedAscending }
        return trackOrder(lhs, rhs)
    }
}
