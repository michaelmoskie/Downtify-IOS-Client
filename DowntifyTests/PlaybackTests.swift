import AVFoundation
import Foundation
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Downtify

final class PlaybackTests: XCTestCase {
    func testChangingNetworkLimitStartsWaitingWorkAndDoesNotCancelActiveWork() async throws {
        let coordinator = NetworkOperationCoordinator(limit: 1)
        let first = try await coordinator.acquire(priority: .background)
        let secondTask = Task { try await coordinator.acquire(priority: .background) }
        while await coordinator.queuedOperationCount == 0 { await Task.yield() }
        await coordinator.setLimit(2)
        let second = try await secondTask.value
        var snapshot = await coordinator.snapshot()
        XCTAssertEqual(snapshot.active, 2)
        XCTAssertEqual(snapshot.maximum, 2)

        await coordinator.setLimit(1)
        let thirdTask = Task { try await coordinator.acquire(priority: .userFacing) }
        while await coordinator.queuedOperationCount == 0 { await Task.yield() }
        await coordinator.release(first)
        snapshot = await coordinator.snapshot()
        XCTAssertEqual(snapshot.active, 1)
        XCTAssertEqual(snapshot.queued, 1)
        await coordinator.release(second)
        let third = try await thirdTask.value
        await coordinator.release(third)
    }

    func testNetworkCoordinatorPrioritizesForegroundWork() async throws {
        let coordinator = NetworkOperationCoordinator(limit: 1)
        let gate = NetworkTestGate()
        let firstStarted = expectation(description: "first operation started")
        let foregroundStarted = expectation(description: "foreground operation started")
        let backgroundStarted = expectation(description: "background operation started")
        let startOrder = NetworkStartOrder()
        let first = Task {
            try await coordinator.withOperation(priority: .background) {
                firstStarted.fulfill()
                await gate.wait()
            }
        }
        await fulfillment(of: [firstStarted], timeout: 2)
        let background = Task {
            try await coordinator.withOperation(priority: .background) {
                await startOrder.add("background")
                backgroundStarted.fulfill()
            }
        }
        let foreground = Task {
            try await coordinator.withOperation(priority: .userFacing) {
                await startOrder.add("foreground")
                foregroundStarted.fulfill()
            }
        }

        while await coordinator.queuedOperationCount < 2 { await Task.yield() }
        await gate.release()
        await fulfillment(of: [foregroundStarted, backgroundStarted], timeout: 2)
        try await first.value
        try await foreground.value
        try await background.value
        let order = await startOrder.values
        XCTAssertEqual(order, ["foreground", "background"])
    }

    func testNetworkCoordinatorRemovesCancelledQueuedOperation() async throws {
        let coordinator = NetworkOperationCoordinator(limit: 1)
        let gate = NetworkTestGate()
        let started = expectation(description: "operation started")
        let first = Task {
            try await coordinator.withOperation(priority: .background) {
                started.fulfill()
                await gate.wait()
            }
        }
        await fulfillment(of: [started], timeout: 2)
        let cancelled = Task {
            try await coordinator.withOperation(priority: .background) { XCTFail("Cancelled operation ran") }
        }
        while await coordinator.queuedOperationCount == 0 { await Task.yield() }
        cancelled.cancel()
        while await coordinator.queuedOperationCount != 0 { await Task.yield() }
        await gate.release()
        try await first.value
        do {
            try await cancelled.value
            XCTFail("Expected queued operation cancellation")
        } catch is CancellationError { }
    }

    func testForegroundWaitRequestsBackgroundTransferPreemption() async throws {
        let coordinator = NetworkOperationCoordinator(limit: 2)
        let preemptions = NetworkPreemptionProbe()
        let first = try await coordinator.acquire(priority: .background) {
            Task { await preemptions.record() }
        }
        let second = try await coordinator.acquire(priority: .background) {
            Task { await preemptions.record() }
        }
        let foreground = Task { try await coordinator.acquire(priority: .userFacing) }
        while await preemptions.count < 2 { await Task.yield() }
        await coordinator.release(first)
        let foregroundLease = try await foreground.value
        await coordinator.release(foregroundLease)
        await coordinator.release(second)
    }

    func testQueueKeepsDuplicateTracksDistinctAndRestoresTheSelectedOccurrence() throws {
        let first = track("first")
        let second = track("second")
        var queue = PlaybackQueue()
        queue.replace([first, second, first], startingAt: 2)
        let selected = try XCTUnwrap(queue.currentID)
        XCTAssertNotEqual(queue.entries.first?.id, selected)

        queue.move(selected, to: 1)
        queue.setShuffle(true)
        queue.append([track("later")])
        queue.repeatMode = .one
        XCTAssertEqual(queue.next(automatic: true), selected)
        XCTAssertNotEqual(queue.next(automatic: false), selected)
        let saved = queue.saved(position: 22.5)

        var restored = PlaybackQueue()
        XCTAssertEqual(restored.restore(saved, tracks: [first, track("later")]), 22.5)
        XCTAssertEqual(restored.currentID, selected)
        XCTAssertEqual(restored.order.map(\.id), queue.order.filter { $0.track.id != second.id }.map(\.id))
        XCTAssertEqual(restored.repeatMode, .one)
        let following = restored.next(automatic: false)
        restored.remove(selected)
        XCTAssertEqual(restored.currentID, following)
        restored.setShuffle(false)
        XCTAssertEqual(restored.order, restored.entries)
    }

    func testRepeatAllWrapsAndMissingRestorationItemStartsAtZero() throws {
        let first = track("first")
        var queue = PlaybackQueue()
        queue.replace([first, track("last")], startingAt: 1)
        let saved = queue.saved(position: 45)
        XCTAssertNil(queue.next(automatic: true))
        queue.repeatMode = .all
        XCTAssertEqual(queue.next(automatic: true), queue.entries.first?.id)

        var restored = PlaybackQueue()
        XCTAssertEqual(restored.restore(saved, tracks: [first]), 0)
        XCTAssertEqual(restored.current?.track, first)
    }

    func testQueueMovesDuplicateOccurrenceToFinalIndexAndKeepsCurrentID() throws {
        let repeated = track("same")
        var queue = PlaybackQueue()
        queue.replace([track("first"), repeated, track("middle"), repeated], startingAt: 0)
        let firstOccurrence = queue.entries[1].id
        let middle = queue.entries[2].id
        let secondOccurrence = queue.entries[3].id
        let selected = try XCTUnwrap(queue.currentID)

        queue.move(secondOccurrence, to: 1)
        XCTAssertEqual(queue.order.map(\.id), [selected, secondOccurrence, firstOccurrence, middle])
        queue.move(firstOccurrence, to: queue.entries.count - 1)
        XCTAssertEqual(queue.order.last?.id, firstOccurrence)
        XCTAssertEqual(queue.currentID, selected)

        let beforeInvalidMove = queue.order.map(\.id)
        queue.move(secondOccurrence, to: queue.entries.count)
        XCTAssertEqual(queue.order.map(\.id), beforeInvalidMove)
    }

    func testQualityChoicesIntersectRuntimeAndAdvertisedCapabilities() throws {
        let server = try serverInfo(formats: ["opus", "aac", "mp3"], bitrates: [96, 128, 256])
        XCTAssertEqual(PlaybackQualities.available(on: server, supportsOggOpus: true), [
            .original, .transcoded(.opus, bitrate: 96), .transcoded(.opus, bitrate: 128),
            .transcoded(.opus, bitrate: 256), .transcoded(.aac, bitrate: 128),
            .transcoded(.aac, bitrate: 256), .transcoded(.mp3, bitrate: 128)
        ])
        XCTAssertEqual(PlaybackQualities.available(on: server, supportsOggOpus: false), [
            .original, .transcoded(.aac, bitrate: 128), .transcoded(.aac, bitrate: 256), .transcoded(.mp3, bitrate: 128)
        ])
        let disabled = try serverInfo(formats: [], bitrates: [], available: false)
        XCTAssertEqual(PlaybackQualities.available(on: disabled, supportsOggOpus: true), [.original])
    }

    func testStreamUsesVerifiedBasePathBearerHeaderRangesAndValidator() async throws {
        let transport = StreamTestTransport([
            .info(), .range("0-1/8", bytes: [1, 2]), .range("3-5/8", bytes: [4, 5, 6])
        ])
        let stream = try await PlaybackStreamResolver(transport: transport).resolve(
            track: track("song"), quality: .transcoded(.aac, bitrate: 128), session: deviceSession()
        )
        XCTAssertEqual(stream.length, 8)
        XCTAssertEqual(stream.fileExtension, "m4a")
        XCTAssertEqual(stream.quality, .transcoded(.aac, bitrate: 128))
        let bytes = try await stream.read(3...5)
        XCTAssertEqual(bytes, Data([4, 5, 6]))

        let requests = await transport.requests
        XCTAssertEqual(requests[0].url?.path, "/music/api/server/info")
        XCTAssertNil(requests[0].value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(requests[1].url?.absoluteString, "https://music.local/music/api/v1/tracks/song/stream?format=aac&bitrate=128")
        XCTAssertEqual(requests[1].value(forHTTPHeaderField: "Authorization"), "Bearer playback-test-token")
        XCTAssertEqual(requests[1].value(forHTTPHeaderField: "Range"), "bytes=0-1")
        XCTAssertEqual(requests[2].value(forHTTPHeaderField: "Range"), "bytes=3-5")
        XCTAssertEqual(requests[2].value(forHTTPHeaderField: "If-Range"), "\"file-v1\"")
    }

    func testOriginalFallbackAndRangeMismatch() async throws {
        let transport = StreamTestTransport([
            .info(), .range("0-1/8", bytes: [1, 2], mime: "audio/mpeg", original: true),
            .range("0-1/8", bytes: [1, 2], mime: "audio/mpeg")
        ])
        let stream = try await PlaybackStreamResolver(transport: transport).resolve(
            track: track("song"), quality: .transcoded(.aac, bitrate: 128), session: deviceSession()
        )
        XCTAssertEqual(stream.quality, .original)
        XCTAssertEqual(stream.fileExtension, "mp3")
        do {
            _ = try await stream.read(2...3)
            XCTFail("Expected rejection of bytes returned at the wrong offset")
        } catch {
            XCTAssertEqual(error as? PlaybackFailure, .invalidStream)
        }
    }

    func testSessionVerificationAndHTTPConsentPreventCredentialTransmission() async throws {
        let changed = StreamTestTransport([.info(id: "other")])
        do {
            _ = try await PlaybackStreamResolver(transport: changed).resolve(
                track: track("song"), quality: .original, session: deviceSession()
            )
            XCTFail("Expected a server identity failure")
        } catch {
            XCTAssertEqual(error as? PlaybackFailure, .differentServer)
        }
        let checked = await changed.requests
        XCTAssertEqual(checked.count, 1)
        XCTAssertNil(checked.first?.value(forHTTPHeaderField: "Authorization"))

        let insecure = StreamTestTransport([])
        do {
            _ = try await PlaybackStreamResolver(transport: insecure).resolve(
                track: track("song"), quality: .original, session: deviceSession(base: "http://music.local")
            )
            XCTFail("Expected an HTTP consent failure")
        } catch {
            XCTAssertEqual(error as? PlaybackFailure, .insecureAddress)
        }
        let blocked = await insecure.requests
        XCTAssertTrue(blocked.isEmpty)
    }

    @MainActor
    func testControllerRestoresPausedAndClearsPlaybackOnSignOut() async throws {
        let fixture = PlaybackFixture()
        let session = deviceSession()
        let first = track("first")
        let second = track("second")
        await fixture.controller.updateSession(session) { [first, second] }
        fixture.controller.replaceQueue([first, second], startingAt: 1, autoplay: false)
        fixture.controller.seek(to: 48)
        let entryID = fixture.controller.queue.currentID
        fixture.controller.setRepeat(.all)

        let restarted = PlaybackFixture(store: fixture.store)
        await restarted.controller.updateSession(session) { [first, second] }
        XCTAssertEqual(restarted.controller.queue.currentID, entryID)
        XCTAssertEqual(restarted.controller.queue.current?.track, second)
        XCTAssertEqual(restarted.controller.queue.repeatMode, .all)
        XCTAssertEqual(restarted.controller.position, 48)
        XCTAssertEqual(restarted.controller.phase, .paused)
        XCTAssertTrue(restarted.engine.loads.isEmpty)

        let play = expectation(description: "Restored item starts")
        restarted.engine.onPlay = { play.fulfill() }
        restarted.remote.onCommand?(.play)
        await fulfillment(of: [play], timeout: 3)
        XCTAssertEqual(restarted.engine.loads, [48])
        XCTAssertEqual(restarted.remote.metadata?.track, second)
        await restarted.controller.updateSession(nil) { [] }
        XCTAssertEqual(restarted.controller.phase, .idle)
        XCTAssertNil(restarted.remote.metadata)
        XCTAssertFalse(restarted.audio.active)
        XCTAssertEqual(restarted.store.load(for: scope)?.position, 48)
    }

    @MainActor
    func testLibraryShufflePersistsShuffledQueueAndKeepsTrackWhenToggledOff() async {
        let fixture = PlaybackFixture()
        let tracks = ["first", "second", "third"].map { track($0) }
        await fixture.controller.updateSession(deviceSession()) { tracks }
        fixture.controller.setRepeat(.all)

        for initialShuffle in [false, true] {
            fixture.controller.replaceQueue([tracks[0]], autoplay: false)
            fixture.controller.setShuffle(initialShuffle)
            fixture.controller.shuffleLibrary(tracks)

            let queue = fixture.controller.queue
            XCTAssertNotNil(queue.shuffledIDs)
            XCTAssertEqual(queue.order.compactMap { $0.item.libraryTrack?.id }.sorted(), tracks.map(\.id).sorted())
            XCTAssertEqual(queue.order.first?.id, queue.currentID)
            XCTAssertEqual(queue.repeatMode, .all)
            let saved = fixture.store.load(for: scope)
            XCTAssertNotNil(saved)
            XCTAssertEqual(saved?.currentID, queue.currentID)
            XCTAssertEqual(saved?.shuffledIDs, queue.shuffledIDs)

            fixture.controller.setShuffle(false)
            XCTAssertEqual(fixture.controller.queue.order.compactMap { $0.item.libraryTrack?.id }, tracks.map(\.id))
            XCTAssertEqual(fixture.controller.queue.currentID, queue.currentID)
        }
    }

    @MainActor
    func testLibraryShuffleLeavesQueueAloneWhenEmptyAndStartsSingleTrack() async {
        let fixture = PlaybackFixture()
        let existing = track("existing")
        let onlyTrack = track("only")
        await fixture.controller.updateSession(deviceSession()) { [existing, onlyTrack] }
        fixture.controller.replaceQueue([existing], autoplay: false)

        let existingID = fixture.controller.queue.currentID
        fixture.controller.shuffleLibrary([])
        XCTAssertEqual(fixture.controller.queue.currentID, existingID)
        XCTAssertNil(fixture.controller.queue.shuffledIDs)
        XCTAssertEqual(fixture.controller.phase, .paused)

        let started = expectation(description: "Single track starts")
        fixture.engine.onPlay = { started.fulfill() }
        fixture.controller.shuffleLibrary([onlyTrack])
        await fulfillment(of: [started], timeout: 3)
        XCTAssertEqual(fixture.controller.queue.current?.track, onlyTrack)
        XCTAssertEqual(fixture.controller.queue.shuffledIDs, fixture.controller.queue.order.map(\.id))
    }

    @MainActor
    func testNetworkQualityChangeResumesAtSamePositionAndInterruptionHonorsPause() async throws {
        let fixture = PlaybackFixture()
        await fixture.controller.updateSession(deviceSession()) { [] }
        fixture.controller.setImmediateQualitySwitch(true)
        let starts = expectation(description: "Initial playback")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([track("song")])
        await fulfillment(of: [starts], timeout: 3)
        fixture.engine.onEvent?(.position(23, duration: 100))
        XCTAssertEqual(fixture.controller.phase, .playing)
        XCTAssertTrue(fixture.audio.active)

        let resumes = expectation(description: "Replaced stream starts")
        fixture.engine.onPlay = { resumes.fulfill() }
        fixture.network.update?(.cellular)
        await fulfillment(of: [resumes], timeout: 3)
        let requests = await fixture.resolver.qualities
        XCTAssertEqual(requests, [.original, fixture.controller.qualityPreferences.cellular])
        XCTAssertEqual(fixture.engine.loads, [0, 23])

        fixture.audio.onEvent?(.interruptionBegan)
        XCTAssertEqual(fixture.controller.phase, .paused)
        fixture.engine.onPlay = nil
        fixture.audio.onEvent?(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(fixture.controller.phase, .playing)

        fixture.audio.onEvent?(.interruptionBegan)
        fixture.remote.onCommand?(.pause)
        fixture.audio.onEvent?(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(fixture.controller.phase, .paused)
        XCTAssertFalse(fixture.audio.active)
        fixture.audio.onEvent?(.mediaServicesReset)
        XCTAssertEqual(fixture.engine.mediaResets, 1)
    }

    /// #159: a missing interruption-ended notification must not leave Play doing nothing.
    @MainActor
    func testPlayTakesBackSessionWhenInterruptionNeverEnds() async throws {
        let fixture = PlaybackFixture()
        await fixture.controller.updateSession(deviceSession()) { [] }
        let starts = expectation(description: "Initial playback")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([track("song")])
        await fulfillment(of: [starts], timeout: 3)
        fixture.engine.onPlay = nil
        fixture.engine.onEvent?(.playing)

        fixture.audio.onEvent?(.interruptionBegan)
        fixture.audio.activationFails = true
        fixture.controller.play()
        XCTAssertEqual(fixture.controller.phase, .paused)
        XCTAssertFalse(fixture.audio.active)

        fixture.controller.pause()
        fixture.audio.activationFails = false
        fixture.controller.play()
        XCTAssertTrue(fixture.audio.active)
        XCTAssertNotEqual(fixture.controller.phase, .paused)
    }

    @MainActor
    func testInvalidStreamAfterHandoffReloadsAtLastPositionAndStopsRetrying() async throws {
        let fixture = PlaybackFixture()
        await fixture.controller.updateSession(deviceSession()) { [] }
        let starts = expectation(description: "Initial playback")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([track("song")])
        await fulfillment(of: [starts], timeout: 3)
        fixture.engine.onEvent?(.position(23, duration: 100))

        for attempt in 1...2 {
            let resumes = expectation(description: "Recovery \(attempt)")
            fixture.engine.onPlay = { resumes.fulfill() }
            fixture.engine.onEvent?(.failed(.invalidStream))
            await fulfillment(of: [resumes], timeout: 4)
        }
        XCTAssertEqual(fixture.engine.loads, [0, 23, 23])
        fixture.engine.onEvent?(.failed(.invalidStream))
        XCTAssertEqual(fixture.controller.phase, .failed(.invalidStream))
    }

    @MainActor
    func testDeferredNetworkQualityKeepsCurrentSongAndUsesNewQualityForNext() async throws {
        let fixture = PlaybackFixture()
        await fixture.controller.updateSession(deviceSession()) { [] }
        fixture.controller.setImmediateQualitySwitch(false)
        let starts = expectation(description: "Current song starts")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([track("first"), track("second")])
        await fulfillment(of: [starts], timeout: 3)
        fixture.engine.onEvent?(.position(23, duration: 100))
        fixture.network.update?(.cellular)
        XCTAssertEqual(fixture.engine.loads, [0])
        XCTAssertEqual(fixture.controller.position, 23)
        XCTAssertEqual(fixture.controller.phase, .playing)

        let next = expectation(description: "Next song starts")
        fixture.engine.onPlay = { next.fulfill() }
        fixture.engine.onEvent?(.ended)
        await fulfillment(of: [next], timeout: 3)
        let qualities = await fixture.resolver.qualities
        XCTAssertEqual(qualities, [.original, fixture.controller.qualityPreferences.cellular])
    }

    @MainActor
    func testImmediateQualitySwitchPreferencePersistsAndDefaultsOff() {
        let name = "DowntifyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PlaybackStateStore(defaults: defaults)
        XCTAssertFalse(store.loadImmediateQualitySwitch())
        store.saveImmediateQualitySwitch(true)
        XCTAssertTrue(PlaybackStateStore(defaults: defaults).loadImmediateQualitySwitch())
        store.saveImmediateQualitySwitch(false)
        XCTAssertFalse(PlaybackStateStore(defaults: defaults).loadImmediateQualitySwitch())
    }

    @MainActor
    func testAutoplayPreferenceDefaultsOnAndPersists() {
        let name = "DowntifyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PlaybackStateStore(defaults: defaults)
        XCTAssertTrue(store.loadAutoplay())
        store.saveAutoplay(false)
        XCTAssertFalse(PlaybackStateStore(defaults: defaults).loadAutoplay())
    }

    /// When the last song ends, Autoplay appends similar songs and keeps playing without duplicates.
    @MainActor
    func testAutoplayContinuesWithSimilarSongsWhenQueueEnds() async throws {
        let fixture = PlaybackFixture()
        await fixture.controller.updateSession(deviceSession()) { [] }
        fixture.controller.setAutoplay(true)
        var seeds: [String] = []
        fixture.controller.autoplayProvider = { seed in
            seeds.append(seed.title)
            return [.library(self.track("first")), .library(self.track("similar"))]
        }
        let starts = expectation(description: "First track starts")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([track("first")])
        await fulfillment(of: [starts], timeout: 3)

        let continues = expectation(description: "Autoplay track starts")
        fixture.engine.onPlay = { continues.fulfill() }
        fixture.engine.onEvent?(.ended)
        await fulfillment(of: [continues], timeout: 3)
        XCTAssertEqual(fixture.controller.queue.current?.track.id, "similar")
        XCTAssertEqual(fixture.controller.queue.order.map(\.track.id), ["first", "similar"],
                       "songs already queued are not added again")
        XCTAssertFalse(seeds.isEmpty)
    }

    /// With Autoplay off the queue simply ends.
    @MainActor
    func testAutoplayOffLetsQueueEnd() async throws {
        let fixture = PlaybackFixture()
        await fixture.controller.updateSession(deviceSession()) { [] }
        fixture.controller.setAutoplay(false)
        fixture.controller.autoplayProvider = { _ in [.library(self.track("similar"))] }
        let starts = expectation(description: "Track starts")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([track("first")])
        await fulfillment(of: [starts], timeout: 3)
        fixture.engine.onEvent?(.ended)
        XCTAssertEqual(fixture.controller.phase, .ended)
        XCTAssertEqual(fixture.controller.queue.order.count, 1)
    }

    /// With crossfade on, the next song starts that many seconds before the current one ends.
    @MainActor
    func testCrossfadeStartsNextSongBeforeTheEnd() async throws {
        let fixture = PlaybackFixture()
        await fixture.controller.updateSession(deviceSession()) { [] }
        fixture.controller.setCrossfade(6)
        let starts = expectation(description: "First track starts")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([track("first"), track("second")])
        await fulfillment(of: [starts], timeout: 3)

        fixture.engine.onEvent?(.position(80, duration: 100))
        XCTAssertTrue(fixture.engine.crossfades.isEmpty, "too early to blend")
        let next = expectation(description: "Second track starts during the fade")
        fixture.engine.onPlay = { next.fulfill() }
        fixture.engine.onEvent?(.position(95, duration: 100))
        await fulfillment(of: [next], timeout: 3)
        XCTAssertEqual(fixture.controller.queue.current?.track.id, "second")
        XCTAssertEqual(fixture.engine.crossfades, [5])
    }

    @MainActor
    func testCrossfadeIsOffByDefaultAndKeepsAlbumsGapless() {
        let name = "DowntifyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(PlaybackStateStore(defaults: defaults).loadCrossfade(), 0)

        func song(_ id: String, album: String, number: Int, duration: Double = 200) -> PlaybackItem {
            .library(LibraryTrack(id: id, file: "\(id).mp3", title: id, artist: "A", artists: ["A"], album: album,
                                  albumArtist: "A", albumID: album, artistID: "a", trackNumber: number, year: "",
                                  duration: duration, codec: "mp3", bitrate: 0, sampleRate: 0, channels: 2, size: 0,
                                  added: 0, hasCover: false, isExplicit: false, playlists: []))
        }
        XCTAssertFalse(PlaybackCrossfade.applies(from: song("1", album: "live", number: 1), to: song("2", album: "live", number: 2),
                                                 seconds: 6, currentDuration: 200), "consecutive album tracks stay gapless")
        XCTAssertTrue(PlaybackCrossfade.applies(from: song("1", album: "a", number: 1), to: song("2", album: "b", number: 2),
                                                seconds: 6, currentDuration: 200))
        XCTAssertFalse(PlaybackCrossfade.applies(from: song("1", album: "a", number: 1), to: song("2", album: "b", number: 1, duration: 12),
                                                 seconds: 6, currentDuration: 200), "short songs are not overlapped")
    }

    /// The mini player swipe goes back a song even late in the track, and keeps a paused player paused.
    @MainActor
    func testGoToPreviousSongIgnoresElapsedTimeAndKeepsPause() async throws {
        let fixture = PlaybackFixture()
        await fixture.controller.updateSession(deviceSession()) { [] }
        fixture.controller.replaceQueue([track("first"), track("second")], startingAt: 1, autoplay: false)
        fixture.controller.seek(to: 30)
        XCTAssertGreaterThanOrEqual(fixture.controller.position, 3, "past the point where Previous restarts the song")
        let phase = fixture.controller.phase
        XCTAssertNotEqual(phase, .playing)
        fixture.controller.goToPreviousSong()
        XCTAssertEqual(fixture.controller.queue.current?.track.id, "first")
        XCTAssertEqual(fixture.controller.position, 0)
        XCTAssertEqual(fixture.controller.phase, phase)
        fixture.controller.goToPreviousSong()
        XCTAssertEqual(fixture.controller.queue.current?.track.id, "first", "nothing before the first song")
    }

    @MainActor
    func testRemoteSeekAndEndOfTrackAdvance() async throws {
        let fixture = PlaybackFixture()
        await fixture.controller.updateSession(deviceSession()) { [] }
        let starts = expectation(description: "First track starts")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([track("first"), track("second")])
        await fulfillment(of: [starts], timeout: 3)

        fixture.remote.onCommand?(.seek(10))
        XCTAssertEqual(fixture.engine.seeks, [10])
        XCTAssertEqual(fixture.remote.metadata?.position, 10)
        let advances = expectation(description: "Next track starts")
        fixture.engine.onPlay = { advances.fulfill() }
        fixture.engine.onEvent?(.ended)
        await fulfillment(of: [advances], timeout: 3)
        XCTAssertEqual(fixture.controller.queue.current?.track.id, "second")
        fixture.engine.onEvent?(.ended)
        XCTAssertEqual(fixture.controller.phase, .ended)
        XCTAssertFalse(fixture.audio.active)
        XCTAssertEqual(fixture.remote.metadata?.position, 100)
    }

    func testEqualizerFiltersShapeTheCurveAtEachBand() {
        let rate = 44_100.0
        let flat = BiquadCoefficients(shape: .peaking, frequency: 1_000, gainDB: 0, sampleRate: rate)
        XCTAssertEqual(flat, .identity, "a band at 0 dB is skipped")
        let peak = BiquadCoefficients(shape: .peaking, frequency: 1_000, gainDB: 6, sampleRate: rate)
        XCTAssertEqual(peak.magnitudeDB(at: 1_000, sampleRate: rate), 6, accuracy: 0.05)
        XCTAssertEqual(peak.magnitudeDB(at: 60, sampleRate: rate), 0, accuracy: 0.5)
        let bass = BiquadCoefficients(shape: .lowShelf, frequency: 60, gainDB: -6, sampleRate: rate)
        XCTAssertEqual(bass.magnitudeDB(at: 20, sampleRate: rate), -6, accuracy: 0.6)
        XCTAssertEqual(bass.magnitudeDB(at: 5_000, sampleRate: rate), 0, accuracy: 0.1)
        let treble = BiquadCoefficients(shape: .highShelf, frequency: 15_000, gainDB: 6, sampleRate: rate)
        XCTAssertEqual(treble.magnitudeDB(at: 20_000, sampleRate: rate), 6, accuracy: 1)
        XCTAssertEqual(treble.magnitudeDB(at: 200, sampleRate: rate), 0, accuracy: 0.1)
    }

    /// A boosted 1 kHz band makes a 1 kHz tone louder; a cut makes it quieter.
    func testEqualizerFilterBankChangesToneLoudness() {
        func rms(gain: Double) -> Double {
            var equalizer = PlaybackEqualizer()
            equalizer.enabled = true
            equalizer.gains = [0, 0, 0, gain, 0, 0]
            let bank = EqualizerFilterBank(sampleRate: 44_100)
            bank.configure(equalizer, version: 1)
            var samples = (0..<44_100).map { Float(sin(2 * Double.pi * 1_000 * Double($0) / 44_100)) * 0.25 }
            samples.withUnsafeMutableBufferPointer { bank.process($0, channels: 1, firstChannel: 0) }
            let tail = samples.suffix(22_050)
            return sqrt(tail.reduce(0) { $0 + Double($1 * $1) } / Double(tail.count))
        }
        let flat = 0.25 / sqrt(2)
        // Boosting includes 3 dB of automatic headroom, so +6 dB nets about +3 dB.
        XCTAssertEqual(20 * log10(rms(gain: 6) / flat), 3, accuracy: 0.3)
        XCTAssertEqual(20 * log10(rms(gain: -6) / flat), -6, accuracy: 0.3)
    }

    @MainActor
    func testEqualizerPresetsAndPersistence() {
        var equalizer = PlaybackEqualizer()
        XCTAssertFalse(equalizer.enabled)
        equalizer.apply(.bassBooster)
        XCTAssertEqual(equalizer.preset, .bassBooster)
        equalizer.setGain(20, at: 2)
        XCTAssertEqual(equalizer.gains[2], 12, "gains are clamped to 12 dB")
        XCTAssertNil(equalizer.preset, "moving a band makes the curve custom")
        equalizer.setGain(2, at: 2)
        XCTAssertEqual(equalizer.preset, .bassBooster, "returning to the preset's values selects it again")
        XCTAssertEqual(Set(EqualizerPreset.allCases.map(\.gains.count)), [6])

        let name = "DowntifyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PlaybackStateStore(defaults: defaults)
        XCTAssertEqual(store.loadEqualizer(), PlaybackEqualizer())
        equalizer.enabled = true
        store.saveEqualizer(equalizer)
        XCTAssertEqual(PlaybackStateStore(defaults: defaults).loadEqualizer(), equalizer)
    }

    @MainActor
    func testOfflinePlaybackAdvancesFromCachedLibrarySongToCachedCatalogSongWithoutRequests() async throws {
        let session = deviceSession()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = PlaybackPreloadCache(directory: directory)
        let transport = StreamTestTransport([])
        let resolver = PlaybackStreamResolver(transport: transport, preloadCache: cache)
        let fixture = PlaybackFixture(playbackResolver: resolver)
        let library = PlaybackItem.library(track("cached-library"))
        let catalog = PlaybackItem.catalog(try JSONDecoder().decode(CatalogSong.self, from: Data(
            #"{"source":"youtube","song_id":"abcdefghijk","name":"Cached catalog"}"#.utf8
        )))
        let alternate: PlaybackQuality = .transcoded(.aac, bitrate: 128)
        try await cache.store(preloadStream(quality: alternate),
                              for: .init(session: session, item: library, quality: alternate))
        try await cache.store(preloadStream(), for: .init(session: session, item: catalog, quality: .original))

        await fixture.controller.updateSession(session) { [] }
        fixture.network.update?(.unavailable)
        let starts = expectation(description: "Library copy starts")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([library, catalog])
        await fulfillment(of: [starts], timeout: 3)
        XCTAssertEqual(fixture.controller.streamQuality, alternate)

        let advances = expectation(description: "Catalog copy starts")
        fixture.engine.onPlay = { advances.fulfill() }
        fixture.engine.onEvent?(.ended)
        await fulfillment(of: [advances], timeout: 3)
        XCTAssertEqual(fixture.controller.queue.current?.item, catalog)
        XCTAssertEqual(fixture.engine.localLoads, [true, true])
        let requests = await transport.requests
        XCTAssertTrue(requests.isEmpty)

        fixture.controller.applyLibraryOnlyPolicy(true, tracks: [try XCTUnwrap(library.libraryTrack)])
        XCTAssertEqual(fixture.controller.queue.entries.map(\.item), [library])
    }

    @MainActor
    func testCurrentStreamHandsOffToCompletedCopyAtSamePositionWhenNetworkDrops() async throws {
        let session = deviceSession()
        let item = PlaybackItem.library(track("playing"))
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = PlaybackPreloadCache(directory: directory)
        let transport = StreamTestTransport([.info(), .range("0-1/8", bytes: [1, 2])])
        let fixture = PlaybackFixture(playbackResolver: PlaybackStreamResolver(transport: transport, preloadCache: cache))
        await fixture.controller.updateSession(session) { [] }
        let starts = expectation(description: "Network stream starts")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([item])
        await fulfillment(of: [starts], timeout: 3)
        fixture.engine.onEvent?(.position(21, duration: 100))

        try await cache.store(preloadStream(), for: .init(session: session, item: item, quality: .original))
        let resumes = expectation(description: "Local stream resumes")
        fixture.engine.onPlay = { resumes.fulfill() }
        fixture.controller.setImmediateQualitySwitch(false)
        fixture.network.update?(.unavailable)
        fixture.engine.onEvent?(.failed(.network))
        await fulfillment(of: [resumes], timeout: 3)
        XCTAssertEqual(fixture.engine.loads, [0, 21])
        XCTAssertEqual(fixture.engine.localLoads, [false, true])
        XCTAssertEqual(fixture.controller.position, 21)
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 2)
    }

    @MainActor
    func testNetworkFailureRetriesAfterBackoffWhenPathStillAvailable() async throws {
        let fixture = PlaybackFixture()
        await fixture.controller.updateSession(deviceSession()) { [] }
        let starts = expectation(description: "Initial playback")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([track("retry")])
        await fulfillment(of: [starts], timeout: 3)
        fixture.engine.onEvent?(.position(10, duration: 100))

        let retried = expectation(description: "Retry after backoff")
        fixture.engine.onPlay = { retried.fulfill() }
        fixture.network.update?(.cellular)
        fixture.engine.onEvent?(.failed(.network))
        await fulfillment(of: [retried], timeout: 5)
        XCTAssertEqual(fixture.engine.loads.last, 10)
    }

    @MainActor
    func testPauseCancelsPendingNetworkRetry() async throws {
        let fixture = PlaybackFixture()
        await fixture.controller.updateSession(deviceSession()) { [] }
        let starts = expectation(description: "Initial playback")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([track("pause-retry")])
        await fulfillment(of: [starts], timeout: 3)
        fixture.engine.onEvent?(.position(10, duration: 100))

        fixture.network.update?(.cellular)
        fixture.engine.onPlay = { XCTFail("Pause must cancel the pending retry") }
        fixture.engine.onEvent?(.failed(.network))
        fixture.remote.onCommand?(.pause)
        try await Task.sleep(for: .seconds(3))
        XCTAssertEqual(fixture.controller.phase, .paused)
    }

    @MainActor
    func testMissingPreloadFileFallsBackToNetwork() async throws {
        let session = deviceSession()
        let item = PlaybackItem.library(track("evicted"))
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = PlaybackPreloadCache(directory: directory)
        let transport = StreamTestTransport([.info(), .range("0-1/8", bytes: [1, 2])])
        let fixture = PlaybackFixture(playbackResolver: PlaybackStreamResolver(transport: transport, preloadCache: cache))
        let key = PlaybackPreloadCache.Key(session: session, item: item, quality: .original)
        try await cache.store(preloadStream(), for: key)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        try FileManager.default.removeItem(at: XCTUnwrap(files.first))

        await fixture.controller.updateSession(session) { [] }
        let starts = expectation(description: "Network fallback starts")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([item])
        await fulfillment(of: [starts], timeout: 3)
        XCTAssertEqual(fixture.engine.localLoads, [false])
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 2)
    }

    @MainActor
    func testCellularPreloadRefillsTheWindowAndRetriesOnReconnect() async throws {
        let session = deviceSession()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = PlaybackPreloadCache(directory: directory)
        let resolver = PreloadTestResolver(failOnce: "song-2")
        let fixture = PlaybackFixture(playbackResolver: resolver, preloadCache: cache)
        let items = (1...7).map { PlaybackItem.library(track("song-\($0)")) }
        let quality = fixture.controller.qualityPreferences.cellular
        let keys = items.map { PlaybackPreloadCache.Key(session: session, item: $0, quality: quality) }
        await fixture.controller.updateSession(session) { [] }
        fixture.network.update?(.cellular)
        fixture.controller.replaceQueue(items)

        try await waitForPreload { await cache.contains(keys[5]) }
        let firstWindow = await resolver.attempts
        XCTAssertEqual(firstWindow, Array(items.prefix(6)).compactMap { $0.libraryTrack?.id })
        let didCacheFailedItem = await cache.contains(keys[1])
        XCTAssertFalse(didCacheFailedItem)
        let outsideWindow = await cache.contains(keys[6])
        XCTAssertFalse(outsideWindow)

        fixture.network.update?(.unavailable)
        fixture.network.update?(.cellular)
        try await waitForPreload { await cache.contains(keys[1]) }
        fixture.engine.onEvent?(.ended)
        try await waitForPreload { await cache.contains(keys[6]) }
        let evicted = await cache.contains(keys[0])
        XCTAssertFalse(evicted)
    }

    @MainActor
    func testPreloadCancelsRemovedSongsAndClearsCompletedFilesOnSignOut() async throws {
        let session = deviceSession()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = PlaybackPreloadCache(directory: directory)
        let resolver = PreloadTestResolver(blocked: ["removed", "sign-out"])
        let fixture = PlaybackFixture(playbackResolver: resolver, preloadCache: cache)
        let items = ["current", "removed", "next", "sign-out"].map { PlaybackItem.library(track($0)) }
        let keys = items.map { PlaybackPreloadCache.Key(session: session, item: $0, quality: .original) }
        await fixture.controller.updateSession(session) { [] }
        fixture.controller.replaceQueue(Array(items.prefix(3)))

        try await waitForPreload { await resolver.reading == "removed" }
        fixture.controller.remove(fixture.controller.queue.entries[1].id)
        try await waitForPreload { await cache.contains(keys[2]) }
        let cancelled = await resolver.cancelled
        XCTAssertEqual(cancelled, ["removed"])
        let removed = await cache.contains(keys[1])
        XCTAssertFalse(removed)

        fixture.controller.append([items[3]])
        try await waitForPreload { await resolver.reading == "sign-out" }
        await fixture.controller.updateSession(nil) { [] }
        try await waitForPreload {
            let files = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
            return files?.isEmpty == true
        }
        let signedOut = await resolver.cancelled
        XCTAssertEqual(signedOut, ["removed", "sign-out"])
        XCTAssertEqual(fixture.controller.phase, .idle)
    }

    @MainActor
    func testAVPlayerFinishesCurrentSongAndFiveUpcomingSongsAfterNetworkLoss() async throws {
        let session = deviceSession()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = PlaybackPreloadCache(directory: directory)
        let transport = PreloadAudioTransport(audio: waveFixture(seconds: 2))
        let resolver = PlaybackStreamResolver(transport: transport, preloadCache: cache)
        let engine = AVPlaybackEngine()
        let network = TestNetworkMonitor()
        let controller = PlaybackController(engine: engine, resolver: resolver, audioSession: SystemPlaybackAudioSession(),
                                            remote: TestRemoteControls(), store: TestPlaybackStore(), networkMonitor: network,
                                            preloadCache: cache, verifySession: { _ in })
        defer { controller.pause(); engine.reset() }
        let songs = (1...6).map { track("song-\($0)") }
        let keys = songs.map { PlaybackPreloadCache.Key(session: session, item: .library($0), quality: .original) }
        await controller.updateSession(session) { [] }
        controller.replaceQueue(songs)
        try await waitForPreload {
            for key in keys where await !cache.contains(key) { return false }
            return true
        }
        XCTAssertEqual(controller.queue.current?.track.id, songs[0].id)

        let ended = expectation(description: "All six songs finish offline")
        var offlineSongs: [String] = []
        let observation = controller.$phase.sink { phase in
            if phase == .playing, let id = controller.queue.current?.track.id, id != offlineSongs.last {
                offlineSongs.append(id)
            } else if phase == .ended {
                ended.fulfill()
            }
        }
        defer { observation.cancel() }
        await transport.disconnect()
        network.update?(.unavailable)
        await fulfillment(of: [ended], timeout: 18)
        XCTAssertEqual(offlineSongs, songs.map(\.id))
        let requestsAfterDrop = await transport.requestsAfterDisconnect
        XCTAssertEqual(requestsAfterDrop, 0)
    }

    @MainActor
    private func waitForPreload(_ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while await !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out waiting for preload")
                throw PlaybackFailure.media
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func preloadStream(quality: PlaybackQuality = .original) -> PlaybackStream {
        PlaybackStream(contentType: "public.mp3", fileExtension: "mp3", length: 8, quality: quality,
                       availableQualities: [.original, quality]) { range in
            Data(repeating: 1, count: Int(range.count))
        }
    }

    @MainActor
    func testAVPlayerLoadsAndSeeksRangedWAV() async throws {
        let wave = waveFixture()
        let engine = AVPlaybackEngine()
        defer { engine.reset() }
        let ranges = ReadRanges()
        let stream = PlaybackStream(contentType: "com.microsoft.waveform-audio", fileExtension: "wav",
                                    length: Int64(wave.count), quality: .original, availableQualities: [.original]) { range in
            await ranges.record(range)
            return wave.subdata(in: Int(range.lowerBound)..<Int(range.upperBound + 1))
        }
        let opened = expectation(description: "AVPlayer loaded and sought the ranged asset")
        let task = Task {
            defer { opened.fulfill() }
            try await engine.load(stream, at: 0.25)
        }
        await fulfillment(of: [opened], timeout: 5)
        task.cancel()
        // Reset also finishes pending resource requests if the load timed out.
        engine.reset()
        try await task.value
        let requested = await ranges.values
        XCTAssertFalse(requested.isEmpty)
        XCTAssertTrue(requested.allSatisfy { $0.upperBound < wave.count })
    }

    @MainActor
    func testAVPlayerOpusWhenTheRuntimeAdvertisesOggSupport() async throws {
        try XCTSkipUnless(PlaybackCodec.supportsOggOpus, "This AVFoundation runtime does not advertise Ogg Opus support")
        // Generated silence, Ogg Opus at 48 kHz.
        let opus = try XCTUnwrap(Data(base64Encoded: "T2dnUwACAAAAAAAAAADR2ZHNAAAAAIo2FzIBE09wdXNIZWFkAQE4AYC7AAAAAABPZ2dTAAAAAAAAAAAAANHZkc0BAAAAi6GH9gE8T3B1c1RhZ3MMAAAATGF2ZjYzLjEuMTAyAQAAABwAAABlbmNvZGVyPUxhdmM2My4xLjEwMiBsaWJvcHVzT2dnUwAEeDkAAAAAAADR2ZHNAgAAAKroyToQAwMDAwMDAwMDAwMDAwMDA/j//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//vj//g=="))
        let type = try XCTUnwrap(UTType(filenameExtension: "ogg"))
        let stream = PlaybackStream(contentType: type.identifier, fileExtension: "ogg",
                                    length: Int64(opus.count), quality: .original, availableQualities: [.original]) { range in
            opus.subdata(in: Int(range.lowerBound)..<Int(range.upperBound + 1))
        }
        let engine = AVPlaybackEngine()
        defer { engine.reset() }
        try await engine.load(stream, at: 0)
    }

    @MainActor
    func testAudioSessionTranslatesInterruptionsAndDisconnectedOutputs() {
        let notifications = NotificationCenter()
        let system = AVAudioSession.sharedInstance()
        let audio = SystemPlaybackAudioSession(session: system, notifications: notifications)
        var events: [String] = []
        audio.onEvent = { event in
            switch event {
            case .interruptionBegan: events.append("began")
            case .interruptionEnded(shouldResume: true): events.append("resume")
            case .outputDisconnected: events.append("disconnected")
            default: XCTFail("Unexpected audio event")
            }
        }
        notifications.post(name: AVAudioSession.interruptionNotification, object: system, userInfo: [
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue
        ])
        notifications.post(name: AVAudioSession.interruptionNotification, object: system, userInfo: [
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
            AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue
        ])
        notifications.post(name: AVAudioSession.routeChangeNotification, object: system, userInfo: [
            AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
        ])
        XCTAssertEqual(events, ["began", "resume", "disconnected"])
    }

    func testAudioThroughputIgnoresProbesAndSeparatesServers() async throws {
        let monitor = PlaybackThroughput()
        let first = try XCTUnwrap(URL(string: "https://one.example"))
        let second = try XCTUnwrap(URL(string: "https://two.example"))
        await monitor.record(bytes: 2, seconds: 1, server: first)
        let probeRate = await monitor.rate(for: first)
        XCTAssertNil(probeRate)
        await monitor.record(bytes: 100_000, seconds: 2, server: first)
        let measured = await monitor.rate(for: first)
        let other = await monitor.rate(for: second)
        XCTAssertEqual(measured, 50_000)
        XCTAssertNil(other)
        await monitor.reset()
        let reset = await monitor.rate(for: first)
        XCTAssertNil(reset)
    }

    func testAdaptiveStartupBufferRespondsToDeliveryRateAndBoundsSize() {
        let length: Int64 = 10_000_000
        let fast = AdaptiveStartupBuffer.targetBytes(length: length, duration: 100, bytesPerSecond: 1_000_000)
        let slow = AdaptiveStartupBuffer.targetBytes(length: length, duration: 100, bytesPerSecond: 50_000)
        XCTAssertEqual(fast, 500_000)
        XCTAssertEqual(slow, 2_000_000)
        XCTAssertGreaterThan(slow, fast)
        XCTAssertEqual(AdaptiveStartupBuffer.targetBytes(length: length, duration: 0, bytesPerSecond: nil), 0)
        XCTAssertEqual(AdaptiveStartupBuffer.targetBytes(length: 1_000, duration: 1, bytesPerSecond: nil), 1_000)
    }

    func testStartupPreparationReusesTheFetchedAudio() async throws {
        let transport = StreamTestTransport([.info(), .range("0-1/8", bytes: [1, 2]),
                                             .range("0-7/8", bytes: Array(1...8))])
        let resolver = PlaybackStreamResolver(transport: transport, cache: PlaybackCache())
        let stream = try await resolver.resolve(track: track("song"), quality: .original, session: deviceSession())
        let prepare = try XCTUnwrap(stream.prepare)
        try await prepare()
        let bytes = try await stream.read(3...5)
        XCTAssertEqual(bytes, Data([4, 5, 6]))
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 3)
    }

    func testReadAheadBytesAreReusedOnlyWithinTheValidatedAccountAndQuality() async throws {
        let cache = PlaybackCache()
        let transport = StreamTestTransport([
            .info(), .range("0-1/8", bytes: [1, 2]), .range("0-7/8", bytes: [1, 2, 3, 4, 5, 6, 7, 8]),
            .info(), .range("0-1/8", bytes: [1, 2]),
            .info(), .range("0-1/8", bytes: [9, 9]), .range("0-7/8", bytes: Array(repeating: 9, count: 8)),
            .info(), .range("0-1/8", bytes: [0, 0]), .range("0-7/8", bytes: Array(repeating: 0, count: 8))
        ])
        let resolver = PlaybackStreamResolver(transport: transport, cache: cache)
        let quality = PlaybackQuality.transcoded(.aac, bitrate: 128)
        let first = try await resolver.resolve(track: track("song"), quality: quality, session: deviceSession())
        let prefix = try await first.read(0...7)
        XCTAssertEqual(prefix, Data(1...8))
        let next = try await resolver.resolve(track: track("song"), quality: quality, session: deviceSession())
        let cached = try await next.read(3...5)
        XCTAssertEqual(cached, Data([4, 5, 6]))
        let original = try await resolver.resolve(track: track("song"), quality: .original, session: deviceSession())
        let differentQuality = try await original.read(3...5)
        XCTAssertEqual(differentQuality, Data([9, 9, 9]))
        let other = DeviceSession(baseAddress: deviceSession().baseAddress, serverID: "server", serverName: "Music",
                                  deviceID: "other", username: "other", role: nil, token: "other", allowsInsecureHTTP: false)
        let otherStream = try await resolver.resolve(track: track("song"), quality: quality, session: other)
        let differentAccount = try await otherStream.read(3...5)
        XCTAssertEqual(differentAccount, Data([0, 0, 0]))
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 11)
    }

    func testPreloadSourceUsesRequestedRangesWithoutReadingExtraBlocks() async throws {
        let transport = StreamTestTransport([.info(), .range("0-1/8", bytes: [1, 2]),
                                             .range("3-5/8", bytes: [4, 5, 6])])
        let resolver = PlaybackStreamResolver(transport: transport, cache: PlaybackCache())
        let source = try await resolver.preloadSource(for: .library(track("song")),
                                                      quality: .transcoded(.aac, bitrate: 128), session: deviceSession())
        let bytes = try await source.read(3...5)
        XCTAssertEqual(bytes, Data([4, 5, 6]))
        let requests = await transport.requests
        XCTAssertEqual(requests.map { $0.value(forHTTPHeaderField: "Range") }, [nil, "bytes=0-1", "bytes=3-5"])
    }

    func testLegacyBufferingSettingsRetainCacheBudget() throws {
        let json = #"{"readAhead":3,"readAheadOnCellular":false,"cacheMegabytes":120}"#
        let buffering = try JSONDecoder().decode(PlaybackBuffering.self, from: Data(json.utf8))
        XCTAssertEqual(buffering.byteLimit, 120_000_000)
    }

    @MainActor
    func testListenRetryAfterRelaunchReusesPlayIDAndAcknowledgesOnlySuccess() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let outbox = PlaybackListenOutbox(root: root)
        let report = PlaybackListen(trackID: "song", playID: UUID(), playedAt: Date(timeIntervalSince1970: 1_760_000_000))
        let receivedBeforeDisconnect = expectation(description: "Server accepted POST but connection failed before the response")
        let receivedAfterRelaunch = expectation(description: "Server acknowledges replay of the same POST")
        let transport = ListenRetryTransport(onFirst: { receivedBeforeDisconnect.fulfill() },
                                             onRetry: { receivedAfterRelaunch.fulfill() })
        let api = PlaybackReportAPI(transport: transport)
        var first: PlaybackReporting? = PlaybackReporting(outbox: outbox, api: api)
        first?.update(session: deviceSession(), online: false)
        try first?.enqueue(report, for: scope)
        let files = try outbox.pending(for: scope)
        XCTAssertEqual(try files.map(outbox.report(at:)), [report])
        XCTAssertTrue(try outbox.pending(for: LibraryScope(serverID: "server", username: "someone", deviceID: "device")).isEmpty)
        first?.update(session: deviceSession(), online: true)
        await fulfillment(of: [receivedBeforeDisconnect], timeout: 2)
        first?.update(session: nil, online: false)
        first = nil
        XCTAssertEqual(try outbox.pending(for: scope), files)

        let restarted = PlaybackReporting(outbox: outbox, api: api)
        restarted.update(session: deviceSession(), online: true)
        await fulfillment(of: [receivedAfterRelaunch], timeout: 2)
        for _ in 0..<100 where try !outbox.pending(for: scope).isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(try outbox.pending(for: scope).isEmpty)
        let bodies = await transport.bodies
        XCTAssertEqual(bodies.count, 2)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try bodies.map { try decoder.decode(PlaybackListen.self, from: $0) }, [report, report])
    }

    @MainActor
    func testActivitySendsCurrentStatesOnlyWhileOnline() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let response = StreamTestTransport.Response(status: 200, headers: [:], body: Data())
        let transport = StreamTestTransport([.info(), response, .info(), response, .info(), response])
        let reporting = PlaybackReporting(outbox: .init(root: root), api: .init(transport: transport))
        reporting.update(session: deviceSession(), online: false)
        let song = track("song")
        reporting.publish(state: .playing, track: song, duration: 100, position: 4)
        let offline = await transport.requests
        XCTAssertTrue(offline.isEmpty)
        reporting.update(session: deviceSession(), online: true)
        func requests(after expectedCount: Int) async throws -> [URLRequest] {
            for _ in 0..<100 {
                let requests = await transport.requests
                if requests.count >= expectedCount { return requests }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw URLError(.timedOut)
        }
        reporting.publish(state: .playing, track: song, duration: 100, position: 6)
        _ = try await requests(after: 2)
        reporting.publish(state: .playing, track: song, duration: 100, position: 7)
        reporting.publish(state: .paused, track: song, duration: 100, position: 7)
        _ = try await requests(after: 4)
        reporting.update(session: nil, online: true)
        let posts = try await requests(after: 6).filter { $0.httpMethod == "POST" }
        XCTAssertEqual(posts.map { $0.url?.path }, Array(repeating: "/music/api/activity/playback", count: 3))
        let bodies = try posts.map { try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap($0.httpBody)) as? [String: Any]) }
        XCTAssertEqual(bodies.compactMap { $0["state"] as? String }, ["playing", "paused", "stopped"])
        XCTAssertEqual(Set(bodies.compactMap { $0["player"] as? String }).count, 1)
        XCTAssertEqual(bodies.first?["position"] as? Int, 6)
        XCTAssertEqual((bodies.first?["track"] as? [String: Any])?["track_id"] as? String, "song")
        XCTAssertTrue(try PlaybackListenOutbox(root: root).pending(for: scope).isEmpty)
    }

    @MainActor
    func testListeningCountsPlaybackAcrossPauseAndRestoreWithoutCountingSeekOrReplayingListen() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let outbox = PlaybackListenOutbox(root: root)
        let fixture = PlaybackFixture(reporting: PlaybackReporting(outbox: outbox))
        let song = track("song")
        fixture.network.update?(.unavailable)
        await fixture.controller.updateSession(deviceSession()) { [song] }
        let starts = expectation(description: "Playback starts")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([song])
        await fulfillment(of: [starts], timeout: 2)
        fixture.controller.seek(to: 80)
        fixture.engine.onEvent?(.position(80, duration: 100))
        fixture.engine.onEvent?(.position(81, duration: 100))
        fixture.controller.pause()
        fixture.engine.onEvent?(.position(100, duration: 100))
        XCTAssertTrue(try outbox.pending(for: scope).isEmpty)
        fixture.controller.seek(to: 0)
        fixture.engine.onPlay = nil
        fixture.controller.play()
        for position in 0...49 {
            fixture.engine.onEvent?(.position(Double(position), duration: 100))
        }
        let files = try outbox.pending(for: scope)
        XCTAssertEqual(files.count, 1)

        let restarted = PlaybackFixture(store: fixture.store, reporting: PlaybackReporting(outbox: outbox))
        restarted.network.update?(.unavailable)
        await restarted.controller.updateSession(deviceSession()) { [song] }
        let resumed = expectation(description: "Playback resumes")
        restarted.engine.onPlay = { resumed.fulfill() }
        restarted.controller.play()
        await fulfillment(of: [resumed], timeout: 2)
        for position in 50...100 {
            restarted.engine.onEvent?(.position(Double(position), duration: 100))
        }
        XCTAssertEqual(try outbox.pending(for: scope), files)
    }

    func testMeasuredNormalizationBoostsQuietPCMAndProtectsPeak() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_000))
        buffer.frameLength = 1_000
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        for index in 0..<1_000 { channel[index] = 0.05 }
        func writeFixture() throws {
            let writer = try AVAudioFile(forWriting: url, settings: format.settings)
            try writer.write(from: buffer)
        }
        try writeFixture()
        let quiet = try XCTUnwrap(PlaybackLevelMeasurement.measure(url))
        XCTAssertEqual(quiet.gain(for: .normal), 2.518, accuracy: 0.01)
        XCTAssertEqual(quiet.gain(for: .off), 1)

        channel[0] = -1
        try writeFixture()
        let peak = try XCTUnwrap(PlaybackLevelMeasurement.measure(url))
        XCTAssertEqual(peak.peak, 1, accuracy: 0.001)
        XCTAssertEqual(peak.gain(for: .maximum), PlaybackLevelMeasurement.peakLimit, accuracy: 0.001)
        var output: [Float] = [-1, 0.1, 1, .infinity]
        output.withUnsafeMutableBufferPointer { PlaybackLevelMeasurement.process($0, gain: 2) }
        XCTAssertEqual(output, [-PlaybackLevelMeasurement.peakLimit, 0.2, PlaybackLevelMeasurement.peakLimit, 0])
    }

    @MainActor
    func testStopAndClearEmptiesQueueAndDoesNotRestoreIt() async throws {
        let fixture = PlaybackFixture()
        let session = deviceSession()
        let first = track("first")
        let second = track("second")
        await fixture.controller.updateSession(session) { [first, second] }
        fixture.controller.replaceQueue([first, second], startingAt: 1, autoplay: false)
        fixture.controller.seek(to: 48)

        fixture.controller.stopAndClear()

        XCTAssertNil(fixture.controller.queue.current)
        XCTAssertNil(fixture.controller.podcast)
        XCTAssertEqual(fixture.controller.phase, .idle)
        XCTAssertEqual(fixture.controller.position, 0)

        let restarted = PlaybackFixture(store: fixture.store)
        await restarted.controller.updateSession(session) { [first, second] }
        XCTAssertTrue(restarted.controller.queue.entries.isEmpty)
        XCTAssertNil(restarted.controller.queue.current)
    }

    func testRemoveAllListenReportsClearsEveryScopeAndAcceptsNewReports() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let outbox = PlaybackListenOutbox(root: root)
        let other = LibraryScope(serverID: "server", username: "someone", deviceID: "device")
        let playedAt = Date(timeIntervalSince1970: 1_760_000_000)
        try outbox.insert(PlaybackListen(trackID: "song", playID: UUID(), playedAt: playedAt), for: scope)
        try outbox.insert(PlaybackListen(trackID: "other", playID: UUID(), playedAt: playedAt), for: other)
        XCTAssertEqual(try outbox.pending(for: scope).count, 1)

        try outbox.removeAll()

        XCTAssertTrue(try outbox.pending(for: scope).isEmpty)
        XCTAssertTrue(try outbox.pending(for: other).isEmpty)
        let replacement = PlaybackListen(trackID: "fresh", playID: UUID(), playedAt: playedAt)
        try outbox.insert(replacement, for: scope)
        let files = try outbox.pending(for: scope)
        XCTAssertEqual(try files.map(outbox.report(at:)), [replacement])
        XCTAssertNoThrow(try outbox.removeAll())
        XCTAssertNoThrow(try outbox.removeAll())
    }

    func testCacheRemoveAllForcesReadsToFetchAgain() async throws {
        let cache = PlaybackCache()
        let representation = PlaybackCache.Representation(
            scope: scope, url: URL(string: "https://music.local/music/api/stream")!,
            validator: "version", length: 8, mediaType: "public.mp3")
        let counter = CacheFetchCounter()
        let fetch: @Sendable (ClosedRange<Int64>) async throws -> Data = { range in
            await counter.increment()
            return Data(repeating: 4, count: Int(range.count))
        }
        _ = try await cache.read(0...7, representation: representation, fetch: fetch)
        _ = try await cache.read(0...7, representation: representation, fetch: fetch)
        let cachedFetches = await counter.value
        XCTAssertEqual(cachedFetches, 1)

        await cache.removeAll()

        let bytes = try await cache.read(0...7, representation: representation, fetch: fetch)
        XCTAssertEqual(bytes, Data(repeating: 4, count: 8))
        let refetches = await counter.value
        XCTAssertEqual(refetches, 2)
    }

    func testClearRecentFailuresRemovesOnlyFailureHistory() async throws {
        let defaults = UserDefaults.standard
        let failuresKey = "debug.networkOverlay.recentFailures"
        let enabledKey = "debug.networkOverlay.enabled"
        let savedFailures = defaults.object(forKey: failuresKey)
        let savedEnabled = defaults.object(forKey: enabledKey)
        defer {
            defaults.set(savedFailures, forKey: failuresKey)
            defaults.set(savedEnabled, forKey: enabledKey)
        }
        defaults.removeObject(forKey: failuresKey)
        defaults.set(true, forKey: enabledKey)

        let coordinator = NetworkOperationCoordinator(limit: 1)
        await coordinator.recordFailure("Stream failed")
        let recorded = await coordinator.snapshot().recentFailures
        XCTAssertEqual(recorded.count, 1)
        XCTAssertTrue(recorded.first?.hasSuffix("Stream failed") == true)
        XCTAssertNotNil(defaults.object(forKey: failuresKey))

        await coordinator.clearRecentFailures()

        let cleared = await coordinator.snapshot().recentFailures
        XCTAssertTrue(cleared.isEmpty)
        XCTAssertNil(defaults.object(forKey: failuresKey))
        XCTAssertTrue(defaults.bool(forKey: enabledKey))
    }

    private var scope: LibraryScope { LibraryScope(serverID: "server", username: "listener", deviceID: "device") }

    func testPodcastRequestsRequireCapabilityAndUseClientRoutes() async throws {
        for capability in ["{}", #"{"podcasts":false}"#] {
            let transport = StreamTestTransport([.podcastInfo(capability)])
            do {
                _ = try await PodcastsAPI(transport: transport).shows(session: deviceSession())
                XCTFail("Expected the podcast capability gate")
            } catch {
                XCTAssertEqual(error as? PodcastAPIError, .unsupported)
            }
            let requests = await transport.requests
            XCTAssertEqual(requests.map { $0.url?.path }, ["/music/api/server/info"])
            XCTAssertNil(requests[0].value(forHTTPHeaderField: "Authorization"))
        }

        let episode = Self.podcastEpisodeJSON
        let show = #"{"id":9,"name":"Series","author":"Host"}"#
        let info = StreamTestTransport.Response.podcastInfo()
        let transport = StreamTestTransport([
            info, .json("[\(show)]"),
            info, .json(#"{"show":\#(show),"episodes":[\#(episode)]}"#),
            info, .json(episode.replacingOccurrences(of: #""filename":null"#, with: #""filename":"Podcasts/Series/Episode.mp3""#)),
            info, .json(episode)
        ])
        let api = PodcastsAPI(transport: transport)
        let shows = try await api.shows(session: deviceSession())
        XCTAssertEqual(shows.map(\.name), ["Series"])
        let page = try await api.episodes(showID: 9, session: deviceSession())
        XCTAssertEqual(page.episodes.first?.positionSeconds, 41)
        let downloaded = try await api.download(episodeID: 17, session: deviceSession())
        XCTAssertTrue(downloaded.isDownloaded)
        _ = try await api.savePlayback(episodeID: 17, position: 51.5, played: true, session: deviceSession())

        let requests = await transport.requests.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        XCTAssertEqual(requests.map(\.httpMethod), ["GET", "GET", "POST", "PUT"])
        XCTAssertEqual(requests.compactMap { $0.url?.path }, [
            "/music/api/podcasts/shows", "/music/api/podcasts/shows/9/episodes",
            "/music/api/podcasts/episodes/17/download", "/music/api/podcasts/episodes/17/playback"
        ])
        XCTAssertTrue(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer playback-test-token" })
        let body = try XCTUnwrap(requests.last?.httpBody)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(payload["position_seconds"] as? Double, 51.5)
        XCTAssertEqual(payload["played"] as? Bool, true)
    }

    func testPodcastStreamUsesPublisherWithoutPairingCredentialsAndRangesForServerCopy() async throws {
        let episode = try Self.podcastEpisode()
        let info = StreamTestTransport.Response.podcastInfo()
        let transport = StreamTestTransport([
            info, info, .range("0-1/8", bytes: [0, 1], mime: "audio/mpeg"), .range("3-4/8", bytes: [3, 4], mime: "audio/mpeg")
        ])
        let api = PodcastsAPI(transport: transport)
        let published = try await api.stream(episode: episode, session: deviceSession())
        XCTAssertEqual(published.directURL?.absoluteString, "https://publisher.test/audio.mp3")
        var requests = await transport.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertNil(requests[0].value(forHTTPHeaderField: "Authorization"))

        let download = try Self.podcastEpisode(filename: "Podcasts/Series/Episode #1.mp3")
        let saved = try await api.stream(episode: download, session: deviceSession())
        XCTAssertNil(saved.directURL)
        let bytes = try await saved.read(3...4)
        XCTAssertEqual(bytes, Data([3, 4]))
        requests = await transport.requests
        XCTAssertEqual(requests[2].url?.absoluteString, "https://music.local/music/downloads/Podcasts/Series/Episode%20%231.mp3")
        XCTAssertEqual(requests[2].value(forHTTPHeaderField: "Authorization"), "Bearer playback-test-token")
        XCTAssertEqual(requests[3].value(forHTTPHeaderField: "If-Range"), "\"file-v1\"")
    }

    @MainActor
    func testEpisodeResumesReportsProgressAndHandsBackToMusic() async throws {
        let episode = try Self.podcastEpisode()
        let show = PodcastShow(id: 9, name: "Series", author: "Host", description: nil,
                               artworkURL: nil, episodeCount: 1, downloadedCount: 0)
        let podcasts = TestPodcasts(episode: episode)
        let outboxRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: outboxRoot) }
        let reporter = PlaybackReporting(outbox: PlaybackListenOutbox(root: outboxRoot),
            defaults: UserDefaults(suiteName: "DowntifyTests.\(UUID().uuidString)")!)
        let fixture = PlaybackFixture(reporting: reporter, podcasts: podcasts)
        let session = deviceSession()
        let song = track("17")
        await fixture.controller.updateSession(session) { [] }
        reporter.update(session: session, online: false)
        let initialMusicStarted = expectation(description: "Music playing before handoff")
        fixture.engine.onPlay = { initialMusicStarted.fulfill() }
        fixture.controller.replaceQueue([song])
        await fulfillment(of: [initialMusicStarted], timeout: 2)
        fixture.controller.seek(to: 12)
        fixture.engine.onEvent?(.position(12, duration: 100))
        fixture.engine.onEvent?(.position(13, duration: 100))
        fixture.engine.onEvent?(.position(14, duration: 100))
        fixture.controller.persist()
        XCTAssertEqual(fixture.store.load(for: scope)?.listen?.elapsed, 2)
        let initialResets = fixture.engine.resets

        let episodeStarted = expectation(description: "Episode loaded")
        fixture.engine.onPlay = { episodeStarted.fulfill() }
        fixture.controller.playEpisode(episode, from: show, session: session)
        await fulfillment(of: [episodeStarted], timeout: 2)
        fixture.engine.onPlay = nil
        XCTAssertEqual(fixture.engine.loads, [0, 41])
        XCTAssertGreaterThan(fixture.engine.resets, initialResets)
        XCTAssertEqual(fixture.remote.metadata?.podcast?.episode.id, 17)
        XCTAssertNil(fixture.remote.metadata?.track)
        XCTAssertFalse(fixture.remote.metadata?.canSkipNext ?? true)

        for seconds in 42...50 { fixture.engine.onEvent?(.position(Double(seconds), duration: 120)) }
        let initialReports = await podcasts.reports
        XCTAssertEqual(initialReports, [])
        fixture.engine.onEvent?(.position(51, duration: 120))
        await fulfillment(of: [podcasts.firstReport], timeout: 2)
        fixture.remote.onCommand?(.seek(86))
        XCTAssertEqual(fixture.engine.seeks.last, 86)
        await fulfillment(of: [podcasts.secondReport], timeout: 2)
        fixture.remote.onCommand?(.pause)
        XCTAssertEqual(fixture.controller.phase, .paused)
        XCTAssertFalse(fixture.audio.active)
        await fulfillment(of: [podcasts.thirdReport], timeout: 2)

        fixture.remote.onCommand?(.play)
        fixture.engine.onEvent?(.ended)
        await fulfillment(of: [podcasts.fourthReport], timeout: 2)
        fixture.controller.play()
        fixture.controller.persist()
        XCTAssertEqual(fixture.store.load(for: scope)?.listen?.elapsed, 2,
                       "Restarting an ended episode must preserve the suspended music listen checkpoint")
        let reports = await podcasts.reports
        XCTAssertEqual(reports, [
            .init(position: 51, played: false), .init(position: 86, played: false),
            .init(position: 86, played: false), .init(position: 120, played: true)
        ])
        fixture.controller.returnToMusic()
        XCTAssertNil(fixture.controller.podcast)
        XCTAssertEqual(fixture.controller.position, 14)
        XCTAssertEqual(fixture.remote.metadata?.track, song)
        XCTAssertFalse(fixture.audio.active)
        let musicStarted = expectation(description: "Music loaded")
        fixture.engine.onPlay = { musicStarted.fulfill() }
        fixture.controller.play()
        await fulfillment(of: [musicStarted], timeout: 2)
        XCTAssertEqual(fixture.engine.loads, [0, 41, 14])
    }

    private static let podcastEpisodeJSON = #"{"id":17,"show_id":9,"title":"Episode","duration_seconds":120,"enclosure_url":"https://publisher.test/audio.mp3","filename":null,"position_seconds":41,"played":false}"#

    private static func podcastEpisode(filename: String? = nil) throws -> PodcastEpisode {
        let json = filename.map {
            podcastEpisodeJSON.replacingOccurrences(of: #""filename":null"#, with: #""filename":"\#($0)""#)
        } ?? podcastEpisodeJSON
        return try JSONDecoder().decode(PodcastEpisode.self, from: Data(json.utf8))
    }

    @MainActor
    func testNowPlayingIndicatorFollowsQueueAndIgnoresPositionTicks() async throws {
        let episode = try Self.podcastEpisode()
        let show = PodcastShow(id: 9, name: "Series", author: "Host", description: nil,
                               artworkURL: nil, episodeCount: 1, downloadedCount: 0)
        let fixture = PlaybackFixture(podcasts: TestPodcasts(episode: episode))
        let session = deviceSession()
        let first = track("first"), second = track("second")
        let indicator = fixture.controller.nowPlaying
        await fixture.controller.updateSession(session) { [] }
        XCTAssertNil(indicator.currentID)

        let starts = expectation(description: "First track starts")
        fixture.engine.onPlay = { starts.fulfill() }
        fixture.controller.replaceQueue([first, second])
        await fulfillment(of: [starts], timeout: 3)
        XCTAssertTrue(indicator.isCurrent(first))
        XCTAssertTrue(indicator.isPlaying)

        var changes = 0
        let subscription = indicator.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }
        for seconds in 1...5 { fixture.engine.onEvent?(.position(Double(seconds), duration: 100)) }
        XCTAssertEqual(changes, 0, "Position ticks must not re-render list rows")

        let advances = expectation(description: "Next track starts")
        fixture.engine.onPlay = { advances.fulfill() }
        fixture.controller.skipNext()
        await fulfillment(of: [advances], timeout: 3)
        XCTAssertTrue(indicator.isCurrent(second))
        XCTAssertFalse(indicator.isCurrent(first))
        XCTAssertTrue(indicator.isPlaying)

        fixture.controller.pause()
        XCTAssertTrue(indicator.isCurrent(second), "A paused song stays highlighted")
        XCTAssertFalse(indicator.isPlaying)

        let episodeStarted = expectation(description: "Episode loaded")
        fixture.engine.onPlay = { episodeStarted.fulfill() }
        fixture.controller.playEpisode(episode, from: show, session: session)
        await fulfillment(of: [episodeStarted], timeout: 3)
        fixture.engine.onPlay = nil
        XCTAssertNil(indicator.currentID, "Podcasts do not highlight songs")
        XCTAssertFalse(indicator.isPlaying)

        await fixture.controller.updateSession(nil) { [] }
        XCTAssertNil(indicator.currentID)
    }

    @MainActor
    func testPlayNextAndMoveUpcomingKeepCurrentEntryAndPersist() {
        let fixture = PlaybackFixture()
        let tracks = ["a", "b", "c"].map { track($0) }
        fixture.controller.replaceQueue(tracks, autoplay: false)
        let currentID = fixture.controller.queue.currentID
        fixture.controller.playNext([track("n")])
        XCTAssertEqual(fixture.controller.queue.order.map { $0.item.libraryTrack?.id }, ["a", "n", "b", "c"])
        XCTAssertEqual(fixture.controller.queue.currentID, currentID)
        let last = fixture.controller.queue.order[3].id
        fixture.controller.moveUpcoming(last, toUpcomingOffset: 0)
        XCTAssertEqual(fixture.controller.queue.order.map { $0.item.libraryTrack?.id }, ["a", "c", "n", "b"])
        XCTAssertEqual(fixture.controller.queue.currentID, currentID)
    }

    @MainActor
    func testPlayNextOnEmptyQueueSelectsWithoutAutoplay() {
        let fixture = PlaybackFixture()
        fixture.controller.playNext([track("solo")])
        XCTAssertEqual(fixture.controller.queue.current?.item.libraryTrack?.id, "solo")
        XCTAssertNotEqual(fixture.controller.phase, .playing)
    }

    private func track(_ id: String) -> LibraryTrack {
        LibraryTrack(id: id, file: "\(id).mp3", title: id, artist: "Artist", artists: ["Artist"], album: "Album",
                     albumArtist: "Artist", albumID: "album", artistID: "artist", trackNumber: 1, year: "2026",
                     duration: 100, codec: "mp3", bitrate: 128_000, sampleRate: 44_100, channels: 2, size: 100,
                     added: 0, hasCover: false, isExplicit: false, playlists: [])
    }

    private func deviceSession(base: String = "https://music.local/music") -> DeviceSession {
        DeviceSession(baseAddress: base, serverID: "server", serverName: "Music", deviceID: "device",
                      username: "listener", role: nil, token: "playback-test-token", allowsInsecureHTTP: false)
    }

    private func serverInfo(formats: [String], bitrates: [Int], available: Bool = true) throws -> MobileAPIV1.ServerInfoDTO {
        let body: [String: Any] = [
            "product": "Downtify", "api_version": 1, "server_id": "server",
            "capabilities": ["transcoding": ["available": available, "formats": formats, "bitrates": bitrates]]
        ]
        return try JSONDecoder().decode(MobileAPIV1.ServerInfoDTO.self, from: JSONSerialization.data(withJSONObject: body))
    }

    @MainActor
    func testAVFoundationLoadsSavedWaveDirectlyWithoutRangeReads() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")
        let bytes = waveFixture()
        try bytes.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let stream = PlaybackStream(contentType: UTType.wav.identifier, fileExtension: "wav", length: Int64(bytes.count),
                                    quality: .original, availableQualities: [.original], fileURL: url) { _ in
            XCTFail("The player should read the local asset directly")
            throw PlaybackFailure.network
        }
        let engine = AVPlaybackEngine()
        defer { engine.reset() }
        try await engine.load(stream, at: 0)
    }

    /// Real engine and controller: near the end of a song the next one starts while the first fades out.
    @MainActor
    func testCrossfadeEndToEndStartsTheNextSongWhileTheFirstFadesOut() async throws {
        let first = track("crossfade-first"), second = track("crossfade-second")
        let resolver = try LocalToneResolver(tones: [first.id: (440, 11), second.id: (880, 11)])
        defer { resolver.removeFiles() }
        let engine = AVPlaybackEngine()
        let controller = PlaybackController(engine: engine, resolver: resolver, audioSession: SystemPlaybackAudioSession(),
                                            remote: TestRemoteControls(), store: TestPlaybackStore(),
                                            networkMonitor: TestNetworkMonitor(), verifySession: { _ in })
        defer { controller.stopAndClear(); engine.reset() }
        controller.setCrossfade(2)
        await controller.updateSession(deviceSession()) { [] }
        controller.replaceQueue([first, second])
        try await waitFor { controller.phase == .playing && (controller.duration ?? 0) > 10 }
        controller.seek(to: (controller.duration ?? 11) - 3)

        try await waitFor(timeout: 6) { controller.queue.current?.track.id == second.id }
        let fading = Mirror(reflecting: engine).children.first { $0.label == "outgoing" }?.value
        let fadingPlayer = fading.flatMap { Mirror(reflecting: $0).children.first?.value }
            .flatMap { Mirror(reflecting: $0).children.first { $0.label == "player" }?.value as? AVPlayer }
        XCTAssertEqual(fadingPlayer?.rate, 1, "the first song is still playing under the second")
        XCTAssertLessThan(controller.position, 1.5, "the second song starts from its beginning")
        try await waitFor { controller.phase == .playing }
        try await waitFor(timeout: 4) {
            Mirror(reflecting: engine).children.first { $0.label == "outgoing" }.map { "\($0.value)" } == "nil"
        }
        XCTAssertEqual(controller.queue.current?.track.id, second.id)
    }

    /// Real engine and controller: when the queue runs out, Autoplay's songs are queued and played.
    @MainActor
    func testAutoplayEndToEndPlaysTheSuggestedSongAfterTheQueueEnds() async throws {
        let first = track("autoplay-first"), suggested = track("autoplay-suggested")
        let resolver = try LocalToneResolver(tones: [first.id: (440, 2), suggested.id: (660, 2)])
        defer { resolver.removeFiles() }
        let engine = AVPlaybackEngine()
        let controller = PlaybackController(engine: engine, resolver: resolver, audioSession: SystemPlaybackAudioSession(),
                                            remote: TestRemoteControls(), store: TestPlaybackStore(),
                                            networkMonitor: TestNetworkMonitor(), verifySession: { _ in })
        defer { controller.stopAndClear(); engine.reset() }
        controller.setAutoplay(true)
        var seeds: [PlaybackItem.MediaID] = []
        controller.autoplayProvider = { seed in
            seeds.append(seed.mediaID)
            return [.library(suggested)]
        }
        await controller.updateSession(deviceSession()) { [] }
        controller.replaceQueue([first])
        try await waitFor(timeout: 8) {
            controller.queue.current?.track.id == suggested.id && controller.phase == .playing
        }
        // Seeded from the song that ended the queue, then again from the suggested song so playback keeps going.
        XCTAssertEqual(seeds.prefix(2), [PlaybackItem.library(first).mediaID, PlaybackItem.library(suggested).mediaID])
        XCTAssertEqual(controller.queue.order.map(\.item.mediaID),
                       [PlaybackItem.library(first).mediaID, PlaybackItem.library(suggested).mediaID])
    }

    @MainActor
    private func waitFor(timeout: TimeInterval = 5, _ condition: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Timed out waiting for playback") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func waveFixture(seconds: Int = 1) -> Data {
        let samples = Data(repeating: 0, count: seconds * 16_000)
        var wave = Data()
        func write(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { wave.append(contentsOf: $0) } }
        func writeShort(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { wave.append(contentsOf: $0) } }
        wave.append(contentsOf: "RIFF".utf8)
        write(UInt32(samples.count + 36))
        wave.append(contentsOf: "WAVEfmt ".utf8)
        write(16)
        writeShort(1)
        writeShort(1)
        write(8_000)
        write(16_000)
        writeShort(2)
        writeShort(16)
        wave.append(contentsOf: "data".utf8)
        write(UInt32(samples.count))
        wave.append(samples)
        return wave
    }
}

private actor NetworkTestGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false

    func wait() async {
        guard !released else { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}

private actor NetworkStartOrder {
    private(set) var values: [String] = []
    func add(_ value: String) { values.append(value) }
}

private actor NetworkPreemptionProbe {
    private(set) var count = 0
    func record() { count += 1 }
}

private actor ReadRanges {
    private(set) var values: [ClosedRange<Int64>] = []
    func record(_ range: ClosedRange<Int64>) { values.append(range) }
}

private actor StreamTestTransport: HTTPDataLoading {
    struct Response {
        let status: Int
        let headers: [String: String]
        let body: Data

        static func info(id: String = "server") -> Self {
            Response(status: 200, headers: ["Content-Type": "application/json"],
                     body: Data("""
                       {"product":"Downtify","api_version":1,"server_id":"\(id)",
                        "capabilities":{"transcoding":{"available":true,"formats":["aac"],"bitrates":[128]}}}
                       """.utf8))
        }

        static func json(_ body: String) -> Self {
            Response(status: 200, headers: ["Content-Type": "application/json"], body: Data(body.utf8))
        }

        static func podcastInfo(_ capabilities: String = #"{"podcasts":true}"#) -> Self {
            json(#"{"product":"Downtify","api_version":1,"server_id":"server","capabilities":\#(capabilities)}"#)
        }

        static func range(_ range: String, bytes: [UInt8], mime: String = "audio/mp4", original: Bool = false) -> Self {
            Response(status: 206,
                     headers: ["Content-Range": "bytes \(range)", "Content-Type": mime, "ETag": "\"file-v1\"",
                               "X-Downtify-Transcoded": original ? "no" : "aac/128"], body: Data(bytes))
        }
    }

    private var responses: [Response]
    private(set) var requests: [URLRequest] = []

    init(_ responses: [Response]) { self.responses = responses }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        guard !responses.isEmpty, let url = request.url else { throw APIError.invalidResponse }
        let result = responses.removeFirst()
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: result.status, httpVersion: nil,
                                                     headerFields: result.headers))
        return (result.body, response)
    }
}

private actor PreloadTestResolver: PlaybackStreamResolving {
    private(set) var attempts: [String] = []
    private(set) var reading: String?
    private(set) var cancelled: [String] = []
    private var failOnce: String?
    private let blocked: Set<String>

    init(failOnce: String? = nil, blocked: Set<String> = []) {
        self.failOnce = failOnce
        self.blocked = blocked
    }

    func resolve(track: LibraryTrack, quality: PlaybackQuality, session: DeviceSession) async throws -> PlaybackStream {
        stream(quality: quality) { Data(repeating: 1, count: Int($0.count)) }
    }

    func preloadSource(for item: PlaybackItem, quality: PlaybackQuality, session: DeviceSession) async throws -> PlaybackStream {
        let id = try XCTUnwrap(item.libraryTrack?.id)
        attempts.append(id)
        if failOnce == id {
            failOnce = nil
            throw PlaybackFailure.network
        }
        return stream(quality: quality) { range in try await self.read(range, for: id) }
    }

    private func stream(quality: PlaybackQuality,
                        read: @escaping @Sendable (ClosedRange<Int64>) async throws -> Data) -> PlaybackStream {
        PlaybackStream(contentType: "public.mp3", fileExtension: "mp3", length: 8, quality: quality,
                       availableQualities: [.original, quality], read: read)
    }

    private func read(_ range: ClosedRange<Int64>, for id: String) async throws -> Data {
        reading = id
        if blocked.contains(id) {
            do {
                try await Task.sleep(for: .seconds(60))
            } catch is CancellationError {
                cancelled.append(id)
                throw CancellationError()
            }
        }
        return Data(repeating: 1, count: Int(range.count))
    }
}

private actor PreloadAudioTransport: HTTPDataLoading {
    let audio: Data
    private var disconnected = false
    private(set) var requestsAfterDisconnect = 0

    init(audio: Data) { self.audio = audio }

    func disconnect() { disconnected = true }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        if disconnected {
            requestsAfterDisconnect += 1
            throw APIError.transportFailure
        }

        let url = try XCTUnwrap(request.url)
        let result: StreamTestTransport.Response
        if url.path.hasSuffix("/api/server/info") {
            result = .info()
        } else {
            let range = try XCTUnwrap(request.value(forHTTPHeaderField: "Range")?.dropFirst(6))
                .split(separator: "-").compactMap { Int($0) }
            guard range.count == 2, range[0] <= range[1], range[0] < audio.count else {
                throw PlaybackFailure.invalidStream
            }
            let end = min(range[1], audio.count - 1)
            result = .range("\(range[0])-\(end)/\(audio.count)",
                            bytes: Array(audio[range[0]...end]), mime: "audio/wav", original: true)
        }
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: result.status, httpVersion: nil,
                                                     headerFields: result.headers))
        return (result.body, response)
    }
}

private actor ListenRetryTransport: HTTPDataLoading {
    private(set) var bodies: [Data] = []
    private let onFirst: @Sendable () -> Void
    private let onRetry: @Sendable () -> Void

    init(onFirst: @escaping @Sendable () -> Void, onRetry: @escaping @Sendable () -> Void) {
        self.onFirst = onFirst
        self.onRetry = onRetry
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try XCTUnwrap(request.url)
        if url.path.hasSuffix("/api/server/info") {
            let info = StreamTestTransport.Response.info()
            return (info.body, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                           headerFields: info.headers)))
        }
        XCTAssertEqual(url.path, "/music/api/discover/listens")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer playback-test-token")
        bodies.append(try XCTUnwrap(request.httpBody))
        if bodies.count == 1 {
            onFirst()
            throw URLError(.networkConnectionLost)
        }
        onRetry()
        return (Data(), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
    }
}

@MainActor
private struct PlaybackFixture {
    let engine = TestPlaybackEngine()
    let audio = TestAudioSession()
    let network = TestNetworkMonitor()
    let remote = TestRemoteControls()
    let resolver = TestStreamResolver()
    let store: TestPlaybackStore
    let controller: PlaybackController

    init(playbackResolver: (any PlaybackStreamResolving)? = nil, preloadCache: PlaybackPreloadCache? = nil,
         store: TestPlaybackStore? = nil, reporting: PlaybackReporting? = nil,
         podcasts: any PodcastPlaybackServing = PodcastsAPI()) {
        self.store = store ?? TestPlaybackStore()
        controller = PlaybackController(engine: engine, resolver: playbackResolver ?? resolver, audioSession: audio, remote: remote,
                                        store: self.store, networkMonitor: network, preloadCache: preloadCache,
                                        reporting: reporting, podcasts: podcasts,
                                        verifySession: { _ in })
    }
}

@MainActor
private final class TestPlaybackEngine: PlaybackEngining {
    var onEvent: ((PlaybackEngineEvent) -> Void)?
    var onPlay: (() -> Void)?
    var loads: [TimeInterval] = []
    var localLoads: [Bool] = []
    var seeks: [TimeInterval] = []
    var mediaResets = 0
    var resets = 0

    func load(_ stream: PlaybackStream, at position: TimeInterval) async throws {
        loads.append(position)
        localLoads.append(stream.fileURL != nil)
    }
    func play() {
        onEvent?(.playing)
        onPlay?()
    }
    func pause() {}
    func seek(to position: TimeInterval) { seeks.append(position) }
    func reset() { resets += 1 }
    func resetMediaServices() { mediaResets += 1 }
    var crossfades: [TimeInterval] = []
    func beginCrossfade(over seconds: TimeInterval) { crossfades.append(seconds) }
}

private actor TestPodcasts: PodcastPlaybackServing {
    let firstReport = XCTestExpectation(description: "Ten seconds of episode playback")
    let secondReport = XCTestExpectation(description: "Seek checkpoint")
    let thirdReport = XCTestExpectation(description: "Pause checkpoint")
    let fourthReport = XCTestExpectation(description: "Completion checkpoint")
    private(set) var reports: [PlaybackController.PodcastProgress] = []
    let episode: PodcastEpisode

    init(episode: PodcastEpisode) { self.episode = episode }

    func stream(episode: PodcastEpisode, session: DeviceSession) async throws -> PlaybackStream {
        PlaybackStream(contentType: "public.mp3", fileExtension: "mp3", length: 8, quality: .original,
                       availableQualities: [.original], read: { _ in Data() })
    }

    func savePlayback(episodeID: Int, position: Double, played: Bool?,
                      session: DeviceSession) async throws -> PodcastEpisode {
        XCTAssertEqual(episodeID, episode.id)
        reports.append(.init(position: position, played: played))
        switch reports.count {
        case 1: firstReport.fulfill()
        case 2: secondReport.fulfill()
        case 3: thirdReport.fulfill()
        case 4: fourthReport.fulfill()
        default: break
        }
        return episode
    }
}

private actor TestStreamResolver: PlaybackStreamResolving {
    var qualities: [PlaybackQuality] = []

    func resolve(track: LibraryTrack, quality: PlaybackQuality, session: DeviceSession) async throws -> PlaybackStream {
        qualities.append(quality)
        return PlaybackStream(contentType: "public.mp3", fileExtension: "mp3", length: 8, quality: quality,
                              availableQualities: [.original, quality], read: { _ in Data() })
    }
}

@MainActor
/// Serves each track as a local sine-wave file, so the real engine plays real audio without a server.
private final class LocalToneResolver: PlaybackStreamResolving, @unchecked Sendable {
    private let files: [String: URL]

    init(tones: [String: (frequency: Double, seconds: Double)]) throws {
        var files: [String: URL] = [:]
        for (id, tone) in tones {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(id)-\(UUID().uuidString).caf")
            let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
            let frames = AVAudioFrameCount(tone.seconds * 44_100)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            buffer.frameLength = frames
            for channel in 0..<2 {
                let data = buffer.floatChannelData![channel]
                for frame in 0..<Int(frames) {
                    data[frame] = 0.05 * Float(sin(2 * Double.pi * tone.frequency * Double(frame) / 44_100))
                }
            }
            try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
            files[id] = url
        }
        self.files = files
    }

    func removeFiles() { files.values.forEach { try? FileManager.default.removeItem(at: $0) } }

    private func stream(_ id: String) throws -> PlaybackStream {
        guard let url = files[id] else { throw PlaybackFailure.invalidStream }
        let length = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        return PlaybackStream(contentType: "com.apple.coreaudio-format", fileExtension: "caf", length: length,
                              quality: .original, availableQualities: [.original], fileURL: url) { _ in Data() }
    }

    func localStream(for item: PlaybackItem, quality: PlaybackQuality, session: DeviceSession,
                     allowAlternateQuality: Bool) async -> PlaybackStream? { nil }
    func resolve(track: LibraryTrack, quality: PlaybackQuality, session: DeviceSession) async throws -> PlaybackStream {
        try stream(track.id)
    }
    func resolve(catalogSong: CatalogSong, quality: PlaybackQuality, session: DeviceSession) async throws -> PlaybackStream {
        throw PlaybackFailure.invalidStream
    }
    func preloadSource(for item: PlaybackItem, quality: PlaybackQuality, session: DeviceSession) async throws -> PlaybackStream {
        throw PlaybackFailure.invalidStream
    }
}

private final class TestAudioSession: PlaybackAudioSession {
    var onEvent: ((PlaybackAudioEvent) -> Void)?
    var active = false
    var activationFails = false
    func activate() throws {
        if activationFails { throw PlaybackFailure.audioSession }
        active = true
    }
    func deactivate() { active = false }
}

@MainActor
private final class TestNetworkMonitor: PlaybackNetworkMonitoring {
    var update: (@MainActor (PlaybackNetwork) -> Void)?
    func start(_ update: @escaping @MainActor (PlaybackNetwork) -> Void) { self.update = update }
}

@MainActor
private final class TestRemoteControls: PlaybackRemoteControlling {
    var onCommand: ((PlaybackRemoteCommand) -> Void)?
    var metadata: PlaybackMetadata?
    func publish(_ metadata: PlaybackMetadata?) { self.metadata = metadata }
}

@MainActor
private final class TestPlaybackStore: PlaybackStateStoring {
    private var queues: [(LibraryScope, SavedPlaybackQueue)] = []
    private var qualities = PlaybackQualities()

    func load(for scope: LibraryScope) -> SavedPlaybackQueue? { queues.first { $0.0 == scope }?.1 }
    func save(_ queue: SavedPlaybackQueue, for scope: LibraryScope) {
        queues.removeAll { $0.0 == scope }
        queues.append((scope, queue))
    }
    func loadQualities() -> PlaybackQualities { qualities }
    func saveQualities(_ qualities: PlaybackQualities) { self.qualities = qualities }
}

private actor CacheFetchCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}

@MainActor
final class NowPlayingArtworkTests: XCTestCase {
    func testSourceUsesLibraryCoverCatalogHTTPSAndPodcastArtwork() throws {
        XCTAssertEqual(NowPlayingArtworkSource(metadata(.library(track("a", hasCover: true)))), .track(track("a", hasCover: true)))
        XCTAssertNil(NowPlayingArtworkSource(metadata(.library(track("a", hasCover: false)))))
        XCTAssertEqual(NowPlayingArtworkSource(metadata(.catalog(try song(cover: "https://cdn.test/a.jpg")))),
                       .remote(URL(string: "https://cdn.test/a.jpg")!))
        XCTAssertNil(NowPlayingArtworkSource(metadata(.catalog(try song(cover: "http://cdn.test/a.jpg")))))
        XCTAssertNil(NowPlayingArtworkSource(metadata(.catalog(try song(cover: "")))))
        let episode = try JSONDecoder().decode(PodcastEpisode.self, from: Data(Self.episodeJSON.utf8))
        let show = PodcastShow(id: 9, name: "Series", author: "Host", description: nil,
                               artworkURL: "https://cdn.test/show.jpg", episodeCount: 1, downloadedCount: 0)
        let podcast = PlaybackMetadata(item: nil, podcast: PodcastSelection(show: show, episode: episode), position: 0,
                                       duration: nil, isPlaying: true, wantsPlayback: true, queueIndex: 0, queueCount: 1,
                                       canSkipNext: false, canSkipPrevious: false)
        XCTAssertEqual(NowPlayingArtworkSource(podcast), .remote(URL(string: "https://cdn.test/show.jpg")!))
    }

    func testCachedArtworkShowsImmediatelyAndLoadsOncePerItem() async {
        let provider = TestArtworkProvider()
        let cached = UIImage()
        let full = UIImage()
        provider.cached = cached
        provider.result = full
        let coordinator = NowPlayingArtworkCoordinator(provider: provider)
        var loaded: [UIImage] = []
        coordinator.onLoad = { loaded.append($0) }
        let current = metadata(.library(track("a", hasCover: true)))

        XCTAssertTrue(coordinator.update(for: current) === cached)
        XCTAssertTrue(coordinator.update(for: current) === cached)
        await provider.waitForLoads(1)
        await settle { !loaded.isEmpty }

        XCTAssertEqual(provider.loadCount, 1)
        XCTAssertTrue(loaded.first === full)
        XCTAssertTrue(coordinator.update(for: current) === full)
        XCTAssertEqual(provider.loadCount, 1)
    }

    func testFailedLoadKeepsCachedArtwork() async {
        let provider = TestArtworkProvider()
        let cached = UIImage()
        provider.cached = cached
        let coordinator = NowPlayingArtworkCoordinator(provider: provider)
        var loads = 0
        coordinator.onLoad = { _ in loads += 1 }
        let current = metadata(.library(track("a", hasCover: true)))

        _ = coordinator.update(for: current)
        await provider.waitForLoads(1)
        await settle { false }

        XCTAssertEqual(loads, 0)
        XCTAssertTrue(coordinator.update(for: current) === cached)
    }

    func testLoadFinishingAfterItemChangesIsDropped() async {
        let provider = TestArtworkProvider()
        provider.holdsLoads = true
        let coordinator = NowPlayingArtworkCoordinator(provider: provider)
        var loaded: [UIImage] = []
        coordinator.onLoad = { loaded.append($0) }
        let staleImage = UIImage()
        let currentImage = UIImage()

        _ = coordinator.update(for: metadata(.library(track("a", hasCover: true))))
        await provider.waitForLoads(1)
        XCTAssertNil(coordinator.update(for: metadata(.library(track("b", hasCover: true)))))
        await provider.waitForLoads(2)
        provider.releaseOldest(staleImage)
        await settle { false }

        XCTAssertTrue(loaded.isEmpty)
        XCTAssertNil(coordinator.image)

        provider.releaseOldest(currentImage)
        await settle { !loaded.isEmpty }
        XCTAssertEqual(loaded.count, 1)
        XCTAssertTrue(loaded.first === currentImage)
    }

    func testClearingMetadataClearsArtwork() async {
        let provider = TestArtworkProvider()
        provider.cached = UIImage()
        let coordinator = NowPlayingArtworkCoordinator(provider: provider)

        XCTAssertNotNil(coordinator.update(for: metadata(.library(track("a", hasCover: true)))))
        XCTAssertNil(coordinator.update(for: nil))
        XCTAssertNil(coordinator.source)
    }

    /// Lets the coordinator's load task run; stops early once `done` holds.
    private func settle(_ done: () -> Bool) async {
        for _ in 0..<50 where !done() { await Task.yield() }
    }

    private static let episodeJSON = #"{"id":17,"show_id":9,"title":"Episode","duration_seconds":120,"enclosure_url":"https://publisher.test/audio.mp3","filename":null,"position_seconds":0,"played":false}"#

    private func metadata(_ item: PlaybackItem) -> PlaybackMetadata {
        PlaybackMetadata(item: item, position: 0, duration: 100, isPlaying: true, wantsPlayback: true,
                         queueIndex: 0, queueCount: 1, canSkipNext: false, canSkipPrevious: false)
    }

    private func track(_ id: String, hasCover: Bool) -> LibraryTrack {
        LibraryTrack(id: id, file: "\(id).mp3", title: id, artist: "Artist", artists: ["Artist"], album: "Album",
                     albumArtist: "Artist", albumID: "album", artistID: "artist", trackNumber: 1, year: "2026",
                     duration: 100, codec: "mp3", bitrate: 128_000, sampleRate: 44_100, channels: 2, size: 100,
                     added: 0, hasCover: hasCover, isExplicit: false, playlists: [])
    }

    private func song(cover: String) throws -> CatalogSong {
        let json = #"{"source":"youtube","song_id":"s1","name":"Song","artists":["Artist"],"url":"","cover_url":"\#(cover)"}"#
        return try JSONDecoder().decode(CatalogSong.self, from: Data(json.utf8))
    }
}

@MainActor
private final class TestArtworkProvider: NowPlayingArtworkProviding {
    var cached: UIImage?
    var result: UIImage?
    var holdsLoads = false
    private(set) var loadCount = 0
    private var held: [CheckedContinuation<UIImage?, Never>] = []
    private var loadWaiters: [(Int, CheckedContinuation<Void, Never>)] = []

    func cachedArtwork(for source: NowPlayingArtworkSource) -> UIImage? { cached }

    func artwork(for source: NowPlayingArtworkSource) async -> UIImage? {
        loadCount += 1
        let ready = loadWaiters.filter { $0.0 <= loadCount }
        loadWaiters.removeAll { $0.0 <= loadCount }
        ready.forEach { $0.1.resume() }
        guard holdsLoads else { return result }
        return await withCheckedContinuation { held.append($0) }
    }

    func waitForLoads(_ count: Int) async {
        guard loadCount < count else { return }
        await withCheckedContinuation { loadWaiters.append((count, $0)) }
    }

    /// Finishes the oldest held load.
    func releaseOldest(_ image: UIImage?) {
        guard !held.isEmpty else { return }
        held.removeFirst().resume(returning: image)
    }
}
