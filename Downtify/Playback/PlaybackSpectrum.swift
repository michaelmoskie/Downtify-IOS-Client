import Accelerate
import AVFoundation
import Combine
import Foundation
import os

/// Captures played samples from the audio tap and turns them into spectrum bands for the iAmp visualizer.
///
/// The audio tap writes; the main thread reads. The tap only ever *tries* the lock, so the render thread
/// never waits: when the reader holds it, that buffer is skipped, which the display can't notice.
final class PlaybackAnalysisBuffer: @unchecked Sendable {
    static let shared = PlaybackAnalysisBuffer()
    static let capacity = 2048

    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private let storage: UnsafeMutablePointer<Float>
    private var writeIndex = 0
    private var total = 0
    private var sampleRate: Double = 44_100
    private var enabled = false

    init() {
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        storage = .allocate(capacity: Self.capacity)
        storage.initialize(repeating: 0, count: Self.capacity)
    }

    deinit {
        storage.deallocate()
        lock.deallocate()
    }

    /// Turned on while a visualizer is on screen; the tap copies nothing while it is off.
    func setEnabled(_ enabled: Bool) {
        os_unfair_lock_lock(lock)
        self.enabled = enabled
        os_unfair_lock_unlock(lock)
    }

    /// Render thread: appends `frames` frames of interleaved audio with `channels` channels, mixed to mono.
    /// Doesn't allocate or block.
    func write(_ samples: UnsafeBufferPointer<Float>, channels: Int, sampleRate: Double) {
        guard channels > 0, os_unfair_lock_trylock(lock) else { return }
        defer { os_unfair_lock_unlock(lock) }
        guard enabled else { return }
        self.sampleRate = sampleRate
        let frames = samples.count / channels
        let scale = 1 / Float(channels)
        var frame = 0
        while frame < frames {
            var sum: Float = 0
            var channel = 0
            while channel < channels {
                sum += samples[frame * channels + channel]
                channel += 1
            }
            storage[writeIndex] = sum * scale
            writeIndex = (writeIndex + 1) & (Self.capacity - 1)
            frame += 1
        }
        total &+= frames
    }

    /// Copies the newest `destination.count` samples, oldest first. Returns a running sample counter, which
    /// stops changing while nothing plays, and the sample rate.
    func copyLatest(into destination: inout [Float]) -> (total: Int, sampleRate: Double) {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        let count = min(destination.count, Self.capacity)
        var index = (writeIndex - count + Self.capacity) & (Self.capacity - 1)
        for position in 0..<count {
            destination[position] = storage[index]
            index = (index + 1) & (Self.capacity - 1)
        }
        return (total, sampleRate)
    }
}

/// Windowed FFT of the newest samples, grouped into log-spaced bars between 60 Hz and 16 kHz.
struct SpectrumAnalyzer {
    static let size = 1024
    static let bandCount = 19
    /// Bars show -60…0 dBFS.
    static let floorDB: Float = -60

    private let fft: vDSP.FFT<DSPSplitComplex>
    private let window: [Float]

    init() {
        fft = vDSP.FFT(log2n: vDSP_Length(log2(Double(Self.size))), radix: .radix2, ofType: DSPSplitComplex.self)!
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: Self.size, isHalfWindow: false)
    }

    /// Bar heights in 0…1 for `samples` (`size` values) played at `sampleRate`.
    func bands(_ samples: [Float], sampleRate: Double) -> [Float] {
        precondition(samples.count == Self.size)
        let half = Self.size / 2
        let windowed = vDSP.multiply(samples, window)
        var real = [Float](repeating: 0, count: half)
        var imaginary = [Float](repeating: 0, count: half)
        var power = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                windowed.withUnsafeBufferPointer { input in
                    input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                fft.forward(input: split, output: &split)
                // The packed DC/Nyquist pair isn't a real bin; drop it.
                split.imagp[0] = 0
                power.withUnsafeMutableBufferPointer { output in
                    vDSP_zvmags(&split, 1, output.baseAddress!, 1, vDSP_Length(half))
                }
            }
        }
        // vDSP's forward FFT is scaled by 2; a Hann window halves a sine's peak. A full-scale sine reads 0 dB.
        let reference = Float(Self.size) / 2
        let nyquist = sampleRate / 2
        let low = 60.0, high = min(16_000, nyquist * 0.95)
        let binWidth = nyquist / Double(half)
        return (0..<Self.bandCount).map { band in
            let from = low * pow(high / low, Double(band) / Double(Self.bandCount))
            let to = low * pow(high / low, Double(band + 1) / Double(Self.bandCount))
            let first = max(1, Int(from / binWidth))
            let last = min(half - 1, max(first, Int(to / binWidth)))
            var peak: Float = 0
            for bin in first...last { peak = max(peak, power[bin]) }
            let amplitude = sqrt(peak) / reference
            let decibels = 20 * log10(max(amplitude, 1e-9))
            return min(max((decibels - Self.floorDB) / -Self.floorDB, 0), 1)
        }
    }

    /// `points` evenly spaced samples of the newest audio, for the oscilloscope.
    static func waveform(_ samples: [Float], points: Int) -> [Float] {
        guard points > 0, !samples.isEmpty else { return [] }
        let tail = samples.suffix(min(samples.count, 512))
        let step = Double(tail.count) / Double(points)
        return (0..<points).map { min(max(tail[tail.startIndex + Int(Double($0) * step)], -1), 1) }
    }
}

/// Publishes spectrum bars about 30 times a second while at least one visualizer is on screen.
/// Kept apart from `PlaybackController` so the bars re-render only the visualizer.
@MainActor
final class PlaybackSpectrumMonitor: ObservableObject {
    @Published private(set) var bands = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    @Published private(set) var peaks = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    @Published private(set) var waveform = [Float](repeating: 0, count: 64)

    /// Called when visualizers appear or all go away, so the engine can install or drop its audio tap.
    var onDemandChanged: ((Bool) -> Void)?

    private let buffer: PlaybackAnalysisBuffer
    private let analyzer = SpectrumAnalyzer()
    private var scratch = [Float](repeating: 0, count: SpectrumAnalyzer.size)
    private var subscribers = 0
    private var timer: Timer?
    private var lastTotal = -1
    private var peakHold = [Int](repeating: 0, count: SpectrumAnalyzer.bandCount)

    init(buffer: PlaybackAnalysisBuffer = .shared) {
        self.buffer = buffer
    }

    func subscribe() {
        subscribers += 1
        guard subscribers == 1 else { return }
        buffer.setEnabled(true)
        onDemandChanged?(true)
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func unsubscribe() {
        guard subscribers > 0 else { return }
        subscribers -= 1
        guard subscribers == 0 else { return }
        timer?.invalidate()
        timer = nil
        buffer.setEnabled(false)
        onDemandChanged?(false)
        lastTotal = -1
        clear()
    }

    private func tick() {
        let (total, sampleRate) = buffer.copyLatest(into: &scratch)
        guard total != lastTotal else {
            decay()
            return
        }
        lastTotal = total
        let fresh = analyzer.bands(scratch, sampleRate: sampleRate)
        var nextBands = bands, nextPeaks = peaks
        for index in fresh.indices {
            // Bars jump up at once and fall back gradually, like the classic analyzer.
            nextBands[index] = max(fresh[index], bands[index] - 0.06)
            if nextBands[index] >= peaks[index] {
                nextPeaks[index] = nextBands[index]
                peakHold[index] = 12
            } else if peakHold[index] > 0 {
                peakHold[index] -= 1
            } else {
                nextPeaks[index] = max(0, peaks[index] - 0.02)
            }
        }
        bands = nextBands
        peaks = nextPeaks
        waveform = SpectrumAnalyzer.waveform(scratch, points: waveform.count)
    }

    /// Nothing new was played (paused, buffering or silent): let bars and peaks fall, then stop publishing.
    private func decay() {
        guard bands.contains(where: { $0 > 0 }) || peaks.contains(where: { $0 > 0 })
                || waveform.contains(where: { $0 != 0 }) else { return }
        bands = bands.map { max(0, $0 - 0.06) }
        peaks = peaks.map { max(0, $0 - 0.03) }
        waveform = waveform.map { abs($0) < 0.01 ? 0 : $0 * 0.6 }
    }

    private func clear() {
        bands = bands.map { _ in 0 }
        peaks = peaks.map { _ in 0 }
        waveform = waveform.map { _ in 0 }
    }
}

/// Stereo balance shared with the audio tap. -1 is left only, 0 centre, +1 right only.
final class PlaybackBalanceSettings: @unchecked Sendable {
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var target: Float = 0

    init() {
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
    }

    deinit { lock.deallocate() }

    func update(_ balance: Double) {
        os_unfair_lock_lock(lock)
        target = Float(PlaybackBalance.clamped(balance))
        os_unfair_lock_unlock(lock)
    }

    /// Render thread: the current balance, or `fallback` if the lock is busy.
    func current(fallback: Float) -> Float {
        guard os_unfair_lock_trylock(lock) else { return fallback }
        defer { os_unfair_lock_unlock(lock) }
        return target
    }
}

enum PlaybackBalance {
    /// Values this close to centre snap to it.
    static let snap = 0.02

    /// VoiceOver value: "Center", or how far left or right.
    static func spokenDescription(_ balance: Double) -> String {
        let value = clamped(balance)
        let percent = abs(value).formatted(.percent.precision(.fractionLength(0)))
        if value == 0 { return String(localized: "Center") }
        return value < 0 ? String(localized: "\(percent) left") : String(localized: "\(percent) right")
    }

    static func clamped(_ balance: Double) -> Double {
        let value = min(max(balance, -1), 1)
        return abs(value) < snap ? 0 : value
    }

    /// Constant-power pan law, capped so centre is unity and nothing is boosted: full left mutes the right.
    static func gains(_ balance: Float) -> (left: Float, right: Float) {
        let angle = (min(max(balance, -1), 1) + 1) * Float.pi / 4
        let root2 = Float(2).squareRoot()
        return (min(1, cos(angle) * root2), min(1, sin(angle) * root2))
    }
}

/// Render-thread state for applying balance to one stream: ramps gains across each buffer to avoid clicks.
struct PlaybackBalanceRamp {
    private(set) var balance: Float = 0
    private(set) var left: Float = 1
    private(set) var right: Float = 1

    /// Applies balance to `buffers`. Only stereo streams change; mono and multichannel pass through.
    mutating func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, target: Float) {
        let channels = buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
        guard channels == 2 else { return }
        let (targetLeft, targetRight) = PlaybackBalance.gains(target)
        defer { balance = target; left = targetLeft; right = targetRight }
        if target == 0, balance == 0 { return }
        guard frames > 0 else { return }
        let stepLeft = (targetLeft - left) / Float(frames)
        let stepRight = (targetRight - right) / Float(frames)
        if buffers.count == 1, let data = buffers[0].mData {
            let samples = data.assumingMemoryBound(to: Float.self)
            let count = min(frames, Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.stride / 2)
            for frame in 0..<count {
                samples[frame * 2] *= left + stepLeft * Float(frame)
                samples[frame * 2 + 1] *= right + stepRight * Float(frame)
            }
        } else if buffers.count == 2, let leftData = buffers[0].mData, let rightData = buffers[1].mData {
            let leftSamples = leftData.assumingMemoryBound(to: Float.self)
            let rightSamples = rightData.assumingMemoryBound(to: Float.self)
            let count = min(frames, Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.stride,
                            Int(buffers[1].mDataByteSize) / MemoryLayout<Float>.stride)
            for frame in 0..<count {
                leftSamples[frame] *= left + stepLeft * Float(frame)
                rightSamples[frame] *= right + stepRight * Float(frame)
            }
        }
    }
}
