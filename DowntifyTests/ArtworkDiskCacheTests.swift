import UIKit
import XCTest
@testable import Downtify

final class ArtworkDiskCacheTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appending(path: "ArtworkDiskCacheTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    func testStoresAndReturnsImagesPerNamespace() async {
        let cache = ArtworkDiskCache(directory: directory)
        let png = Self.png()
        await cache.store(png, for: "track:1:150", namespace: "server-a")

        let hit = await cache.entry(for: "track:1:150", namespace: "server-a")
        XCTAssertEqual(hit?.data, png)
        XCTAssertEqual(hit?.isStale, false)
        let otherServer = await cache.entry(for: "track:1:150", namespace: "server-b")
        XCTAssertNil(otherServer, "covers never cross servers")
    }

    func testRejectsAndRemovesUndecodableData() async throws {
        let cache = ArtworkDiskCache(directory: directory)
        await cache.store(Data("not an image".utf8), for: "bad", namespace: "s")
        let rejected = await cache.entry(for: "bad", namespace: "s")
        XCTAssertNil(rejected)

        // A file corrupted on disk after it was saved is dropped on read.
        await cache.store(Self.png(), for: "good", namespace: "s")
        let file = try XCTUnwrap(Self.files(in: directory).first)
        try Data([0, 1, 2]).write(to: file)
        let corrupt = await cache.entry(for: "good", namespace: "s")
        XCTAssertNil(corrupt)
        XCTAssertTrue(Self.files(in: directory).isEmpty)
    }

    func testOldEntriesAreStaleButStillReturned() async {
        let cache = ArtworkDiskCache(directory: directory, maxAge: 60)
        await cache.store(Self.png(), for: "k", namespace: "s")
        let later = await cache.entry(for: "k", namespace: "s", now: Date().addingTimeInterval(3_600))
        XCTAssertNotNil(later?.data)
        XCTAssertEqual(later?.isStale, true)
    }

    func testTrimRemovesLeastRecentlyUsedFirst() async throws {
        let cache = ArtworkDiskCache(directory: directory, fileLimit: 2)
        await cache.store(Self.png(), for: "old", namespace: "s")
        await cache.store(Self.png(), for: "middle", namespace: "s")
        await cache.store(Self.png(), for: "new", namespace: "s")
        // Reading "old" makes it recent; "middle" is now the least recently used.
        _ = await cache.entry(for: "old", namespace: "s", now: Date().addingTimeInterval(10))
        _ = await cache.entry(for: "new", namespace: "s", now: Date().addingTimeInterval(20))
        await cache.trim()

        let old = await cache.entry(for: "old", namespace: "s")
        let middle = await cache.entry(for: "middle", namespace: "s")
        let new = await cache.entry(for: "new", namespace: "s")
        XCTAssertNotNil(old)
        XCTAssertNil(middle)
        XCTAssertNotNil(new)
    }

    func testRemoveAllDeletesEverything() async throws {
        let cache = ArtworkDiskCache(directory: directory)
        await cache.store(Self.png(), for: "k", namespace: "s")
        try await cache.removeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        let gone = await cache.entry(for: "k", namespace: "s")
        XCTAssertNil(gone)
    }

    private static func png() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
    }

    private static func files(in directory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        return enumerator.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }
}
