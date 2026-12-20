import Foundation

public struct VocalPitchSample: Equatable, Sendable {
    public let frequencyHz: Double
    public let midiNote: Double
    public let noteName: String
    public let centsOffset: Double
    public let rmsLevel: Float

    public init(
        frequencyHz: Double,
        midiNote: Double,
        noteName: String,
        centsOffset: Double,
        rmsLevel: Float
    ) {
        self.frequencyHz = frequencyHz
        self.midiNote = midiNote
        self.noteName = noteName
        self.centsOffset = centsOffset
        self.rmsLevel = rmsLevel
    }
}

/// Real-time vocal fundamental frequency (F0) estimator using normalized autocorrelation
/// with parabolic peak interpolation over human vocal range (80 Hz - 1000 Hz).
public enum KaraokePitchEstimator {
    private static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    public static func estimate(
        samples: [Float],
        sampleRate: Double,
        minFreqHz: Double = 80,
        maxFreqHz: Double = 1000,
        rmsThreshold: Float = 0.012
    ) -> VocalPitchSample? {
        let n = samples.count
        guard n >= 512, sampleRate >= 8000 else { return nil }

        // Remove DC offset and measure RMS energy
        var mean: Float = 0
        for s in samples { mean += s }
        mean /= Float(n)

        var centered = [Float](repeating: 0, count: n)
        var energy: Float = 0
        for i in 0..<n {
            let v = samples[i] - mean
            centered[i] = v
            energy += v * v
        }
        let rms = sqrt(energy / Float(n))
        guard rms >= rmsThreshold, energy > 1e-8 else { return nil }

        let minLag = max(8, Int(floor(sampleRate / maxFreqHz)))
        let maxLag = min(n / 2 - 2, Int(ceil(sampleRate / minFreqHz)))
        guard maxLag > minLag + 2 else { return nil }

        // Normalized autocorrelation across vocal lag range
        var corr = [Double](repeating: 0, count: maxLag + 2)
        var globalMax = 0.0

        for lag in minLag...maxLag {
            var num: Double = 0
            var denA: Double = 0
            var denB: Double = 0
            let limit = n - lag
            for i in 0..<limit {
                let a = Double(centered[i])
                let b = Double(centered[i + lag])
                num += a * b
                denA += a * a
                denB += b * b
            }
            let denom = sqrt(denA * denB)
            let norm = denom > 1e-9 ? (num / denom) : 0
            corr[lag] = norm
            if norm > globalMax {
                globalMax = norm
            }
        }

        // McLeod first-peak rule: choose the first local maximum reaching >= 90% of globalMax
        // so periodic harmonics at 2T/3T/4T never cause octave-down errors.
        guard globalMax >= 0.48 else { return nil }
        let peakThreshold = max(0.48, globalMax * 0.90)
        var bestLag = -1
        for lag in (minLag + 1)..<maxLag {
            if corr[lag] >= peakThreshold && corr[lag] >= corr[lag - 1] && corr[lag] >= corr[lag + 1] {
                bestLag = lag
                break
            }
        }
        guard bestLag > minLag, bestLag < maxLag else {
            return nil
        }

        // Parabolic interpolation around bestLag for sub-sample frequency precision
        let y0 = corr[bestLag - 1]
        let y1 = corr[bestLag]
        let y2 = corr[bestLag + 1]
        let denom = (y0 - 2 * y1 + y2)
        let delta = abs(denom) > 1e-9 ? (0.5 * (y0 - y2) / denom) : 0
        let refinedLag = Double(bestLag) + max(-0.5, min(0.5, delta))
        guard refinedLag > 1 else { return nil }

        let freq = sampleRate / refinedLag
        guard freq >= minFreqHz && freq <= maxFreqHz else { return nil }

        let midi = 69.0 + 12.0 * log2(freq / 440.0)
        let nearestMidi = Int(midi.rounded())
        let cents = (midi - Double(nearestMidi)) * 100.0
        let noteName = midiToNoteName(nearestMidi)

        return VocalPitchSample(
            frequencyHz: freq,
            midiNote: midi,
            noteName: noteName,
            centsOffset: cents,
            rmsLevel: rms
        )
    }

    public static func midiToNoteName(_ midi: Int) -> String {
        let idx = ((midi % 12) + 12) % 12
        let octave = (midi / 12) - 1
        return "\(noteNames[idx])\(octave)"
    }

    /// Computes a friendly 0...100 pitch-stability score from a sequence of detected vocal samples.
    public static func stabilityScore(for samples: [VocalPitchSample]) -> Int {
        guard !samples.isEmpty else { return 0 }
        let avgAbsCents = samples.map { abs($0.centsOffset) }.reduce(0, +) / Double(samples.count)
        // 0 cents error -> 100; 50 cents error -> 50
        let raw = max(35.0, min(100.0, 100.0 - avgAbsCents * 0.9))
        return Int(raw.rounded())
    }
}
