import CryptoKit
import SwiftUI
import UIKit

/// Artwork the app has already shown, kept on disk so it is there on later visits, after relaunch and offline (#163).
/// Bounded by size and file count; the least recently shown images are removed first. Entries are grouped by
/// namespace (the server ID, or `remote` for public cover URLs) so one server's covers never appear for another.
/// Lives under Caches, so iOS may also purge it; "Clear App Cache and Saved Data" removes it.
actor ArtworkDiskCache {
    static let shared: ArtworkDiskCache = {
        #if DEBUG
        // Harness runs start empty each launch, like the harness's other caches.
        if let harness = DebugHarness.current {
            return ArtworkDiskCache(directory: harness.cachesDirectory.appending(path: "Artwork", directoryHint: .isDirectory))
        }
        #endif
        return ArtworkDiskCache()
    }()

    struct Entry: Sendable {
        let data: Data
        /// Fetched longer ago than `maxAge`: show it, and refresh when the server can be reached.
        let isStale: Bool
    }

    let directory: URL
    private let byteLimit: Int64
    private let fileLimit: Int
    private let maxAge: TimeInterval
    private let fileManager = FileManager.default
    private var writesSinceTrim = 0

    init(directory: URL = URL.cachesDirectory.appending(path: "Artwork", directoryHint: .isDirectory),
         byteLimit: Int64 = 150 * 1024 * 1024, fileLimit: Int = 5_000, maxAge: TimeInterval = 7 * 24 * 60 * 60) {
        self.directory = directory
        self.byteLimit = byteLimit
        self.fileLimit = fileLimit
        self.maxAge = maxAge
    }

    func entry(for key: String, namespace: String, now: Date = Date()) -> Entry? {
        let url = fileURL(key: key, namespace: namespace)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        guard UIImage(data: data) != nil else {
            // Corrupt or truncated: drop it and treat as missing.
            try? fileManager.removeItem(at: url)
            return nil
        }
        let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
        // Reading counts as use for eviction; the creation date keeps the fetch time.
        try? fileManager.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        return Entry(data: data, isStale: now.timeIntervalSince(created) > maxAge)
    }

    func store(_ data: Data, for key: String, namespace: String) {
        guard !data.isEmpty, UIImage(data: data) != nil else { return }
        let url = fileURL(key: key, namespace: namespace)
        do {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Replace rather than overwrite so the creation date records this fetch.
            try? fileManager.removeItem(at: url)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return
        }
        writesSinceTrim += 1
        if writesSinceTrim >= 20 { trim() }
    }

    func removeAll() throws {
        writesSinceTrim = 0
        guard fileManager.fileExists(atPath: directory.path) else { return }
        try fileManager.removeItem(at: directory)
    }

    /// Removes least recently used files until the cache is within its limits.
    func trim() {
        writesSinceTrim = 0
        let keys: [URLResourceKey] = [.contentModificationDateKey, .totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let enumerator = fileManager.enumerator(at: directory, includingPropertiesForKeys: keys) else { return }
        var files: [(url: URL, used: Date, size: Int64)] = []
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            files.append((url, values.contentModificationDate ?? .distantPast, Int64(values.totalFileAllocatedSize ?? 0)))
        }
        var total = files.reduce(0) { $0 + $1.size }
        var count = files.count
        for file in files.sorted(by: { $0.used < $1.used }) where total > byteLimit || count > fileLimit {
            guard (try? fileManager.removeItem(at: file.url)) != nil else { continue }
            total -= file.size
            count -= 1
        }
    }

    private func fileURL(key: String, namespace: String) -> URL {
        directory.appending(path: Self.hash(namespace), directoryHint: .isDirectory)
            .appending(path: Self.hash(key), directoryHint: .notDirectory)
    }

    private static func hash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Public cover images (catalog, charts, podcasts) from their https URLs, through the disk cache. These hosts are
/// third parties: requests carry no cookies, credentials or server token.
@MainActor
final class RemoteArtworkLoader {
    static let shared = RemoteArtworkLoader()
    static let namespace = "remote"

    private let disk: ArtworkDiskCache
    private let session: URLSession
    private let memory = NSCache<NSURL, UIImage>()

    init(disk: ArtworkDiskCache = .shared, session: URLSession? = nil) {
        self.disk = disk
        self.session = session ?? {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpShouldSetCookies = false
            configuration.httpCookieStorage = nil
            configuration.urlCredentialStorage = nil
            configuration.urlCache = nil
            configuration.timeoutIntervalForRequest = 20
            return URLSession(configuration: configuration)
        }()
        memory.countLimit = 300
    }

    func cachedImage(for url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    /// The saved image when there is one; a stale one is still returned when a refresh fails.
    func image(for url: URL) async -> UIImage? {
        guard url.scheme?.lowercased() == "https" else { return nil }
        if let image = memory.object(forKey: url as NSURL) { return image }
        let key = url.absoluteString
        let saved = await disk.entry(for: key, namespace: Self.namespace)
        if let saved, !saved.isStale, let image = UIImage(data: saved.data) {
            memory.setObject(image, forKey: url as NSURL)
            return image
        }
        if let (data, response) = try? await session.data(from: url),
           (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true,
           let image = UIImage(data: data) {
            await disk.store(data, for: key, namespace: Self.namespace)
            memory.setObject(image, forKey: url as NSURL)
            return image
        }
        guard let saved, let image = UIImage(data: saved.data) else { return nil }
        memory.setObject(image, forKey: url as NSURL)
        return image
    }

    func removeAll() { memory.removeAllObjects() }
}

/// Drop-in for `AsyncImage` that keeps what it has shown (#163).
struct CachedAsyncImage<Content: View>: View {
    let url: URL?
    private let content: (AsyncImagePhase) -> Content
    /// What the last load produced, for the URL it was for; a different URL starts from empty.
    @State private var result: (url: URL, image: UIImage?)?

    init(url: URL?, @ViewBuilder content: @escaping (AsyncImagePhase) -> Content) {
        self.url = url
        self.content = content
    }

    init<I: View, P: View>(url: URL?, @ViewBuilder content: @escaping (Image) -> I,
                           @ViewBuilder placeholder: @escaping () -> P) where Content == _ConditionalContent<I, P> {
        self.init(url: url) { phase in
            if let image = phase.image { content(image) } else { placeholder() }
        }
    }

    var body: some View {
        content(currentPhase)
            .task(id: url) {
                guard let url, result?.url != url else { return }
                if RemoteArtworkLoader.shared.cachedImage(for: url) != nil { return }
                let image = await RemoteArtworkLoader.shared.image(for: url)
                guard !Task.isCancelled else { return }
                result = (url, image)
            }
    }

    /// An image already in memory shows on the first frame, so lists do not flash placeholders.
    private var currentPhase: AsyncImagePhase {
        guard let url else { return .empty }
        if let image = RemoteArtworkLoader.shared.cachedImage(for: url) { return .success(Image(uiImage: image)) }
        guard let result, result.url == url else { return .empty }
        if let image = result.image { return .success(Image(uiImage: image)) }
        return .failure(URLError(.resourceUnavailable))
    }
}
