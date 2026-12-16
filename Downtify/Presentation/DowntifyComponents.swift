import SwiftUI
import UIKit

/// Purple gradient heart used for Liked Songs, matching the familiar streaming-app tile.
struct LikedSongsArtwork: View {
    let size: CGFloat
    @Environment(\.downtifyPalette) private var palette

    var body: some View {
        RoundedRectangle(cornerRadius: max(4, size * 0.04), style: .continuous)
            .fill(LinearGradient(colors: [palette.color("likedSongsStart", default: palette.brand),
                                          palette.color("likedSongsEnd", default: palette.accent)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                Image(systemName: "heart.fill")
                    .font(.system(size: size * 0.36, weight: .bold))
                    .foregroundStyle(palette.color("likedSongsSymbol", default: palette.onBrand))
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct LibraryEntryArtwork: View {
    let entry: LibraryBrowseEntry
    let size: CGFloat
    @Environment(\.downtifyPalette) private var palette

    private var isArtist: Bool { if case .artist = entry.context { true } else { false } }

    var body: some View {
        Group {
            if case .liked = entry.context {
                LikedSongsArtwork(size: size)
            } else if entry.artwork != nil || entry.playlistCover?.isEmpty == false {
                TrackArtwork(track: entry.artwork, size: size, playlistCover: entry.playlistCover)
                    .clipShape(isArtist ? AnyShape(Circle()) : AnyShape(Rectangle()))
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.32))
                    .foregroundStyle(DowntifyStyle.secondaryText)
                    .frame(width: size, height: size)
                    .background(palette.elevated, in: isArtist ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 4)))
            }
        }
        .accessibilityHidden(true)
    }

    private var symbol: String {
        switch entry.context {
        case .artist: "music.mic"
        case .album: "opticaldisc"
        case .playlist: "music.note.list"
        case .liked: "heart.fill"
        }
    }
}

extension LibraryBrowseEntry {
    var isArtist: Bool { if case .artist = context { true } else { false } }

    /// "Album · Artist", "Playlist · Owner", "Artist" — the kind of item and who made it.
    var kindSubtitle: String {
        let songs = count == 1 ? String(localized: "1 song") : String(localized: "\(count) songs")
        switch context {
        case .album: return artist.isEmpty ? String(localized: "Album") : String(localized: "Album · \(artist)")
        case .artist: return String(localized: "Artist")
        case .playlist: return artist.isEmpty ? String(localized: "Playlist · \(songs)") : String(localized: "Playlist · \(artist)")
        case .liked: return String(localized: "Playlist · \(songs)")
        }
    }
}

/// One row of the Your Library list: artwork, title and "kind · owner".
struct LibraryListRow: View {
    let entry: LibraryBrowseEntry
    var isPinned = false
    var isOnDevice = false
    @Environment(\.downtifyPalette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            LibraryEntryArtwork(entry: entry, size: 60)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if isPinned {
                        Image(systemName: "pin.fill").downtifyFont(.caption2).foregroundStyle(palette.accent)
                            .accessibilityLabel("Pinned")
                    }
                    if isOnDevice {
                        Image(systemName: "arrow.down.circle.fill").downtifyFont(.caption).foregroundStyle(palette.accent)
                            .accessibilityLabel("On this device")
                    }
                    Text(entry.kindSubtitle)
                        .downtifyFont(.subheadline)
                        .foregroundStyle(DowntifyStyle.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Remote cover image (https only) with a symbol placeholder; square or round.
struct CatalogCoverImage: View {
    let imageURL: String?
    var size: CGFloat
    var round = false
    var symbol = "music.note"
    @Environment(\.downtifyPalette) private var palette

    private var url: URL? {
        guard let imageURL, let url = URL(string: imageURL), url.scheme?.lowercased() == "https" else { return nil }
        return url
    }

    var body: some View {
        CachedAsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.3))
                    .foregroundStyle(DowntifyStyle.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(palette.elevated)
            }
        }
        .frame(width: size, height: size)
        .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: max(4, size * 0.04), style: .continuous)))
        .accessibilityHidden(true)
    }
}

/// Card for catalog results that carry a remote cover URL (charts, suggestions, collections).
struct RemoteArtworkCard: View {
    let title: String
    let subtitle: String
    let imageURL: String?
    var round = false
    var symbol = "music.note"
    var size: CGFloat = 140

    var body: some View {
        VStack(alignment: round ? .center : .leading, spacing: 6) {
            CatalogCoverImage(imageURL: imageURL, size: size, round: round, symbol: symbol)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .downtifyFont(.caption)
                    .foregroundStyle(DowntifyStyle.secondaryText)
                    .lineLimit(2)
            }
        }
        .frame(width: size, alignment: round ? .center : .leading)
        .multilineTextAlignment(round ? .center : .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct ArtworkTintModifier: ViewModifier {
    let track: LibraryTrack?
    @Binding var tint: Color?
    @EnvironmentObject private var artwork: ArtworkLoader
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.task(id: track?.id) {
            guard let track else { tint = nil; return }
            if let cached = artwork.cachedTint(for: track) { tint = cached; return }
            let loaded = await artwork.tint(for: track)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { tint = loaded }
        }
    }
}

extension View {
    /// Loads the cover color of `track` into `tint`; nil while loading or when the track has no cover.
    func artworkTint(for track: LibraryTrack?, into tint: Binding<Color?>) -> some View {
        modifier(ArtworkTintModifier(track: track, tint: tint))
    }
}

/// Square card for horizontally scrolling shelves; artists get a round image and centered text.
struct ShelfCard: View {
    let entry: LibraryBrowseEntry
    var size: CGFloat = 148

    var body: some View {
        VStack(alignment: entry.isArtist ? .center : .leading, spacing: 6) {
            LibraryEntryArtwork(entry: entry, size: size)
            Text(entry.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text(entry.isArtist ? String(localized: "Artist") : (entry.artist.isEmpty ? entry.kindSubtitle : entry.artist))
                .downtifyFont(.caption)
                .foregroundStyle(DowntifyStyle.secondaryText)
                .lineLimit(2)
        }
        .frame(width: size, alignment: entry.isArtist ? .center : .leading)
        .multilineTextAlignment(entry.isArtist ? .center : .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Large circular play/pause button in the brand color, used on collection pages.
struct DowntifyPlayButton: View {
    var isPlaying = false
    var size: CGFloat = 56
    let action: () -> Void
    @Environment(\.downtifyPalette) private var palette

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: size * 0.38, weight: .bold))
                .foregroundStyle(palette.onBrand)
                .offset(x: isPlaying ? 0 : size * 0.03)
                .frame(width: size, height: size)
                .background(palette.brand, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? String(localized: "Pause") : String(localized: "Play"))
    }
}

/// Rounded filter chip. The selected chip is filled with the theme's brand color.
struct DowntifyChip: View {
    let title: LocalizedStringKey
    var isSelected = false
    let action: () -> Void
    @Environment(\.downtifyPalette) private var palette

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .foregroundStyle(isSelected ? palette.onBrand : Color.primary)
                .background(isSelected ? palette.brand : palette.elevated, in: Capsule())
                .frame(minHeight: DowntifyStyle.minimumControlSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Full-width pill button: brand fill when prominent, outlined otherwise.
struct DowntifyPillButtonStyle: ButtonStyle {
    var prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        PillLabel(configuration: configuration, prominent: prominent)
    }

    private struct PillLabel: View {
        let configuration: Configuration
        let prominent: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.downtifyPalette) private var palette

        var body: some View {
            configuration.label
                .font(.body.weight(.bold))
                .foregroundStyle(prominent ? palette.onBrand : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 52)
                .padding(.horizontal, 16)
                .background {
                    if prominent {
                        Capsule().fill(palette.brand)
                    } else {
                        Capsule().strokeBorder(DowntifyStyle.secondaryText, lineWidth: 1)
                    }
                }
                .contentShape(Capsule())
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

/// Initial-letter avatar for the signed-in user; opens the profile drawer.
struct ProfileAvatar: View {
    let name: String
    var size: CGFloat = 32
    @Environment(\.downtifyPalette) private var palette

    private var initial: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).first.map { String($0).uppercased() } ?? "D"
    }

    private var hue: Double {
        Double(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
    }

    var body: some View {
        Text(initial)
            .font(.system(size: size * 0.46, weight: .bold))
            .foregroundStyle(palette.color("avatarText", default: .black))
            .frame(width: size, height: size)
            // Without `avatarBackground` each name gets its own pastel color.
            .background(palette.color("avatarBackground", default: Color(hue: hue, saturation: 0.5, brightness: 0.9)), in: Circle())
            .accessibilityHidden(true)
    }
}
