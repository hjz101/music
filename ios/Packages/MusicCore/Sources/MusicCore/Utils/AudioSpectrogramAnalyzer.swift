import Foundation
import Accelerate
import AVFoundation

public enum LosslessAuthenticityVerdict: String, Sendable {
    case inconclusive = "频谱证据不足，无法判断"
    case hiResAuthentic = "频谱符合高解析音频特征"
    case cdLosslessAuthentic = "频谱符合 CD 级音频特征"
    case suspected320kTranscode = "疑似 320k 有损转压（假无损）"
    case suspectedLowBitrateTranscode = "疑似 128k–192k 低码率假无损"
    case lossySource = "有损压缩音频"

    public var summary: String {
        switch self {
        case .inconclusive:
            return "采样频率、有效信号或编码信息不足，无法据此判断音频是否经过有损转码。"
        case .hiResAuthentic:
            return "检测到频谱延伸至 22 kHz 或以上。仅凭频谱无法确定母带来源或转码历史。"
        case .cdLosslessAuthentic:
            return "检测到频谱延伸至 19.5 kHz 或以上。仅凭频谱无法确定母带来源或转码历史。"
        case .suspected320kTranscode:
            return "在 18.5–19.8 kHz 附近出现较陡峭高频截止，可能由 MP3 320k / AAC 转压而来（部分偏暗录音亦可能有类似表现）。"
        case .suspectedLowBitrateTranscode:
            return "16.5 kHz 以上频段几乎呈黑带截断，大概率为低码率有损源文件转压。"
        case .lossySource:
            return "该文件本身为有损编码容器，频谱反映当前编码的高频保留情况。"
        }
    }
}

public struct AudioSpectrogramResult: Sendable {
    public let sampleRate: Double
    public let nyquistHz: Double
    public let durationSeconds: Double
    public let fileExtension: String
    /// columns[timeIndex][freqBinIndex] normalized to 0...1 (0 = silence floor, 1 = peak)
    public let columns: [[Float]]
    public let estimatedCutoffHz: Double
    public let energyAbove16kDB: Double
    public let energyAbove20kDB: Double
    public let verdict: LosslessAuthenticityVerdict

    public init(
        sampleRate: Double,
        nyquistHz: Double,
        durationSeconds: Double,
        fileExtension: String,
        columns: [[Float]],
        estimatedCutoffHz: Double,
        energyAbove16kDB: Double,
        energyAbove20kDB: Double,
        verdict: LosslessAuthenticityVerdict
    ) {
        self.sampleRate = sampleRate
        self.nyquistHz = nyquistHz
        self.durationSeconds = durationSeconds
        self.fileExtension = fileExtension
        self.columns = columns
        self.estimatedCutoffHz = estimatedCutoffHz
        self.energyAbove16kDB = energyAbove16kDB
        self.energyAbove20kDB = energyAbove20kDB
        self.verdict = verdict
    }
}

public enum AudioSpectrogramAnalyzer {
    public static func analyze(
        fileURL: URL,
        timeSlices: Int = 40,
        frequencyBins: Int = 64
    ) throws -> AudioSpectrogramResult {
        let file = try AVAudioFile(forReading: fileURL)
        let sr = file.processingFormat.sampleRate
        let totalFrames = file.length
        guard sr > 8000, totalFrames >= 2048 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let fftSize = 2048
        let log2n = vDSP_Length(log2(Double(fftSize)))
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        let halfN = fftSize / 2
        let nyquist = sr / 2.0
        let slices = max(8, min(64, timeSlices))
        let bins = max(16, min(128, frequencyBins))

        // Sample evenly from 8% to 92% of the song to skip silent intros/outros
        let startFrame = AVAudioFramePosition(Double(totalFrames) * 0.08)
        let endFrame = max(startFrame + AVAudioFramePosition(fftSize), AVAudioFramePosition(Double(totalFrames) * 0.92))
        let span = max(1, endFrame - startFrame - AVAudioFramePosition(fftSize))

        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(fftSize)) else {
            throw CocoaError(.fileReadUnknown)
        }

        var avgSpectrumDB = [Double](repeating: 0, count: halfN)
        var validSlices = 0
        var columns: [[Float]] = []

        for s in 0..<slices {
            let fraction = slices > 1 ? Double(s) / Double(slices - 1) : 0.5
            let pos = startFrame + AVAudioFramePosition(Double(span) * fraction)
            file.framePosition = max(0, min(totalFrames - AVAudioFramePosition(fftSize), pos))
            buffer.frameLength = 0
            do {
                try file.read(into: buffer, frameCount: AVAudioFrameCount(fftSize))
            } catch {
                continue
            }
            guard Int(buffer.frameLength) >= fftSize, let chData = buffer.floatChannelData else { continue }
            let channels = Int(file.processingFormat.channelCount)
            var mono = [Float](repeating: 0, count: fftSize)
            if channels >= 2 {
                let left = chData[0]
                let right = chData[1]
                for i in 0..<fftSize {
                    mono[i] = 0.5 * (left[i] + right[i])
                }
            } else {
                let left = chData[0]
                for i in 0..<fftSize {
                    mono[i] = left[i]
                }
            }

            let magDB = computeMagnitudeDB(samples: mono, window: window, fftSetup: fftSetup, log2n: log2n)
            for k in 0..<halfN {
                avgSpectrumDB[k] += Double(magDB[k])
            }
            validSlices += 1

            // Downsample 1024 FFT bins linearly into `bins` rows (0 Hz ... Nyquist)
            var col = [Float](repeating: 0, count: bins)
            let binsPerRow = Double(halfN) / Double(bins)
            for r in 0..<bins {
                let lo = Int(Double(r) * binsPerRow)
                let hi = max(lo + 1, min(halfN, Int(Double(r + 1) * binsPerRow)))
                var peak: Float = -120
                for k in lo..<hi {
                    if magDB[k] > peak { peak = magDB[k] }
                }
                // Map [-95 dB ... -10 dB] -> [0 ... 1]
                col[r] = max(0, min(1, (peak + 95.0) / 85.0))
            }
            columns.append(col)
        }

        guard validSlices > 0 else { throw CocoaError(.fileReadCorruptFile) }
        for k in 0..<halfN {
            avgSpectrumDB[k] /= Double(validSlices)
        }

        let ext = fileURL.pathExtension.lowercased()
        let codec = AudioFileInfoReader.codecName(for: file.fileFormat.streamDescription.pointee.mFormatID)
        let evaluation = evaluateSpectrum(avgSpectrumDB: avgSpectrumDB, sampleRate: sr, fileExtension: ext, codec: codec)
        return AudioSpectrogramResult(
            sampleRate: sr,
            nyquistHz: nyquist,
            durationSeconds: Double(totalFrames) / sr,
            fileExtension: ext,
            columns: columns,
            estimatedCutoffHz: evaluation.cutoffHz,
            energyAbove16kDB: evaluation.above16kDB,
            energyAbove20kDB: evaluation.above20kDB,
            verdict: evaluation.verdict
        )
    }

    /// Evaluates average magnitude spectrum (dB) to estimate high-frequency cutoff and lossless authenticity.
    public static func evaluateSpectrum(
        avgSpectrumDB: [Double],
        sampleRate: Double,
        fileExtension: String,
        codec: String? = nil
    ) -> (cutoffHz: Double, above16kDB: Double, above20kDB: Double, verdict: LosslessAuthenticityVerdict) {
        let halfN = avgSpectrumDB.count
        let nyquist = sampleRate / 2.0
        guard halfN > 16, nyquist.isFinite, nyquist > 4000, nyquist <= 1_000_000,
              avgSpectrumDB.allSatisfy(\.isFinite) else {
            return (0, -100, -100, .inconclusive)
        }

        func binForHz(_ hz: Double) -> Int {
            max(0, min(halfN - 1, Int((hz / nyquist) * Double(halfN))))
        }

        func meanDB(from loHz: Double, to hiHz: Double) -> Double {
            let lo = binForHz(loHz)
            let hi = binForHz(hiHz)
            guard hi > lo else { return -100 }
            let slice = avgSpectrumDB[lo..<hi]
            return slice.reduce(0, +) / Double(slice.count)
        }

        let midRefDB = meanDB(from: 1000, to: 6000)
        let above16kDB = meanDB(from: 16000, to: min(nyquist, 20000))
        let above20kDB = nyquist > 20500 ? meanDB(from: 20000, to: min(nyquist, 24000)) : -100

        // Find highest frequency band (in 500 Hz steps) whose mean energy stays within 46 dB of mid-band reference
        let thresholdDB = max(-86.0, midRefDB - 46.0)
        var cutoffHz = 0.0
        var f = 1000.0
        while f + 500 <= nyquist {
            let bandDB = meanDB(from: f, to: f + 500)
            if bandDB >= thresholdDB {
                cutoffHz = f + 500
            }
            f += 500
        }

        // M4A can hold both AAC and ALAC. Prefer the actual file codec over its extension.
        let format = (codec ?? fileExtension).lowercased()
        let verdict: LosslessAuthenticityVerdict
        if ["mp3", "aac", "opus", "mp2", "vorbis"].contains(format) {
            verdict = .lossySource
        } else if !["flac", "wav", "aiff", "aif", "alac", "pcm"].contains(format)
                    || nyquist < 20000 || cutoffHz == 0 {
            verdict = .inconclusive
        } else if sampleRate >= 48000 && cutoffHz >= 22000 {
            verdict = .hiResAuthentic
        } else if cutoffHz >= 19500 {
            verdict = .cdLosslessAuthentic
        } else if cutoffHz >= 17500 {
            verdict = .suspected320kTranscode
        } else {
            verdict = .suspectedLowBitrateTranscode
        }

        return (cutoffHz, above16kDB, above20kDB, verdict)
    }

    private static func computeMagnitudeDB(
        samples: [Float],
        window: [Float],
        fftSetup: FFTSetup,
        log2n: vDSP_Length
    ) -> [Float] {
        let n = samples.count
        let halfN = n / 2
        var windowed = [Float](repeating: 0, count: n)
        vDSP_vmul(samples, 1, window, 1, &windowed, 1, vDSP_Length(n))

        var real = [Float](repeating: 0, count: halfN)
        var imag = [Float](repeating: 0, count: halfN)
        var magSq = [Float](repeating: 0, count: halfN)

        real.withUnsafeMutableBufferPointer { rBuf in
            imag.withUnsafeMutableBufferPointer { iBuf in
                var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                windowed.withUnsafeBufferPointer { wBuf in
                    wBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { cPtr in
                        vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfN))
                    }
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &magSq, 1, vDSP_Length(halfN))
            }
        }

        let normScale = Float(1.0 / Double(n * n))
        var outDB = [Float](repeating: -120, count: halfN)
        for k in 0..<halfN {
            let power = max(1e-12, magSq[k] * normScale)
            outDB[k] = 10.0 * log10(power)
        }
        return outDB
    }
}
