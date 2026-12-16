import SwiftUI

struct DownloadsView: View {
    let connection: ConnectionService
    let queue: ServerDownloadQueue
    @ObservedObject var serverDownloads: ServerDownloadPresentationModel
    @ObservedObject var playback: PlaybackController
    let membership: LibraryMembership
    /// Latest synced library metadata, used to label downloads when it is newer than what was saved with them.
    var libraryTracks: [String: LibraryTrack] = [:]
    @EnvironmentObject private var downloads: OfflineDownloads
    @EnvironmentObject private var collections: LibraryCollectionsModel
    @EnvironmentObject private var catalog: CatalogPresentationModel
    @Environment(\.downtifyPalette) private var palette
    @State private var session: DeviceSession?
    @State private var link = ""
    @State private var submittingLink = false
    @State private var catalogQuery = ""
    @State private var selectedCatalogSongs: Set<CatalogResultID> = []
    @State private var localError: LocalizedStringKey?
    @State private var requestMessage: LocalizedStringKey?
    @State private var pendingAlbumAdd: PendingAlbumAdd?
    @State private var section = Section.device
    @State private var freeBytes: Int64?
    @State private var organization = DownloadOrganization.songs
    /// Artist, album or playlist groups opened inside Downloads, innermost last.
    @State private var openGroups: [DownloadGroupReference] = []

    private enum Section: Hashable { case device, server }
    private var redesign: Bool { palette.redesign("downloads") }

    var body: some View {
        ScrollView {
            VStack(alignment: redesign ? .leading : .center, spacing: DowntifyStyle.Space.large) {
                if redesign {
                    HStack(spacing: 8) {
                        DowntifyChip(title: "On This Device", isSelected: section == .device) { section = .device }
                            .accessibilityIdentifier("downloads.device")
                        DowntifyChip(title: "Library Requests", isSelected: section == .server) { section = .server }
                            .accessibilityIdentifier("downloads.server")
                        Spacer(minLength: 0)
                    }
                    .padding(.bottom, -DowntifyStyle.Space.small)
                    switch section {
                    case .device: redesignLocalSection
                    case .server: serverSection
                    }
                } else {
                    localSection
                    serverSection
                }
            }
            .padding(DowntifyStyle.Space.regular)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .downtifyScrollEndClearance()
        .background(palette.background.ignoresSafeArea())
        .navigationTitle("Downloads")
        .toolbarBackground(palette.background, for: .navigationBar)
        .task { serverDownloads.start(); await load() }
        .task(id: downloads.storedBytes) { if redesign { freeBytes = Self.availableBytes() } }
        .refreshable { await refreshQueue() }
        .alert("Library request", isPresented: Binding(get: { requestMessage != nil }, set: { if !$0 { requestMessage = nil } })) {
            Button("OK", role: .cancel) { requestMessage = nil }
        } message: { if let requestMessage { Text(requestMessage) } }
        .confirmationDialog(pendingAlbumAdd?.confirmation.title ?? "", isPresented: isConfirmingAlbumAdd,
                            titleVisibility: .visible) {
            if let pending = pendingAlbumAdd {
                Button(pending.confirmation.confirmLabel) { Task { await serverDownloads.requestAlbum(url: pending.url) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let pending = pendingAlbumAdd { Text(pending.confirmation.message) }
        }
    }

    private var isConfirmingAlbumAdd: Binding<Bool> {
        Binding(get: { pendingAlbumAdd != nil }, set: { if !$0 { pendingAlbumAdd = nil } })
    }

    private func rowState(_ song: CatalogSong) -> ServerDownloadActionState {
        .catalogRow(server: serverDownloads.actionState(for: song), inLibrary: membership.containsSong(song))
    }

    private static func byteText(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: bytes)
    }

    private static func availableBytes() -> Int64? {
        let values = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// Storage card, play and shuffle for downloaded songs, then one row per song with artwork and a status icon.
    private var redesignLocalSection: some View {
        let items = downloads.currentDownloads
        let ready = items.filter { $0.state == .ready }.map(\.track)
        return VStack(alignment: .leading, spacing: DowntifyStyle.Space.regular) {
            storageCard
            if !ready.isEmpty {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Downloaded songs").downtifyFont(.title3, bold: true).accessibilityAddTraits(.isHeader)
                        Text(ready.count == 1 ? String(localized: "1 song") : String(localized: "\(ready.count) songs"))
                            .downtifyFont(.subheadline).foregroundStyle(DowntifyStyle.secondaryText)
                    }
                    Spacer()
                    Button {
                        playback.replaceQueue(ready, startingAt: Int.random(in: ready.indices))
                        playback.setShuffle(true)
                    } label: {
                        Image(systemName: "shuffle").font(.title2.weight(.semibold))
                            .foregroundStyle(DowntifyStyle.secondaryText).downtifyControlTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Shuffle downloaded songs")
                    DowntifyPlayButton(size: 52) {
                        playback.setShuffle(false)
                        playback.replaceQueue(ready)
                    }
                    .accessibilityLabel("Play downloaded songs")
                }
            }
            if let localError {
                Label(localError, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(DowntifyStyle.error).accessibilityAddTraits(.isStaticText)
            }
            if items.isEmpty {
                ContentUnavailableView {
                    Label("Nothing on this device", systemImage: "arrow.down.circle")
                } description: {
                    Text("Use the download button on an album or playlist to listen without a connection.")
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
            } else {
                organizationPicker
                if organization == .songs {
                    LazyVStack(spacing: 4) {
                        ForEach(items) { item in redesignLocalRow(item) }
                    }
                } else {
                    groupList(items)
                }
            }
        }
    }

    private var storageCard: some View {
        let used = downloads.storedBytes
        let free = freeBytes ?? 0
        let fraction = used + free > 0 ? Double(used) / Double(used + free) : 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Device storage", systemImage: "internaldrive").downtifyFont(.headline)
                Spacer()
            }
            GeometryReader { proxy in
                Capsule().fill(palette.elevated)
                    .overlay(alignment: .leading) {
                        Capsule().fill(palette.brand)
                            .frame(width: max(used > 0 ? 6 : 0, proxy.size.width * fraction))
                    }
            }
            .frame(height: 8)
            .accessibilityHidden(true)
            HStack {
                Label { Text("Used \(Self.byteText(used))") } icon: {
                    Circle().fill(palette.brand).frame(width: 8, height: 8)
                }
                Spacer()
                if let freeBytes {
                    Text("\(Self.byteText(freeBytes)) free")
                }
            }
            .downtifyFont(.footnote, monospacedDigit: true)
            .foregroundStyle(DowntifyStyle.secondaryText)
            Text("Songs added to this device use its storage and can play without a server connection.")
                .downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText)
        }
        .padding(DowntifyStyle.Space.regular)
        .downtifySurface(palette, palette.surface, radius: 12, continuous: true)
        .accessibilityElement(children: .combine)
    }

    private func redesignLocalRow(_ item: OfflineDownload) -> some View {
        HStack(spacing: 12) {
            NowPlayingReader { nowPlaying in
                let isCurrent = nowPlaying.isCurrent(item.track)
                Button {
                    if item.state == .ready { playback.replaceQueue([item.track], startingAt: 0) }
                } label: {
                    HStack(spacing: 12) {
                        TrackArtwork(track: item.track, size: 48).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                if isCurrent { NowPlayingBadge(isPlaying: nowPlaying.isPlaying) }
                                Text(item.track.displayTitle).downtifyFont(.body).lineLimit(1)
                                    .foregroundStyle(isCurrent ? AnyShapeStyle(palette.accent) : AnyShapeStyle(.primary))
                            }
                            Text(item.track.displayArtist).downtifyFont(.subheadline).foregroundStyle(DowntifyStyle.secondaryText).lineLimit(1)
                            if item.state == .transferring, let expected = item.expectedBytes, expected > 0 {
                                ProgressView(value: Double(item.receivedBytes), total: Double(expected))
                                    .tint(palette.brand)
                                    .accessibilityLabel("Adding to device progress for \(item.track.displayTitle)")
                                    .accessibilityValue("\(Int(Double(item.receivedBytes) / Double(expected) * 100)) percent")
                            } else if item.state != .ready {
                                Text(localStatus(item)).downtifyFont(.caption).foregroundStyle(statusColor(item))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .downtifyCurrentRowAccessibility(isCurrent: isCurrent, isPlaying: nowPlaying.isPlaying)
            }
            statusIcon(item)
            Menu {
                localActions(item)
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(DowntifyStyle.secondaryText).downtifyControlTarget()
            }
            .accessibilityLabel("Actions for \(item.track.displayTitle)")
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func localActions(_ item: OfflineDownload) -> some View {
        if item.state == .ready {
            Button("Play", systemImage: "play.fill") {
                playback.replaceQueue([item.track], startingAt: 0)
            }
            Button("Remove from Device", systemImage: "trash", role: .destructive) {
                do { try downloads.delete(item.id); localError = nil }
                catch { localError = "Could not remove this song from the device. Check available storage and try again." }
            }
        } else if item.pending {
            Button("Cancel Adding to Device", systemImage: "xmark.circle") { downloads.cancel(item.id) }
        } else {
            Button("Retry Add to Device", systemImage: "exclamationmark.triangle") {
                do { _ = try downloads.retry(item.id); localError = nil }
                catch { localError = "Could not retry adding this song to the device. Reconnect and try again." }
            }
            Button("Remove from Device", systemImage: "trash", role: .destructive) {
                do { try downloads.delete(item.id); localError = nil }
                catch { localError = "Could not remove this song from the device." }
            }
        }
    }

    @ViewBuilder
    private func statusIcon(_ item: OfflineDownload) -> some View {
        switch item.state {
        case .ready:
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(palette.accent)
                .accessibilityLabel("On this device")
        case .preparing, .transferring:
            ProgressView().controlSize(.small).accessibilityLabel("Preparing \(item.track.displayTitle)")
        case .paused:
            Image(systemName: "pause.circle").foregroundStyle(DowntifyStyle.secondaryText).accessibilityHidden(true)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(DowntifyStyle.error).accessibilityHidden(true)
        case .cancelled:
            Image(systemName: "xmark.circle").foregroundStyle(DowntifyStyle.secondaryText).accessibilityHidden(true)
        }
    }

    private func statusColor(_ item: OfflineDownload) -> Color {
        if case .failed = item.state { return DowntifyStyle.error }
        return DowntifyStyle.secondaryText
    }

    // MARK: - Artists, albums and playlists (#201)

    private var organizationPicker: some View {
        Picker("Organize downloads", selection: $organization) {
            Text("Songs").tag(DownloadOrganization.songs)
            Text("Artists").tag(DownloadOrganization.artists)
            Text("Albums").tag(DownloadOrganization.albums)
            Text("Playlists").tag(DownloadOrganization.playlists)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("downloads.organization")
        .onChange(of: organization) { openGroups = [] }
    }

    private func groups(_ kind: DownloadGroup.Kind, _ items: [OfflineDownload]) -> [DownloadGroup] {
        switch kind {
        case .artist: DownloadGrouping.artists(items, library: libraryTracks)
        case .album: DownloadGrouping.albums(items, library: libraryTracks)
        case .playlist: DownloadGrouping.playlists(items, library: libraryTracks, playlists: collections.playlists ?? [])
        }
    }

    private var listKind: DownloadGroup.Kind {
        switch organization {
        case .artists: .artist
        case .playlists: .playlist
        case .albums, .songs: .album
        }
    }

    /// Groups open in place inside Downloads rather than as pushed pages: in the tab bar's More overflow, Downloads
    /// already sits inside the system navigation, and a pushed page there shows a second navigation bar.
    @ViewBuilder
    private func groupList(_ items: [OfflineDownload]) -> some View {
        if let open = openGroups.last {
            groupDetail(open, items: items)
        } else {
            let kind = listKind
            let groups = groups(kind, items)
            VStack(alignment: .leading, spacing: 4) {
                if kind == .playlist && collections.playlists == nil {
                    Text("Playlists appear here after your library syncs.")
                        .downtifyFont(.footnote).foregroundStyle(DowntifyStyle.secondaryText)
                } else if kind == .playlist && groups.isEmpty {
                    Text("None of your playlists have songs on this device.")
                        .downtifyFont(.footnote).foregroundStyle(DowntifyStyle.secondaryText)
                }
                LazyVStack(spacing: 4) {
                    ForEach(groups) { group in groupRow(group) }
                }
            }
        }
    }

    private func groupTitle(_ group: DownloadGroup?) -> String {
        guard let group else { return String(localized: "Downloads") }
        if !group.title.isEmpty { return group.title }
        return group.kind == .artist ? String(localized: "Unknown artist") : String(localized: "Unknown album")
    }

    private func organizationTitle(_ organization: DownloadOrganization) -> String {
        switch organization {
        case .songs: String(localized: "Songs")
        case .artists: String(localized: "Artists")
        case .albums: String(localized: "Albums")
        case .playlists: String(localized: "Playlists")
        }
    }

    private func groupRow(_ group: DownloadGroup) -> some View {
        Button {
            openGroups.append(DownloadGroupReference(kind: group.kind, id: group.id, title: groupTitle(group)))
        } label: {
            HStack(spacing: 12) {
                TrackArtwork(track: group.items.first(where: { $0.track.hasCover })?.track, size: 48)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(groupTitle(group)).downtifyFont(.body).lineLimit(1)
                    Text([group.items.count == 1 ? String(localized: "1 song") : String(localized: "\(group.items.count) songs"),
                          group.subtitle].filter { !$0.isEmpty }.joined(separator: " · "))
                        .downtifyFont(.subheadline).foregroundStyle(DowntifyStyle.secondaryText).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("downloads.group.\(group.id)")
    }

    /// Rebuilt from the current downloads each time, so removing or finishing a song updates the open group.
    @ViewBuilder
    private func groupDetail(_ reference: DownloadGroupReference, items: [OfflineDownload]) -> some View {
        let group = groups(reference.kind, items).first { $0.id == reference.id }
        let parent = openGroups.dropLast().last?.title ?? organizationTitle(organization)
        VStack(alignment: .leading, spacing: DowntifyStyle.Space.regular) {
            Button {
                openGroups.removeLast()
            } label: {
                Label(parent, systemImage: "chevron.left").font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.accent)
            .accessibilityLabel("Back to \(parent)")
            .accessibilityIdentifier("downloads.group.back")
            Text(group.map(groupTitle) ?? reference.title)
                .downtifyFont(.title3, bold: true).accessibilityAddTraits(.isHeader)
            if let group {
                groupPlayButtons(group)
                if reference.kind == .artist {
                    LazyVStack(spacing: 4) {
                        ForEach(DownloadGrouping.albums(items, library: libraryTracks, artistKey: reference.id)) { album in
                            groupRow(album)
                        }
                    }
                } else {
                    LazyVStack(spacing: 4) {
                        ForEach(group.items) { item in groupItemRow(item, in: group) }
                    }
                }
                Text("Each song is stored once on this device. Removing it removes it from every artist, album and playlist here.")
                    .downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText)
            } else {
                Text("No songs from here are on this device anymore.")
                    .downtifyFont(.footnote).foregroundStyle(DowntifyStyle.secondaryText)
            }
        }
    }

    private func groupPlayButtons(_ group: DownloadGroup) -> some View {
        let ready = group.readyTracks
        return HStack(spacing: 12) {
            Button("Play", systemImage: "play.fill") {
                playback.setShuffle(false)
                playback.replaceQueue(ready)
            }
            .buttonStyle(.downtifyProminent)
            Button("Shuffle", systemImage: "shuffle") {
                playback.replaceQueue(ready, startingAt: Int.random(in: ready.indices))
                playback.setShuffle(true)
            }
            .buttonStyle(.downtifyBordered)
        }
        .disabled(ready.isEmpty)
    }

    private func groupItemRow(_ item: DownloadGroupItem, in group: DownloadGroup) -> some View {
        HStack(spacing: 12) {
            NowPlayingReader { nowPlaying in
                let isCurrent = nowPlaying.isCurrent(item.track)
                Button {
                    let ready = group.items.filter { $0.download.state == .ready }
                    guard let index = ready.firstIndex(where: { $0.id == item.id }) else { return }
                    playback.setShuffle(false)
                    playback.replaceQueue(ready.map(\.track), startingAt: index)
                } label: {
                    HStack(spacing: 12) {
                        TrackArtwork(track: item.track, size: 44).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                if isCurrent { NowPlayingBadge(isPlaying: nowPlaying.isPlaying) }
                                Text(item.track.displayTitle).downtifyFont(.body).lineLimit(1)
                                    .foregroundStyle(isCurrent ? AnyShapeStyle(palette.accent) : AnyShapeStyle(.primary))
                            }
                            Text(item.track.displayArtist).downtifyFont(.subheadline)
                                .foregroundStyle(DowntifyStyle.secondaryText).lineLimit(1)
                            if item.download.state != .ready {
                                Text(localStatus(item.download)).downtifyFont(.caption).foregroundStyle(statusColor(item.download))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .downtifyCurrentRowAccessibility(isCurrent: isCurrent, isPlaying: nowPlaying.isPlaying)
            }
            statusIcon(item.download)
            Menu {
                localActions(item.download)
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(DowntifyStyle.secondaryText).downtifyControlTarget()
            }
            .accessibilityLabel("Actions for \(item.track.displayTitle)")
        }
        .padding(.vertical, 2)
    }

    private var localSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("On This Device", systemImage: "iphone.gen3")
                .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text("Songs added to this device use its storage and can play without a server connection.")
                .downtifyFont(.footnote).foregroundStyle(DowntifyStyle.secondaryText)
            if let localError {
                Label(localError, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(DowntifyStyle.error).accessibilityAddTraits(.isStaticText)
            }
            let items = downloads.currentDownloads
            if items.isEmpty {
                DowntifyUnavailableView("Nothing on this device", systemImage: "arrow.down.to.line.circle",
                                       description: Text("Songs you add to this device appear here."))
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
            } else {
                organizationPicker
                if organization == .songs {
                    ForEach(items) { item in localRow(item) }
                } else {
                    groupList(items)
                }
            }
            HStack {
                Label("Saved", systemImage: "internaldrive")
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: downloads.storedBytes, countStyle: .file))
                    .monospacedDigit()
            }.downtifyFont(.footnote).foregroundStyle(DowntifyStyle.secondaryText)
        }
        .padding(16)
        .downtifySurface(palette, palette.surface, radius: palette.theme.map { CGFloat($0.cardCornerRadius) } ?? 20)
    }

    private func localRow(_ item: OfflineDownload) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                NowPlayingReader { nowPlaying in
                    let isCurrent = nowPlaying.isCurrent(item.track)
                    if item.state == .ready {
                        Button { playReadyDownload(item.id) } label: {
                            localRowContent(item, isCurrent: isCurrent, isPlaying: nowPlaying.isPlaying)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Play \(item.track.displayTitle) by \(item.track.displayArtist)")
                        .accessibilityIdentifier("downloads.play.\(item.track.id)")
                        .downtifyCurrentRowAccessibility(isCurrent: isCurrent, isPlaying: nowPlaying.isPlaying)
                    } else {
                        localRowContent(item, isCurrent: isCurrent, isPlaying: nowPlaying.isPlaying)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .accessibilityElement(children: .combine)
                            .downtifyCurrentRowAccessibility(isCurrent: isCurrent, isPlaying: nowPlaying.isPlaying)
                    }
                }
                Menu {
                    if item.state == .ready {
                        Button("Play", systemImage: "play.fill") {
                            playReadyDownload(item.id)
                        }
                        Button("Remove from Device", systemImage: "trash", role: .destructive) {
                            do { try downloads.delete(item.id); localError = nil }
                            catch { localError = "Could not remove this song from the device. Check available storage and try again." }
                        }
                    } else if item.pending {
                        Button("Cancel Adding to Device", systemImage: "xmark.circle") { downloads.cancel(item.id) }
                    } else {
                        Button("Retry Add to Device", systemImage: "exclamationmark.triangle") {
                            do { _ = try downloads.retry(item.id); localError = nil }
                            catch { localError = "Could not retry adding this song to the device. Reconnect and try again." }
                        }
                        Button("Remove from Device", systemImage: "trash", role: .destructive) {
                            do { try downloads.delete(item.id); localError = nil }
                            catch { localError = "Could not remove this song from the device." }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").downtifyFont(.title3).frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Actions for \(item.track.displayTitle)")
                .accessibilityIdentifier("downloads.actions.\(item.track.id)")
            }
            if item.state == .transferring, let expected = item.expectedBytes, expected > 0 {
                ProgressView(value: Double(item.receivedBytes), total: Double(expected))
                    .accessibilityLabel("Adding to device progress for \(item.track.displayTitle)")
                    .accessibilityValue("\(Int(Double(item.receivedBytes) / Double(expected) * 100)) percent")
            } else if item.state == .preparing {
                ProgressView().accessibilityLabel("Preparing \(item.track.displayTitle)")
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }

    private func localRowContent(_ item: OfflineDownload, isCurrent: Bool, isPlaying: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if isCurrent { NowPlayingBadge(isPlaying: isPlaying) }
                Text(item.track.displayTitle).downtifyFont(.headline).lineLimit(2)
                    .foregroundStyle(isCurrent ? AnyShapeStyle(palette.accent) : AnyShapeStyle(.primary))
            }
            Text(item.track.displayArtist).downtifyFont(.subheadline).foregroundStyle(DowntifyStyle.secondaryText)
            Text(localStatus(item)).downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText)
        }
    }

    private func playReadyDownload(_ id: UUID) {
        guard let current = downloads.currentDownloads.first(where: { $0.id == id }), current.state == .ready else { return }
        playback.replaceQueue([current.track], startingAt: 0)
    }

    private var serverSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Library Requests", systemImage: "server.rack")
                .font(redesign ? .title3.bold() : .title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text("These requests run on the server. Completed items become available through library sync; they are not added to this device.")
                .downtifyFont(.footnote).foregroundStyle(DowntifyStyle.secondaryText)
            catalogDownloadActions
            if let queueStatus = serverDownloads.queueStatus {
                Text("Queue \(queueStatus.paused ? "paused" : queueStatus.state) · \(queueStatus.active) active")
                    .downtifyFont(.subheadline).accessibilityLabel("Library Requests \(queueStatus.state), \(queueStatus.active) active jobs")
            }
            if let queueError = serverDownloads.queueError {
                VStack(alignment: .leading, spacing: 8) {
                    Label(queueError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(DowntifyStyle.error)
                    Button("Retry Library Requests", systemImage: "arrow.clockwise") { Task { await refreshQueue() } }
                }.downtifyFont(.footnote)
            } else if serverDownloads.jobs.isEmpty && !serverDownloads.isRefreshing {
                DowntifyUnavailableView("No Library requests", systemImage: "tray",
                                       description: Text("Add a supported link to add it to your Library."))
                    .frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            if serverDownloads.isRefreshing { ProgressView("Loading Library requests…") }
            ForEach(serverDownloads.jobs) { job in
                VStack(alignment: .leading, spacing: 6) {
                    Text(job.song.title ?? job.filename ?? "Library request")
                        .downtifyFont(.headline).lineLimit(2)
                    if let artist = job.song.artist, !artist.isEmpty {
                        Text(artist).downtifyFont(.subheadline).foregroundStyle(DowntifyStyle.secondaryText)
                    }
                    HStack {
                        Text(job.status.capitalized)
                        if let position = job.position { Text("· Position \(position)") }
                        Spacer()
                        if let progress = job.progress, progress.isFinite {
                            Text("\(Int(max(0, min(100, progress))))%")
                                .monospacedDigit()
                        }
                    }
                    .downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText)
                    if let progress = job.progress, progress.isFinite, progress > 0, progress < 100 {
                        ProgressView(value: max(0, min(100, progress)), total: 100)
                            .accessibilityLabel("Library request progress")
                            .accessibilityValue("\(Int(max(0, min(100, progress)))) percent")
                    }
                    if let message = job.message, !message.isEmpty {
                        Text(message).downtifyFont(.footnote).foregroundStyle(DowntifyStyle.secondaryText)
                    }
                }
                .padding(.vertical, redesign ? 12 : 6)
                .padding(.horizontal, redesign ? 12 : 0)
                .frame(maxWidth: redesign ? .infinity : nil, alignment: .leading)
                .background(redesign ? AnyShapeStyle(palette.surface) : AnyShapeStyle(Color.clear),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            HStack(spacing: 8) {
                if redesign { Image(systemName: "link").foregroundStyle(DowntifyStyle.secondaryText) }
                TextField("https://…", text: $link)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityLabel("Link to add to Library")
                Button("Request", systemImage: "arrow.down.to.line") { Task { await submitLink() } }
                    .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || serverDownloads.isRefreshing || submittingLink)
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, redesign ? 12 : 0)
            .background(redesign ? AnyShapeStyle(palette.elevated) : AnyShapeStyle(Color.clear),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.top, 4)
            Text("Library Requests are managed by the server. This paired device can view requests and submit links.")
                .downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText)
        }
        .padding(redesign ? 0 : 16)
        .background(redesign ? AnyShapeStyle(Color.clear) : AnyShapeStyle(palette.surface),
                    in: RoundedRectangle(cornerRadius: palette.theme.map { CGFloat($0.cardCornerRadius) } ?? 20))
    }

    private var catalogDownloadActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Find music to add to your Library")
                .downtifyFont(.headline)
            HStack(spacing: 8) {
                TextField("Song or album", text: $catalogQuery)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityLabel("Search catalog to add to Library")
                Button("Search", systemImage: "magnifyingglass") {
                    selectedCatalogSongs.removeAll()
                    catalog.search(catalogQuery)
                }
                .disabled(catalogQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || catalog.isLibraryOnly != false)
                .frame(minHeight: 44)
            }
            if catalog.isLibraryOnly == true {
                Text("Adding to Library is unavailable in library-only mode.")
                    .downtifyFont(.footnote).foregroundStyle(DowntifyStyle.secondaryText)
            } else {
                let songs = catalogSongs
                if !songs.isEmpty {
                    ForEach(songs) { song in
                        HStack(spacing: 8) {
                            Button {
                                if selectedCatalogSongs.contains(song.id) { selectedCatalogSongs.remove(song.id) }
                                else { selectedCatalogSongs.insert(song.id) }
                            } label: {
                                Image(systemName: selectedCatalogSongs.contains(song.id) ? "checkmark.circle.fill" : "circle")
                                    .downtifyFont(.title3)
                            }
                            .disabled(!canRequest(rowState(song)))
                            .accessibilityLabel(selectedCatalogSongs.contains(song.id) ? String(localized: "Deselect \(song.title)") : String(localized: "Select \(song.title)"))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title).font(.subheadline.weight(.medium)).lineLimit(2)
                                Text(song.artists.joined(separator: ", ")).downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText)
                            }
                            Spacer(minLength: 4)
                            MediaActionButton(presentation: .library(rowState(song), itemTitle: song.title)) {
                                Task { await serverDownloads.request(song: song) }
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .disabled(catalog.isLibraryOnly != false || !canRequest(rowState(song)))
                        }
                        .padding(.vertical, 3)
                        if case .failed(let message) = serverDownloads.actionState(for: song) {
                            Text(message).downtifyFont(.caption).foregroundStyle(DowntifyStyle.error)
                        }
                    }
                    if selectedCatalogSongs.count > 1 {
                        Button(String(localized: "Add Selected to Library"), systemImage: "plus.circle") {
                            let selected = songs.filter { selectedCatalogSongs.contains($0.id) && canRequest(rowState($0)) }
                            Task { await serverDownloads.requestBatch(songs: selected) }
                        }
                        .disabled(catalog.isLibraryOnly != false || !songs.contains {
                            selectedCatalogSongs.contains($0.id) && canRequest(rowState($0))
                        })
                    }
                }
                ForEach(catalogAlbums) { album in
                    if let url = album.url, ServerDownloadQueue.isYouTubeMusicAlbumURL(url) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(album.title).font(.subheadline.weight(.medium)).lineLimit(2)
                                Text(album.artist).downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText)
                            }
                            Spacer()
                            MediaActionButton(presentation: .library(serverDownloads.actionState(forAlbumURL: url), itemTitle: album.title)) {
                                if let confirmation = AlbumAddConfirmation.make(albumTitle: album.title, trackCount: nil) {
                                    pendingAlbumAdd = PendingAlbumAdd(url: url, resolved: nil, confirmation: confirmation)
                                } else {
                                    Task { await serverDownloads.requestAlbum(url: url) }
                                }
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .disabled(catalog.isLibraryOnly != false || !canRequest(serverDownloads.actionState(forAlbumURL: url)))
                        }
                        if case .failed(let message) = serverDownloads.actionState(forAlbumURL: url) {
                            Text(message).downtifyFont(.caption).foregroundStyle(DowntifyStyle.error)
                        }
                    }
                }
                if songs.isEmpty, catalogAlbums.isEmpty, !catalogQuery.isEmpty {
                    switch catalog.searchSongsState {
                    case .loading: ProgressView("Searching catalog…")
                    case .failed(let message), .unavailable(let message): Text(message).downtifyFont(.footnote).foregroundStyle(DowntifyStyle.secondaryText)
                    default: EmptyView()
                    }
                }
            }
            if !selectedCatalogSongs.isEmpty {
                Button("Clear selection") { selectedCatalogSongs.removeAll() }
                    .downtifyFont(.caption)
            }
        }
        .padding(12)
        .background(redesign ? AnyShapeStyle(palette.surface) : AnyShapeStyle(palette.background.opacity(0.45)),
                    in: RoundedRectangle(cornerRadius: redesign ? 12 : 14, style: .continuous))
    }

    private var catalogSongs: [CatalogSong] {
        switch catalog.searchSongsState {
        case .loaded(let songs), .partial(let songs, _): songs
        default: []
        }
    }

    private var catalogAlbums: [CatalogAlbum] {
        switch catalog.searchAlbumsState {
        case .loaded(let albums), .partial(let albums, _): albums
        default: []
        }
    }

    private func canRequest(_ state: ServerDownloadActionState) -> Bool {
        switch state {
        case .idle, .failed: true
        case .submitting, .queued, .accepted, .partiallyAccepted, .outcomeUnknown: false
        }
    }

    private func localStatus(_ item: OfflineDownload) -> String {
        if case .cancelled = item.state { return String(localized: "Cancelled") }
        return MediaActionPresentation.device(DeviceSaveState(track: item.track, record: item), itemTitle: item.track.title).title
    }

    @MainActor private func load() async {
        guard session == nil else { return }
        session = try? await connection.restoreSession()
        await refreshQueue()
    }

    @MainActor private func refreshQueue() async {
        guard await activeSession() != nil else { return }
        await serverDownloads.refreshQueue()
    }

    @MainActor private func submitLink() async {
        guard !submittingLink else { return }
        submittingLink = true
        defer { submittingLink = false }
        guard let session = await activeSession() else {
            requestMessage = "Reconnect to add to your Library."
            return
        }
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else {
            requestMessage = "Enter a complete HTTP or HTTPS link."
            return
        }
        do {
            _ = try await queue.requestTrack(link: url, session: session)
            link = ""
            await refreshQueue()
            requestMessage = "Added to Library requests. The item will appear after library sync."
        } catch {
            requestMessage = "Could not add this to your Library. Check the link and connection."
        }
    }

    @MainActor private func activeSession() async -> DeviceSession? {
        if let session { return session }
        guard let restored = try? await connection.restoreSession() else { return nil }
        session = restored
        return restored
    }
}

private enum TrashTab: String, CaseIterable, Identifiable {
    case trash = "Trash"
    case exclusions = "Expired"
    var id: Self { self }
}

/// Admin-only trash recovery surface. The server capability is checked on each pairing; the role
/// gate here is an additional client guard, while the server authorizes every request again.
struct AdminTrashView: View {
    let connection: ConnectionService
    let role: String?
    let pairingID: String
    @Environment(\.downtifyPalette) private var palette
    @State private var capability: TrashCapabilityDTO?
    @State private var items: [TrashItemDTO] = []
    @State private var totalItems = 0
    @State private var exclusions: [TrashItemDTO] = []
    @State private var tab: TrashTab = .trash
    @State private var search = ""
    @State private var loading = true
    @State private var loadingMore = false
    @State private var busyID: String?
    @State private var alert: TrashAlert?
    @State private var showingAllowConfirmation: TrashItemDTO?

    private var isAdmin: Bool { role?.lowercased() == "admin" }
    private var canManage: Bool { isAdmin && capability?.available == true }
    private var visibleItems: [TrashItemDTO] {
        (tab == .trash ? items : exclusions).filter { item in
            search.isEmpty || [item.metadata.title, item.metadata.artist, item.file].compactMap { $0 }
                .joined(separator: " ").localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        Group {
            if !isAdmin {
                DowntifyUnavailableView("Administrator access required", systemImage: "lock", description: Text("Music trash is available only to administrator accounts."))
            } else if loading && capability == nil {
                ProgressView("Checking music trash access…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Checking music trash access")
            } else if !canManage {
                DowntifyUnavailableView("Music trash unavailable", systemImage: "trash.slash", description: Text("This server has not enabled music trash, or this pairing cannot manage it."))
            } else {
                List {
                    Picker("Trash category", selection: $tab) {
                        ForEach(TrashTab.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Trash category")
                    TextField("Search music trash", text: $search)
                        .accessibilityLabel("Search music trash")
                    Section {
                        if loading && visibleItems.isEmpty {
                            ProgressView("Loading music trash…").frame(maxWidth: .infinity)
                        } else if let alert, visibleItems.isEmpty {
                            DowntifyUnavailableView("Could not load music trash", systemImage: "exclamationmark.triangle", description: Text(alert.message))
                            Button("Try again") { Task { await reload() } }
                        } else if visibleItems.isEmpty {
                            ContentUnavailableView(tab == .trash ? String(localized: "Trash is empty") : String(localized: "No expired songs"), systemImage: tab == .trash ? "trash" : "checkmark.circle", description: Text(tab == .trash ? String(localized: "Songs moved to trash will appear here.") : String(localized: "Expired songs that automatic downloads still skip appear here.")))
                        } else {
                            ForEach(visibleItems) { item in itemRow(item) }
                        }
                    } header: {
                        Text(tab == .trash ? String(localized: "In trash · \(Int(totalItems))") : String(localized: "Expired · \(Int(exclusions.count))"))
                    } footer: {
                        if let days = capability?.retentionDays, tab == .trash {
                            Text("Songs are retained for up to \(days) days. The server performs file moves in the background.")
                        }
                    }
                    if tab == .trash, items.count < totalItems {
                        Button { Task { await loadMore() } } label: {
                            HStack {
                                Spacer()
                                if loadingMore { ProgressView().accessibilityLabel("Loading more trash items") }
                                else { Text("Load more") }
                                Spacer()
                            }
                            .frame(minHeight: 44)
                        }
                        .disabled(loadingMore)
                    }
                }
                .refreshable { await reload() }
                .overlay(alignment: .top) {
                    if let alert, !visibleItems.isEmpty {
                        Label(alert.message, systemImage: "exclamationmark.triangle")
                            .downtifyFont(.footnote).padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                }
            }
        }
        .navigationTitle("Music Trash")
        .background(palette.background)
        .downtifyScrollEndClearance()
        .task(id: "\(pairingID):\(search)") {
            if !search.isEmpty {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
            }
            await reload()
        }
        .confirmationDialog("Allow downloads again?", isPresented: Binding(get: { showingAllowConfirmation != nil }, set: { if !$0 { showingAllowConfirmation = nil } }), titleVisibility: .visible) {
            Button("Allow downloads", role: .destructive) {
                if let item = showingAllowConfirmation { Task { await mutate(item, action: .allowDownload) } }
                showingAllowConfirmation = nil
            }
            Button("Cancel", role: .cancel) { showingAllowConfirmation = nil }
        } message: {
            Text("Automatic downloads will be allowed to retrieve this song again.")
        }
        .alert(item: $alert) { value in
            Alert(title: Text(value.title), message: Text(value.message), dismissButton: .default(Text("OK")))
        }
    }

    @ViewBuilder private func itemRow(_ item: TrashItemDTO) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.metadata.title?.isEmpty == false ? item.metadata.title! : URL(fileURLWithPath: item.file).lastPathComponent)
                .downtifyFont(.headline)
            HStack {
                Text([item.metadata.artist, item.metadata.codec?.uppercased(), item.state.replacingOccurrences(of: "_", with: " ")]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                Spacer()
                if let expiry = item.expiresAt, tab == .trash {
                    Text(Date(timeIntervalSince1970: expiry), style: .date).downtifyFont(.caption)
                }
            }.downtifyFont(.caption).foregroundStyle(.secondary)
            if let error = item.error, !error.isEmpty { Text(error).downtifyFont(.caption).foregroundStyle(.red) }
            HStack {
                if tab == .trash {
                    Button("Restore") { Task { await mutate(item, action: .restore) } }
                        .disabled(busyID != nil)
                    if item.state == "error" {
                        Button("Try again") { Task { await mutate(item, action: .retry) } }
                            .disabled(busyID != nil)
                    }
                } else {
                    Button("Allow downloads") { showingAllowConfirmation = item }
                        .disabled(busyID != nil)
                }
                if busyID == item.id { ProgressView().accessibilityLabel("Working on \(item.metadata.title ?? "song")") }
            }
            .buttonStyle(.downtifyBordered)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }

    private enum Mutation { case restore, retry, allowDownload }
    private func reload() async {
        guard isAdmin else { capability = nil; items = []; exclusions = []; loading = false; return }
        let requestedSearch = search
        loading = true
        alert = nil
        do {
            guard let session = try await connection.restoreSession(), session.role?.lowercased() == "admin" else {
                capability = nil; items = []; exclusions = []; loading = false; return
            }
            let api = TrashAPI()
            let found = try await api.capabilities(session: session)
            try Task.checkCancellation()
            guard try await connection.restoreSession() == session else {
                capability = nil; items = []; totalItems = 0; exclusions = []; loading = false; return
            }
            capability = found
            guard found.available else { items = []; totalItems = 0; exclusions = []; loading = false; return }
            async let page = api.listing(search: requestedSearch, session: session)
            async let skipped = api.exclusions(session: session)
            let (loadedPage, loadedExclusions) = try await (page, skipped)
            try Task.checkCancellation()
            guard search == requestedSearch else { return }
            guard try await connection.restoreSession() == session else {
                capability = nil; items = []; totalItems = 0; exclusions = []; loading = false; return
            }
            items = loadedPage.items
            totalItems = loadedPage.total
            exclusions = loadedExclusions
        } catch {
            if error is CancellationError { return }
            if shouldDisableTrash(for: error) { capability = nil; items = []; totalItems = 0; exclusions = [] }
            alert = TrashAlert(title: "Music trash could not be refreshed", message: message(for: error))
        }
        loading = false
    }
    private func loadMore() async {
        guard canManage, !loadingMore, let session = try? await connection.restoreSession(),
              session.role?.lowercased() == "admin" else { return }
        let requestedSearch = search
        loadingMore = true
        defer { loadingMore = false }
        do {
            let page = try await TrashAPI().listing(offset: items.count, search: requestedSearch, session: session)
            try Task.checkCancellation()
            guard search == requestedSearch, try await connection.restoreSession() == session else { return }
            let knownIDs = Set(items.map(\.id))
            items.append(contentsOf: page.items.filter { !knownIDs.contains($0.id) })
            totalItems = page.total
        } catch {
            if error is CancellationError { return }
            if shouldDisableTrash(for: error) { capability = nil; items = []; totalItems = 0; exclusions = [] }
            alert = TrashAlert(title: "More trash items could not be loaded", message: message(for: error))
        }
    }
    private func mutate(_ item: TrashItemDTO, action: Mutation) async {
        guard canManage, let session = try? await connection.restoreSession(),
              session.role?.lowercased() == "admin" else { capability = nil; return }
        busyID = item.id
        do {
            let api = TrashAPI()
            switch action {
            case .restore: try await api.restore(ids: [item.id], session: session)
            case .retry: try await api.retry(ids: [item.id], session: session)
            case .allowDownload: try await api.allowDownload(ids: [item.id], session: session)
            }
            guard try await connection.restoreSession() == session else { busyID = nil; capability = nil; return }
            alert = TrashAlert(title: "Request submitted", message: "The server accepted the request. Refresh to check its latest status.")
            await reload()
        } catch {
            if shouldDisableTrash(for: error) { capability = nil; items = []; totalItems = 0; exclusions = [] }
            alert = TrashAlert(title: "Request could not be completed", message: message(for: error))
        }
        busyID = nil
    }
    private func shouldDisableTrash(for error: Error) -> Bool {
        if case TrashAPIError.httpStatus(403, _) = error { return true }
        if case TrashAPIError.httpStatus(404, _) = error { return true }
        if case TrashAPIError.httpStatus(503, _) = error { return true }
        if case APIError.httpStatus(403, _) = error { return true }
        if case APIError.httpStatus(404, _) = error { return true }
        if case APIError.httpStatus(503, _) = error { return true }
        if case ConnectionError.differentServer = error { return true }
        return false
    }
    private func message(for error: Error) -> LocalizedStringKey {
        if case let TrashAPIError.httpStatus(status, code) = error {
            if status == 403 { return "Administrator access changed. Music trash is now hidden." }
            if status == 404 { return "This server does not support music trash." }
            if status == 503 { return "Music trash is disabled on this server." }
            if status == 409 { return "The server could not complete this request (\(code ?? "conflict")). Nothing was changed." }
        }
        if case APIError.httpStatus(403, _) = error { return "Administrator access changed. Music trash is now hidden." }
        if case APIError.httpStatus(404, _) = error { return "This server does not support music trash." }
        if case APIError.httpStatus(503, _) = error { return "Music trash is disabled on this server." }
        if case ConnectionError.differentServer = error { return "The saved address now points to a different server. Reconnect before managing trash." }
        if case APIError.insecureTransportConsentRequired = error { return "Reconnect and acknowledge the server's insecure HTTP connection before using administrator actions." }
        return "Check your connection and try again. The server may have kept the song unchanged."
    }
}

private struct TrashAlert: Identifiable {
    let id = UUID()
    let title: LocalizedStringKey
    let message: LocalizedStringKey
}

struct MoveToTrashConfirmationView: View {
    let track: LibraryTrack
    let connection: ConnectionService
    let onSubmitted: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var preview: TrashPreviewDTO?
    @State private var loading = true
    @State private var submitting = false
    @State private var errorMessage: LocalizedStringKey?
    @State private var submittedCount: Int?

    var body: some View {
        List {
            if loading {
                ProgressView("Checking files on the server…").accessibilityLabel("Checking which files will move to trash")
            } else if let errorMessage {
                DowntifyUnavailableView("Could not prepare trash request", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                Button("Try again") { Task { await preparePreview() } }
            } else if let preview {
                Section("Files the server will move") {
                    ForEach(preview.items) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.metadata.title ?? track.displayTitle).downtifyFont(.headline)
                            Text([item.metadata.artist, item.metadata.codec?.uppercased()].compactMap { $0 }.joined(separator: " · "))
                                .downtifyFont(.subheadline).foregroundStyle(.secondary)
                            Text(item.file).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if preview.items.isEmpty {
                        Text("The server found no files to move.").foregroundStyle(.secondary)
                    }
                }
                Section {
                    Text("After confirmation, the server starts the move in the background. Songs leave your library after the next successful sync and can be restored before retention expires.")
                        .downtifyFont(.footnote).foregroundStyle(.secondary)
                }
            }
            if let submittedCount {
                Section {
                    Label("\(submittedCount) song request(s) accepted", systemImage: "checkmark.circle")
                    Text("The files may still be moving. The library updates after sync.").downtifyFont(.footnote).foregroundStyle(.secondary)
                    Button("Done") { dismiss() }
                }
            }
        }
        .navigationTitle("Move to Trash")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(submitting) }
            if let preview, submittedCount == nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move to Trash", role: .destructive) { Task { await confirm(preview) } }
                        .disabled(loading || submitting || preview.items.isEmpty)
                }
            }
        }
        .task(id: track.id) { await preparePreview() }
        .alert("Trash request failed", isPresented: Binding(get: { errorMessage != nil && !loading }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: { if let errorMessage { Text(errorMessage) } }
    }

    @MainActor private func preparePreview() async {
        loading = true
        preview = nil
        errorMessage = nil
        do {
            guard let session = try await connection.restoreSession(), session.role?.lowercased() == "admin" else {
                throw APIError.httpStatus(403, retryAfter: nil)
            }
            let api = TrashAPI()
            let capability = try await api.capabilities(session: session)
            guard capability.available else { throw APIError.httpStatus(503, retryAfter: nil) }
            let (_, result) = try await api.preview(trackIDs: [track.id], session: session)
            guard try await connection.restoreSession() == session else { throw CancellationError() }
            preview = result
            if result.items.isEmpty { errorMessage = "The server found no matching files. Nothing was changed." }
        } catch {
            errorMessage = failureMessage(error)
        }
        loading = false
    }

    @MainActor private func confirm(_ preview: TrashPreviewDTO) async {
        submitting = true
        do {
            guard let session = try await connection.restoreSession(), session.role?.lowercased() == "admin" else {
                throw APIError.httpStatus(403, retryAfter: nil)
            }
            let ids = try await TrashAPI().confirm(preview.confirmation, session: session)
            guard try await connection.restoreSession() == session else { throw CancellationError() }
            submittedCount = ids.count
            await onSubmitted()
        } catch {
            errorMessage = failureMessage(error)
        }
        submitting = false
    }

    private func failureMessage(_ error: Error) -> LocalizedStringKey {
        if case let TrashAPIError.httpStatus(status, code) = error {
            if status == 403 { return "Administrator access is no longer available. Nothing was moved." }
            if status == 404 { return "This server does not support music trash. Nothing was moved." }
            if status == 503 { return "Music trash is disabled or unavailable. Nothing was moved." }
            if status == 409 { return "The server could not confirm this request (\(code ?? "conflict")). Nothing was moved." }
        }
        if case APIError.httpStatus(403, _) = error { return "Administrator access is no longer available. Nothing was moved." }
        if case APIError.httpStatus(404, _) = error { return "This server does not support music trash. Nothing was moved." }
        if case APIError.httpStatus(503, _) = error { return "Music trash is disabled or unavailable. Nothing was moved." }
        if case APIError.insecureTransportConsentRequired = error { return "Reconnect and acknowledge insecure HTTP before sending administrator requests." }
        if case ConnectionError.differentServer = error { return "The saved address now points to another server. Nothing was moved." }
        if case APIError.httpStatus(409, _) = error { return "The server could not confirm this request. Refresh the library and try again; nothing was moved." }
        return "The request could not be completed. Check the connection and try again."
    }
}

private struct DownloadGroupReference: Hashable {
    let kind: DownloadGroup.Kind
    let id: String
    let title: String
}
