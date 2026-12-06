import Foundation
import SwiftUI

/// A `downtify://track?sid=<serverID>&id=<trackID>` link to one song on a Downtify server.
/// Carries no credentials: the receiver must already be signed in to the same server.
struct TrackShareLink: Equatable {
    let serverID: String
    let trackID: String

    init(serverID: String, trackID: String) {
        self.serverID = serverID
        self.trackID = trackID
    }

    init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "downtify", components.host?.lowercased() == "track",
              components.path.isEmpty, components.user == nil, components.password == nil,
              components.port == nil, components.fragment == nil else { return nil }

        func item(_ name: String) -> String? {
            let matches = components.queryItems?.filter { $0.name == name }
            guard matches?.count == 1, let value = matches?.first?.value,
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return value
        }

        guard let serverID = item("sid"), let trackID = item("id") else { return nil }
        self.serverID = serverID
        self.trackID = trackID
    }

    var url: URL {
        var components = URLComponents()
        components.scheme = "downtify"
        components.host = "track"
        components.queryItems = [URLQueryItem(name: "sid", value: serverID), URLQueryItem(name: "id", value: trackID)]
        return components.url!
    }
}

enum TrackShareResolution: Equatable {
    /// Not enough state yet: signed out, still loading, or the library has not synced.
    case waiting
    case wrongServer
    case notFound
    case play(LibraryTrack)
}

enum TrackShareResolver {
    static func resolve(_ link: TrackShareLink, destination: SessionPresentationCoordinator.Destination,
                        tracks: [LibraryTrack], state: LibraryPresentationModel.State) -> TrackShareResolution {
        guard case let .library(server) = destination else { return .waiting }
        guard server.serverID == link.serverID else { return .wrongServer }
        if let track = tracks.first(where: { $0.id == link.trackID }) { return .play(track) }
        switch state {
        case .loading, .refreshing: return .waiting
        case .empty, .ready, .cachedError, .storageFailure: return .notFound
        }
    }
}

/// Holds a received link until the app can act on it, and the alert to show when it cannot.
@MainActor
final class ShareLinkInbox: ObservableObject {
    @Published private(set) var pending: TrackShareLink?
    @Published var alert: String?

    /// Returns true when the URL was a track link.
    @discardableResult
    func receive(_ url: URL) -> Bool {
        guard let link = TrackShareLink(url: url) else { return false }
        pending = link
        return true
    }

    /// Plays the pending link if it can be resolved; otherwise keeps waiting or reports why not.
    func apply(destination: SessionPresentationCoordinator.Destination, tracks: [LibraryTrack],
               state: LibraryPresentationModel.State, play: (LibraryTrack) -> Void) {
        guard let link = pending else { return }
        switch TrackShareResolver.resolve(link, destination: destination, tracks: tracks, state: state) {
        case .waiting:
            return
        case .wrongServer:
            alert = String(localized: "This song is on a different server.")
        case .notFound:
            alert = String(localized: "This song isn't available in your library.")
        case let .play(track):
            play(track)
        }
        pending = nil
    }
}

private struct TrackShareLinkBuilderKey: EnvironmentKey {
    static let defaultValue: @MainActor (LibraryTrack) -> TrackShareLink? = { _ in nil }
}

extension EnvironmentValues {
    /// Builds a share link for a library track; nil when no server session is active.
    var trackShareLink: @MainActor (LibraryTrack) -> TrackShareLink? {
        get { self[TrackShareLinkBuilderKey.self] }
        set { self[TrackShareLinkBuilderKey.self] = newValue }
    }
}

/// System share sheet for one library song, styled for menus. Hidden when no link can be built.
struct TrackShareMenuItem: View {
    @Environment(\.trackShareLink) private var buildLink
    let track: LibraryTrack

    var body: some View {
        if let link = buildLink(track) {
            ShareLink(item: link.url, message: Text(verbatim: "\(track.title) – \(track.artist)")) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("library.menu.share.\(track.id)")
        }
    }
}
