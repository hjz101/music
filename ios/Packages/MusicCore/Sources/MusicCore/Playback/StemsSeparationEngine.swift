import Accelerate
import AVFoundation
#if canImport(CoreML)
import CoreML
#endif
import CryptoKit
import Darwin
import Foundation
import Observation

// MARK: - Core Stems Domain Types

public enum StemTrackKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case vocals
    case drums
    case bass
    case other

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vocals: return "人声"
        case .drums: return "鼓点"
        case .bass: return "贝斯"
        case .other: return "伴奏/器乐"
        }
    }

    public var icon: String {
        switch self {
        case .vocals: return "mic.fill"
        case .drums: return "drum.fill"
        case .bass: return "waveform.path.ecg"
        case .other: return "guitars.fill"
        }
    }

    public var colorHex: String {
        switch self {
        case .vocals: return "#EC4899"
        case .drums: return "#F59E0B"
        case .bass: return "#8B5CF6"
        case .other: return "#10B981"
        }
    }
}

public enum StemsBackendMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case instantOnDeviceDSP
    case selfHostedDemucs

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .instantOnDeviceDSP: return "端侧即时 4 轨分轨（零下载）"
        case .selfHostedDemucs: return "自托管 Demucs 高精度服务"
        }
    }

    public var shortLabel: String {
        switch self {
        case .instantOnDeviceDSP: return "端侧即时 DSP"
        case .selfHostedDemucs: return "自托管 Demucs"
        }
    }

    public var subtitle: String {
        switch self {
        case .instantOnDeviceDSP:
            return "基于 Accelerate 4 频段 / Mid-Side 与瞬态包络分离，零模型体积即点即分"
        case .selfHostedDemucs:
            return "连接局域网或自建 Python Demucs (htdemucs) 服务端获取录音室级 AI 分轨"
        }
    }
}

public struct StemChannelState: Codable, Equatable, Sendable {
    public static let minGain: Float = 0.0
    public static let maxGain: Float = 1.5

    public var gain: Float {
        didSet { gain = Self.clampGain(gain) }
    }
    public var isMuted: Bool
    public var isSoloed: Bool

    public init(gain: Float = 1.0, isMuted: Bool = false, isSoloed: Bool = false) {
        self.gain = Self.clampGain(gain)
        self.isMuted = isMuted
        self.isSoloed = isSoloed
    }

    public static func clampGain(_ value: Float) -> Float {
        guard value.isFinite else { return 1.0 }
        return min(maxGain, max(minGain, value))
    }
}

public enum StemsMixerPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case original
    case karaokeBacking
    case acapellaVocals
    case drumsPractice
    case bassTranscription

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original: return "原曲"
        case .karaokeBacking: return "纯伴奏"
        case .acapellaVocals: return "清唱人声"
        case .drumsPractice: return "纯鼓点"
        case .bassTranscription: return "贝斯扒谱"
        }
    }

    public var icon: String {
        switch self {
        case .original: return "waveform"
        case .karaokeBacking: return "music.mic"
        case .acapellaVocals: return "mic.fill"
        case .drumsPractice: return "drum.fill"
        case .bassTranscription: return "waveform.path.ecg"
        }
    }

    public var mixerState: StemsMixerState {
        switch self {
        case .original: return .original
        case .karaokeBacking: return .karaokeBacking
        case .acapellaVocals: return .acapellaVocals
        case .drumsPractice: return .drumsPractice
        case .bassTranscription: return .bassTranscription
        }
    }
}

public struct StemsMixerState: Codable, Equatable, Sendable {
    public var channels: [StemTrackKind: StemChannelState]

    public init(channels: [StemTrackKind: StemChannelState] = [:]) {
        var normalized: [StemTrackKind: StemChannelState] = [:]
        for kind in StemTrackKind.allCases {
            normalized[kind] = channels[kind] ?? StemChannelState()
        }
        self.channels = normalized
    }

    public var hasAnySolo: Bool {
        StemTrackKind.allCases.contains { channel(for: $0).isSoloed }
    }

    public func channel(for kind: StemTrackKind) -> StemChannelState {
        channels[kind] ?? StemChannelState()
    }

    public mutating func setGain(_ gain: Float, for kind: StemTrackKind) {
        var state = channel(for: kind)
        state.gain = StemChannelState.clampGain(gain)
        channels[kind] = state
    }

    public mutating func toggleMute(for kind: StemTrackKind) {
        var state = channel(for: kind)
        state.isMuted.toggle()
        channels[kind] = state
    }

    public mutating func toggleSolo(for kind: StemTrackKind) {
        var state = channel(for: kind)
        state.isSoloed.toggle()
        channels[kind] = state
    }

    /// True studio console Solo/Mute routing:
    /// - Muted channels always output 0.
    /// - If ANY channel is soloed, non-soloed channels output 0.
    public func effectiveGain(for kind: StemTrackKind) -> Float {
        let state = channel(for: kind)
        if state.isMuted {
            return 0
        }
        if hasAnySolo && !state.isSoloed {
            return 0
        }
        return StemChannelState.clampGain(state.gain)
    }

    public var matchingPreset: StemsMixerPreset? {
        StemsMixerPreset.allCases.first { $0.mixerState == self }
    }

    // MARK: Built-in Studio Presets

    public static let original = StemsMixerState()

    public static let karaokeBacking = StemsMixerState(channels: [
        .vocals: StemChannelState(gain: 1.0, isMuted: true, isSoloed: false),
        .drums: StemChannelState(gain: 1.0, isMuted: false, isSoloed: false),
        .bass: StemChannelState(gain: 1.0, isMuted: false, isSoloed: false),
        .other: StemChannelState(gain: 1.05, isMuted: false, isSoloed: false)
    ])

    public static let acapellaVocals = StemsMixerState(channels: [
        .vocals: StemChannelState(gain: 1.15, isMuted: false, isSoloed: true),
        .drums: StemChannelState(gain: 1.0, isMuted: false, isSoloed: false),
        .bass: StemChannelState(gain: 1.0, isMuted: false, isSoloed: false),
        .other: StemChannelState(gain: 1.0, isMuted: false, isSoloed: false)
    ])

    public static let drumsPractice = StemsMixerState(channels: [
        .vocals: StemChannelState(gain: 1.0, isMuted: false, isSoloed: false),
        .drums: StemChannelState(gain: 1.2, isMuted: false, isSoloed: true),
        .bass: StemChannelState(gain: 1.0, isMuted: false, isSoloed: false),
        .other: StemChannelState(gain: 1.0, isMuted: false, isSoloed: false)
    ])

    public static let bassTranscription = StemsMixerState(channels: [
        .vocals: StemChannelState(gain: 1.0, isMuted: false, isSoloed: false),
        .drums: StemChannelState(gain: 1.0, isMuted: false, isSoloed: false),
        .bass: StemChannelState(gain: 1.25, isMuted: false, isSoloed: true),
        .other: StemChannelState(gain: 1.0, isMuted: false, isSoloed: false)
    ])
}

public struct SeparatedStemsBundle: Codable, Equatable, Sendable {
    public let trackKey: String
    public let backendMode: StemsBackendMode
    public let durationSeconds: TimeInterval
    public let stemFileURLs: [StemTrackKind: URL]
    public let sourceRevision: String
    public let configurationRevision: String
    public let serverModel: String?
    public let createdAt: Date

    public init(
        trackKey: String,
        backendMode: StemsBackendMode,
        durationSeconds: TimeInterval,
        stemFileURLs: [StemTrackKind: URL],
        sourceRevision: String,
        configurationRevision: String,
        serverModel: String? = nil,
        createdAt: Date = Date()
    ) {
        self.trackKey = trackKey
        self.backendMode = backendMode
        self.durationSeconds = durationSeconds
        self.stemFileURLs = stemFileURLs
        self.sourceRevision = sourceRevision
        self.configurationRevision = configurationRevision
        self.serverModel = serverModel
        // Truncate sub-second precision so ISO-8601 manifest round-trips preserve exact equality.
        self.createdAt = Date(timeIntervalSince1970: floor(createdAt.timeIntervalSince1970))
    }

    public var isCompleteOnDisk: Bool {
        let fm = FileManager.default
        return StemTrackKind.allCases.allSatisfy { kind in
            guard let url = stemFileURLs[kind] else { return false }
            guard let attributes = try? fm.attributesOfItem(atPath: url.path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = attributes[.size] as? NSNumber else { return false }
            return size.int64Value > 0
        }
    }
}

public enum StemsSeparationError: Error, LocalizedError, Equatable, Sendable {
    case sourceFileUnavailable
    case invalidAudioFormat(String)
    case emptyAudioSource
    case cancelled
    case invalidServerURL(String)
    case serverError(statusCode: Int, message: String)
    case invalidServerResponse(String)
    case missingStemDownload(StemTrackKind)
    case coreMLModelNotInstalled
    case coreMLModelUnsupported(String)
    case fileOperationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .sourceFileUnavailable:
            return "未找到可读的本地或已缓存音频文件，请先下载歌曲或手动选择本地音频。"
        case .invalidAudioFormat(let detail):
            return "无法解码该音频格式：\(detail)"
        case .emptyAudioSource:
            return "音频文件为空，无法执行分轨。"
        case .cancelled:
            return "分轨任务已取消。"
        case .invalidServerURL(let raw):
            return "Demucs 服务地址无效：\(raw.isEmpty ? "请先填写局域网/自建服务地址" : raw)"
        case .serverError(let code, let message):
            return "Demucs 服务返回错误（HTTP \(code)）：\(message)"
        case .invalidServerResponse(let detail):
            return "Demucs 响应解析失败：\(detail)"
        case .missingStemDownload(let kind):
            return "服务端响应缺少 \(kind.displayName) 分轨地址。"
        case .coreMLModelNotInstalled:
            return "尚未导入本地 CoreML 分轨模型（.mlmodelc / .mlpackage）。"
        case .coreMLModelUnsupported(let detail):
            return "CoreML 模型检查失败：\(detail)"
        case .fileOperationFailed(let detail):
            return "分轨文件读写失败：\(detail)"
        }
    }
}

// MARK: - Cache Directory Utilities

public enum StemsCachePaths {
    public static func defaultCacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Stems", isDirectory: true)
    }

    public static func trackHash(for trackKey: String, backendMode: StemsBackendMode? = nil) -> String {
        let seed = backendMode.map { "\(trackKey)|\($0.rawValue)" } ?? trackKey
        let digest = SHA256.hash(data: Data(seed.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    public static func bundleDirectory(
        cacheRoot: URL,
        trackKey: String,
        backendMode: StemsBackendMode
    ) -> URL {
        cacheRoot.appendingPathComponent(trackHash(for: trackKey, backendMode: backendMode), isDirectory: true)
    }

    static func configuration(server: URL? = nil, model: String? = nil) -> String {
        guard let server else { return "dsp-stft-v1" }
        let endpoint = server.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return trackHash(for: "demucs-v1|\(endpoint)|\(model ?? "")")
    }

    static func cachedBundle(in directory: URL, key: String, mode: StemsBackendMode,
                             sourceURL: URL, configuration: String) -> SeparatedStemsBundle? {
        guard let bundle = loadManifest(in: directory), bundle.trackKey == key, bundle.backendMode == mode,
              bundle.configurationRevision == configuration,
              bundle.sourceRevision == audioFileRevision(sourceURL) else { return nil }
        return bundle
    }

    // Both engines write an entire bundle beside the destination. Never delete a working mix
    // until all four writers have closed, the manifest is saved and the input still matches.
    static func publish(temporary: URL, output: URL, files: [StemTrackKind: URL],
                        sourceURL: URL, sourceRevision: String, key: String, mode: StemsBackendMode,
                        duration: TimeInterval, server: URL? = nil, model: String? = nil) throws -> SeparatedStemsBundle {
        try Task.checkCancellation()
        guard files.count == StemTrackKind.allCases.count, duration.isFinite, duration > 0 else {
            throw StemsSeparationError.emptyAudioSource
        }
        let bundle = SeparatedStemsBundle(
            trackKey: key, backendMode: mode, durationSeconds: duration,
            stemFileURLs: files.mapValues { output.appendingPathComponent($0.lastPathComponent) },
            sourceRevision: sourceRevision, configurationRevision: configuration(server: server, model: model),
            serverModel: model
        )
        try saveManifest(bundle, in: temporary)
        guard audioFileRevision(sourceURL) == sourceRevision else {
            throw StemsSeparationError.fileOperationFailed("分轨过程中源文件发生变化，请重新分轨。")
        }
        try Task.checkCancellation()
        try replaceDirectory(temporary, at: output)
        return bundle
    }

    static func replaceDirectory(_ temporary: URL, at output: URL) throws {
        // On a successful swap the caller's deferred temp cleanup removes the old bundle.
        if renamex_np(temporary.path, output.path, UInt32(RENAME_SWAP)) != 0 {
            guard errno == ENOENT, rename(temporary.path, output.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
    }

    public static func saveManifest(_ bundle: SeparatedStemsBundle, in directory: URL) throws {
        let manifestURL = directory.appendingPathComponent("manifest.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(bundle)
        try data.write(to: manifestURL, options: .atomic)
    }

    public static func loadManifest(in directory: URL) -> SeparatedStemsBundle? {
        let manifestURL = directory.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let bundle = try? decoder.decode(SeparatedStemsBundle.self, from: data),
              bundle.isCompleteOnDisk else {
            return nil
        }
        return bundle
    }
}

// MARK: - Engine 1: Accelerate Instant On-Device 4-Track DSP Separator

/// Real-time-quality zero-phase 50%-overlap-add STFT processor powered by Accelerate `vDSP_fft_zrip`.
/// Guarantees flat frequency response and exact sample-for-sample sum reconstruction across all 4 stems.
private final class AccelerateSTFTStemsProcessor {
    let fftSize: Int
    let hopSize: Int
    let halfN: Int
    private let log2n: vDSP_Length
    private let fftSetup: FFTSetup
    private let rootHann: [Float]
    private let invScale: Float

    // Per-bin frequency response LUTs & transient envelope memories
    private let bassMaskLUT: [Float]
    private let vocalBandLUT: [Float]
    private let hiHatBandLUT: [Float]
    private var fastEnv: [Float]
    private var slowEnv: [Float]

    // Reusable work buffers (zero per-frame heap allocations)
    private var winL: [Float]
    private var winR: [Float]
    private var inRealL: [Float]
    private var inImagL: [Float]
    private var inRealR: [Float]
    private var inImagR: [Float]

    private var stemRealL: [[Float]]
    private var stemImagL: [[Float]]
    private var stemRealR: [[Float]]
    private var stemImagR: [[Float]]
    private var timeTmpL: [Float]
    private var timeTmpR: [Float]

    // Overlap-add tails (length = hopSize) for each of the 4 stems
    private var olaTailL: [[Float]]
    private var olaTailR: [[Float]]

    init(sampleRate: Double, fftSize: Int = 2048) {
        self.fftSize = fftSize
        self.hopSize = fftSize / 2
        self.halfN = fftSize / 2
        let log2Val = vDSP_Length(round(log2(Double(fftSize))))
        self.log2n = log2Val
        guard let setup = vDSP_create_fftsetup(log2Val, FFTRadix(kFFTRadix2)) else {
            fatalError("Failed to create vDSP FFTSetup")
        }
        self.fftSetup = setup
        self.invScale = 1.0 / Float(2 * fftSize)

        // Periodic root-Hann window: w[n]^2 + w[n + hop]^2 == 1.0 identically
        var win = [Float](repeating: 0, count: fftSize)
        let twoPiOverN = 2.0 * Double.pi / Double(fftSize)
        for i in 0..<fftSize {
            let hann = 0.5 * (1.0 - cos(twoPiOverN * Double(i)))
            win[i] = Float(sqrt(max(0.0, hann)))
        }
        self.rootHann = win

        // Precompute 2nd-order Butterworth crossover & bandpass curves per FFT bin
        var bassLUT = [Float](repeating: 0, count: halfN + 1)
        var vocalLUT = [Float](repeating: 0, count: halfN + 1)
        var hiHatLUT = [Float](repeating: 0, count: halfN + 1)
        bassLUT[0] = 1.0
        for k in 1...halfN {
            let f = Double(k) * sampleRate / Double(fftSize)
            let bassRatio = f / 200.0
            bassLUT[k] = Float(1.0 / (1.0 + pow(bassRatio, 4.0)))

            let vocalHP = 1.0 / (1.0 + pow(220.0 / f, 4.0))
            let vocalLP = 1.0 / (1.0 + pow(f / 4500.0, 4.0))
            vocalLUT[k] = Float(vocalHP * vocalLP)

            hiHatLUT[k] = Float(1.0 / (1.0 + pow(4500.0 / f, 4.0)))
        }
        self.bassMaskLUT = bassLUT
        self.vocalBandLUT = vocalLUT
        self.hiHatBandLUT = hiHatLUT
        self.fastEnv = [Float](repeating: 0, count: halfN + 1)
        self.slowEnv = [Float](repeating: 0, count: halfN + 1)

        self.winL = [Float](repeating: 0, count: fftSize)
        self.winR = [Float](repeating: 0, count: fftSize)
        self.inRealL = [Float](repeating: 0, count: halfN)
        self.inImagL = [Float](repeating: 0, count: halfN)
        self.inRealR = [Float](repeating: 0, count: halfN)
        self.inImagR = [Float](repeating: 0, count: halfN)

        self.stemRealL = Array(repeating: [Float](repeating: 0, count: halfN), count: 4)
        self.stemImagL = Array(repeating: [Float](repeating: 0, count: halfN), count: 4)
        self.stemRealR = Array(repeating: [Float](repeating: 0, count: halfN), count: 4)
        self.stemImagR = Array(repeating: [Float](repeating: 0, count: halfN), count: 4)
        self.timeTmpL = [Float](repeating: 0, count: fftSize)
        self.timeTmpR = [Float](repeating: 0, count: fftSize)
        self.olaTailL = Array(repeating: [Float](repeating: 0, count: hopSize), count: 4)
        self.olaTailR = Array(repeating: [Float](repeating: 0, count: hopSize), count: 4)
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    /// Processes one `fftSize` stereo frame and produces `hopSize` output samples per stem
    /// ordered by `StemTrackKind.allCases` (`[0: vocals, 1: drums, 2: bass, 3: other]`).
    func processFrame(
        frameL: UnsafePointer<Float>,
        frameR: UnsafePointer<Float>,
        outL: [UnsafeMutablePointer<Float>],
        outR: [UnsafeMutablePointer<Float>]
    ) {
        let n = vDSP_Length(fftSize)
        vDSP_vmul(frameL, 1, rootHann, 1, &winL, 1, n)
        vDSP_vmul(frameR, 1, rootHann, 1, &winR, 1, n)

        forwardFFT(time: winL, real: &inRealL, imag: &inImagL)
        forwardFFT(time: winR, real: &inRealR, imag: &inImagR)

        // Stem index order matches StemTrackKind.allCases: 0=vocals, 1=drums, 2=bass, 3=other
        // DC bin (k = 0, real) -> pure bass
        stemRealL[2][0] = inRealL[0]
        stemRealR[2][0] = inRealR[0]
        stemRealL[0][0] = 0; stemRealR[0][0] = 0
        stemRealL[1][0] = 0; stemRealR[1][0] = 0
        stemRealL[3][0] = 0; stemRealR[3][0] = 0

        // Nyquist bin (k = N/2, stored in imag[0]) -> high-frequency drums / other
        let nyqHi = hiHatBandLUT[halfN]
        let nyqDrumMask = min(1.0, nyqHi * 0.40)
        stemImagL[2][0] = 0; stemImagR[2][0] = 0
        stemImagL[0][0] = 0; stemImagR[0][0] = 0
        stemImagL[1][0] = inImagL[0] * nyqDrumMask
        stemImagR[1][0] = inImagR[0] * nyqDrumMask
        stemImagL[3][0] = inImagL[0] - stemImagL[1][0]
        stemImagR[3][0] = inImagR[0] - stemImagR[1][0]

        for k in 1..<halfN {
            let lRe = inRealL[k]
            let lIm = inImagL[k]
            let rRe = inRealR[k]
            let rIm = inImagR[k]

            // 1. Bass (< 200 Hz Butterworth response)
            let mBass = bassMaskLUT[k]
            let bLRe = lRe * mBass
            let bLIm = lIm * mBass
            let bRRe = rRe * mBass
            let bRIm = rIm * mBass
            stemRealL[2][k] = bLRe
            stemImagL[2][k] = bLIm
            stemRealR[2][k] = bRRe
            stemImagR[2][k] = bRIm

            let remLRe = lRe - bLRe
            let remLIm = lIm - bLIm
            let remRRe = rRe - bRRe
            let remRIm = rIm - bRIm

            // 2. Vocals: center-correlated Mid signal in 220 Hz - 4.5 kHz
            let cross = remLRe * remRRe + remLIm * remRIm
            let energy = 0.5 * (remLRe * remLRe + remLIm * remLIm + remRRe * remRRe + remRIm * remRIm)
            let corr: Float = energy > 1e-12 ? min(1.0, max(0.0, cross / energy)) : 0.0
            let vocalWeight = vocalBandLUT[k] * corr
            let midRe = 0.5 * (remLRe + remRRe) * vocalWeight
            let midIm = 0.5 * (remLIm + remRIm) * vocalWeight
            stemRealL[0][k] = midRe
            stemImagL[0][k] = midIm
            stemRealR[0][k] = midRe
            stemImagR[0][k] = midIm

            let postLRe = remLRe - midRe
            let postLIm = remLIm - midIm
            let postRRe = remRRe - midRe
            let postRIm = remRIm - midIm

            // 3. Drums: fast-attack/short-decay spectral transient detector + > 4.5 kHz hi-hat emphasis
            let postMag = sqrt(0.5 * (postLRe * postLRe + postLIm * postLIm + postRRe * postRRe + postRIm * postRIm))
            let fEnv = fastEnv[k] + (postMag > fastEnv[k] ? 0.85 : 0.45) * (postMag - fastEnv[k])
            let sEnv = slowEnv[k] + (postMag > slowEnv[k] ? 0.14 : 0.08) * (postMag - slowEnv[k])
            fastEnv[k] = fEnv
            slowEnv[k] = sEnv

            let transientGate: Float = fEnv > 1e-7
                ? min(1.0, max(0.0, (fEnv - sEnv * 1.25) / (fEnv + 1e-7)))
                : 0.0
            let hiBand = hiHatBandLUT[k]
            let drumMask = min(1.0, transientGate + hiBand * (0.35 + 0.65 * transientGate))

            let dLRe = postLRe * drumMask
            let dLIm = postLIm * drumMask
            let dRRe = postRRe * drumMask
            let dRIm = postRIm * drumMask
            stemRealL[1][k] = dLRe
            stemImagL[1][k] = dLIm
            stemRealR[1][k] = dRRe
            stemImagR[1][k] = dRIm

            // 4. Other: exact residual stereo accompaniment (in - bass - vocals - drums)
            stemRealL[3][k] = postLRe - dLRe
            stemImagL[3][k] = postLIm - dLIm
            stemRealR[3][k] = postRRe - dRRe
            stemImagR[3][k] = postRIm - dRIm
        }

        // Inverse FFT + synthesis root-Hann + 50% overlap-add for all 4 stems
        let hopLen = vDSP_Length(hopSize)
        var scale = invScale
        for s in 0..<4 {
            inverseFFT(real: &stemRealL[s], imag: &stemImagL[s], outTime: &timeTmpL)
            inverseFFT(real: &stemRealR[s], imag: &stemImagR[s], outTime: &timeTmpR)

            vDSP_vsmul(timeTmpL, 1, &scale, &timeTmpL, 1, n)
            vDSP_vsmul(timeTmpR, 1, &scale, &timeTmpR, 1, n)
            vDSP_vmul(timeTmpL, 1, rootHann, 1, &timeTmpL, 1, n)
            vDSP_vmul(timeTmpR, 1, rootHann, 1, &timeTmpR, 1, n)

            // First half adds previous frame's overlap tail -> emitted hop
            vDSP_vadd(timeTmpL, 1, olaTailL[s], 1, outL[s], 1, hopLen)
            vDSP_vadd(timeTmpR, 1, olaTailR[s], 1, outR[s], 1, hopLen)

            // Save second half as next frame's overlap tail
            olaTailL[s].withUnsafeMutableBufferPointer { dst in
                timeTmpL.withUnsafeBufferPointer { src in
                    _ = memcpy(dst.baseAddress!, src.baseAddress! + hopSize, hopSize * MemoryLayout<Float>.size)
                }
            }
            olaTailR[s].withUnsafeMutableBufferPointer { dst in
                timeTmpR.withUnsafeBufferPointer { src in
                    _ = memcpy(dst.baseAddress!, src.baseAddress! + hopSize, hopSize * MemoryLayout<Float>.size)
                }
            }
        }
    }

    private func forwardFFT(time: [Float], real: inout [Float], imag: inout [Float]) {
        real.withUnsafeMutableBufferPointer { rBuf in
            imag.withUnsafeMutableBufferPointer { iBuf in
                var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                time.withUnsafeBytes { rawBytes in
                    let complexPtr = rawBytes.bindMemory(to: DSPComplex.self).baseAddress!
                    vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(halfN))
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))
            }
        }
    }

    private func inverseFFT(real: inout [Float], imag: inout [Float], outTime: inout [Float]) {
        real.withUnsafeMutableBufferPointer { rBuf in
            imag.withUnsafeMutableBufferPointer { iBuf in
                var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(kFFTDirection_Inverse))
                outTime.withUnsafeMutableBytes { rawBytes in
                    let complexPtr = rawBytes.bindMemory(to: DSPComplex.self).baseAddress!
                    vDSP_ztoc(&split, 1, complexPtr, 2, vDSP_Length(halfN))
                }
            }
        }
    }
}

public struct InstantDSPStemsSeparator: Sendable {
    public let cacheRoot: URL
    public let chunkSize: Int

    public init(
        cacheRoot: URL = StemsCachePaths.defaultCacheDirectory(),
        chunkSize: Int = 16_384
    ) {
        self.cacheRoot = cacheRoot
        self.chunkSize = max(2048, chunkSize)
    }

    public func cachedBundle(for trackKey: String, sourceURL: URL) -> SeparatedStemsBundle? {
        let dir = StemsCachePaths.bundleDirectory(
            cacheRoot: cacheRoot,
            trackKey: trackKey,
            backendMode: .instantOnDeviceDSP
        )
        return StemsCachePaths.cachedBundle(in: dir, key: trackKey, mode: .instantOnDeviceDSP,
                                            sourceURL: sourceURL, configuration: StemsCachePaths.configuration())
    }

    /// Generates 4 real playable `.caf` stem files (`vocals.caf`, `drums.caf`, `bass.caf`, `other.caf`)
    /// using zero-phase Accelerate STFT 4-band Butterworth + center-correlated Mid-Side + transient percussion separation.
    @concurrent
    public func separate(
        sourceURL: URL,
        trackKey: String,
        forceRecompute: Bool = false,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> SeparatedStemsBundle {
        let fm = FileManager.default
        let outputDir = StemsCachePaths.bundleDirectory(
            cacheRoot: cacheRoot,
            trackKey: trackKey,
            backendMode: .instantOnDeviceDSP
        )

        try Task.checkCancellation()
        guard let revision = audioFileRevision(sourceURL) else { throw StemsSeparationError.sourceFileUnavailable }
        if !forceRecompute, let cached = cachedBundle(for: trackKey, sourceURL: sourceURL) {
            progress?(1.0)
            try Task.checkCancellation()
            return cached
        }

        let inputFile: AVAudioFile
        do {
            inputFile = try AVAudioFile(forReading: sourceURL)
        } catch {
            throw StemsSeparationError.invalidAudioFormat(error.localizedDescription)
        }

        let sourceFormat = inputFile.processingFormat
        let sampleRate = sourceFormat.sampleRate
        let totalFrames = inputFile.length
        guard sampleRate > 0, totalFrames > 0 else {
            throw StemsSeparationError.emptyAudioSource
        }

        guard let stereoFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 2,
            interleaved: false
        ) else {
            throw StemsSeparationError.invalidAudioFormat("无法创建立体声 Float32 处理格式")
        }

        let tempDir = cacheRoot.appendingPathComponent(".tmp-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        } catch {
            throw StemsSeparationError.fileOperationFailed(error.localizedDescription)
        }
        defer {
            try? fm.removeItem(at: tempDir)
        }

        let cafSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]

        let orderedKinds = StemTrackKind.allCases // [vocals, drums, bass, other]
        var tempFiles: [AVAudioFile] = []
        var tempURLs: [StemTrackKind: URL] = [:]
        for kind in orderedKinds {
            let fileURL = tempDir.appendingPathComponent("\(kind.rawValue).caf")
            do {
                tempFiles.append(try AVAudioFile(
                    forWriting: fileURL,
                    settings: cafSettings,
                    commonFormat: .pcmFormatFloat32,
                    interleaved: false
                ))
                tempURLs[kind] = fileURL
            } catch {
                throw StemsSeparationError.fileOperationFailed(error.localizedDescription)
            }
        }

        let processor = AccelerateSTFTStemsProcessor(sampleRate: sampleRate, fftSize: 2048)
        let fftSize = processor.fftSize
        let hopSize = processor.hopSize

        let readCap = AVAudioFrameCount(chunkSize)
        guard let readBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: readCap) else {
            throw StemsSeparationError.invalidAudioFormat("无法分配音频读取缓冲区")
        }

        var stemBuffers: [AVAudioPCMBuffer] = []
        for _ in 0..<4 {
            guard let buf = AVAudioPCMBuffer(pcmFormat: stereoFormat, frameCapacity: AVAudioFrameCount(hopSize)) else {
                throw StemsSeparationError.invalidAudioFormat("无法分配分轨输出缓冲区")
            }
            stemBuffers.append(buf)
        }

        // Sliding input FIFO pre-padded with `hopSize` leading zeros so sample 0 has full 1.0 OLA gain.
        var fifoL = [Float](repeating: 0, count: hopSize)
        var fifoR = [Float](repeating: 0, count: hopSize)
        var fifoReadPos = 0

        var framesRead: AVAudioFramePosition = 0
        var framesWritten: AVAudioFramePosition = 0
        var leadingSamplesToDiscard = hopSize
        var clipLow: Float = -1.0
        var clipHigh: Float = 1.0

        func emitFrame() throws {
            try Task.checkCancellation()
            let outLPtrs = stemBuffers.map { $0.floatChannelData![0] }
            let outRPtrs = stemBuffers.map { $0.floatChannelData![1] }

            fifoL.withUnsafeBufferPointer { srcL in
                fifoR.withUnsafeBufferPointer { srcR in
                    processor.processFrame(
                        frameL: srcL.baseAddress! + fifoReadPos,
                        frameR: srcR.baseAddress! + fifoReadPos,
                        outL: outLPtrs,
                        outR: outRPtrs
                    )
                }
            }
            fifoReadPos += hopSize

            if leadingSamplesToDiscard > 0 {
                let drop = min(leadingSamplesToDiscard, hopSize)
                leadingSamplesToDiscard -= drop
                if drop == hopSize {
                    return
                }
            }

            let remainingToWrite = totalFrames - framesWritten
            guard remainingToWrite > 0 else { return }
            let emitCount = Int(min(AVAudioFramePosition(hopSize), remainingToWrite))

            for s in 0..<4 {
                vDSP_vclip(outLPtrs[s], 1, &clipLow, &clipHigh, outLPtrs[s], 1, vDSP_Length(emitCount))
                vDSP_vclip(outRPtrs[s], 1, &clipLow, &clipHigh, outRPtrs[s], 1, vDSP_Length(emitCount))
                stemBuffers[s].frameLength = AVAudioFrameCount(emitCount)
                do {
                    try tempFiles[s].write(from: stemBuffers[s])
                } catch {
                    throw StemsSeparationError.fileOperationFailed(error.localizedDescription)
                }
            }
            framesWritten += AVAudioFramePosition(emitCount)
        }

        progress?(0.02)

        while framesRead < totalFrames {
            try Task.checkCancellation()

            let remaining = totalFrames - framesRead
            let toRead = AVAudioFrameCount(min(AVAudioFramePosition(chunkSize), remaining))
            readBuffer.frameLength = 0
            do {
                try inputFile.read(into: readBuffer, frameCount: toRead)
            } catch {
                throw StemsSeparationError.invalidAudioFormat(error.localizedDescription)
            }

            let n = Int(readBuffer.frameLength)
            guard n > 0 else { break }
            guard let srcCh = readBuffer.floatChannelData else {
                throw StemsSeparationError.invalidAudioFormat("PCM 通道指针不可用")
            }

            let chCount = Int(sourceFormat.channelCount)
            let srcLBuf = UnsafeBufferPointer(start: srcCh[0], count: n)
            let srcRBuf = UnsafeBufferPointer(start: chCount >= 2 ? srcCh[1] : srcCh[0], count: n)
            fifoL.append(contentsOf: srcLBuf)
            fifoR.append(contentsOf: srcRBuf)
            framesRead += AVAudioFramePosition(n)

            while fifoL.count - fifoReadPos >= fftSize {
                try emitFrame()
            }

            // Compact consumed prefix periodically so memory stays bounded
            if fifoReadPos >= chunkSize {
                fifoL.removeFirst(fifoReadPos)
                fifoR.removeFirst(fifoReadPos)
                fifoReadPos = 0
            }

            let fraction = min(0.95, Double(framesWritten) / Double(totalFrames))
            progress?(fraction)
        }

        // Flush trailing OLA frames with zero padding so output length equals `totalFrames` exactly
        let padNeeded = fftSize + hopSize
        fifoL.append(contentsOf: repeatElement(0, count: padNeeded))
        fifoR.append(contentsOf: repeatElement(0, count: padNeeded))
        while framesWritten < totalFrames && (fifoL.count - fifoReadPos >= fftSize) {
            try emitFrame()
        }

        // Close writers before moving files
        tempFiles.removeAll()
        guard framesRead == totalFrames, framesWritten == totalFrames else {
            throw StemsSeparationError.invalidAudioFormat("源文件提前结束，未保存不完整的分轨。")
        }
        let bundle = try StemsCachePaths.publish(
            temporary: tempDir, output: outputDir, files: tempURLs,
            sourceURL: sourceURL, sourceRevision: revision, key: trackKey, mode: .instantOnDeviceDSP,
            duration: Double(framesWritten) / sampleRate
        )
        progress?(1)
        return bundle
    }
}

// MARK: - Engine 2: Self-Hosted Demucs HTTP Client

public struct DemucsServerHealth: Codable, Equatable, Sendable {
    public let status: String
    public let model: String?
    public let authRequired: Bool?

    enum CodingKeys: String, CodingKey {
        case status
        case model
        case authRequired = "auth_required"
    }

    public init(status: String, model: String? = nil, authRequired: Bool? = nil) {
        self.status = status
        self.model = model
        self.authRequired = authRequired
    }
}

public struct SelfHostedDemucsClient: Sendable {
    private let httpClient: any HTTPBridgeClient
    public let cacheRoot: URL

    public init(
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        cacheRoot: URL = StemsCachePaths.defaultCacheDirectory()
    ) {
        self.httpClient = httpClient
        self.cacheRoot = cacheRoot
    }

    public static func normalizedBaseURL(from raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty else {
            throw StemsSeparationError.invalidServerURL(raw)
        }
        return url
    }

    public func checkHealth(serverURL: URL, bearerToken: String? = nil) async throws -> DemucsServerHealth {
        try Task.checkCancellation()
        guard !AppExperienceModesStore.isOffline else {
            throw StemsSeparationError.invalidServerResponse("纯离线模式下无法连接 Demucs 服务。")
        }
        let healthURL = endpointURL(base: serverURL, path: "/v1/health")
        var headers: [String: String] = ["Accept": "application/json"]
        if let token = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            headers["Authorization"] = "Bearer \(token)"
        }
        let response = try await httpClient.send(
            HTTPBridgeRequest(url: healthURL, method: "GET", headers: headers, timeoutSeconds: 10)
        )
        guard (200..<300).contains(response.statusCode) else {
            throw StemsSeparationError.serverError(
                statusCode: response.statusCode,
                message: response.body.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        do {
            return try JSONDecoder().decode(DemucsServerHealth.self, from: response.bodyData)
        } catch {
            throw StemsSeparationError.invalidServerResponse(error.localizedDescription)
        }
    }

    @concurrent
    public func separate(
        sourceURL: URL,
        trackKey: String,
        serverURL: URL,
        bearerToken: String? = nil,
        forceRecompute: Bool = false,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> SeparatedStemsBundle {
        let fm = FileManager.default
        let outputDir = StemsCachePaths.bundleDirectory(
            cacheRoot: cacheRoot,
            trackKey: trackKey,
            backendMode: .selfHostedDemucs
        )

        try Task.checkCancellation()
        guard let revision = audioFileRevision(sourceURL) else { throw StemsSeparationError.sourceFileUnavailable }
        if !forceRecompute, let cached = StemsCachePaths.loadManifest(in: outputDir),
           cached.trackKey == trackKey, cached.backendMode == .selfHostedDemucs,
           cached.sourceRevision == revision,
           cached.configurationRevision == StemsCachePaths.configuration(server: serverURL, model: cached.serverModel) {
            // Recheck a server-provided model on an explicit online request. Passive UI preloads never contact it.
            let currentModel = cached.serverModel == nil || AppExperienceModesStore.isOffline
                ? cached.serverModel : try await checkHealth(serverURL: serverURL, bearerToken: bearerToken).model
            try Task.checkCancellation()
            if currentModel == cached.serverModel && revision == audioFileRevision(sourceURL) {
                progress?(1.0)
                try Task.checkCancellation()
                return cached
            }
        }
        guard !AppExperienceModesStore.isOffline else {
            throw StemsSeparationError.invalidServerResponse("纯离线模式下无法连接 Demucs 服务。")
        }
        progress?(0.08)
        try Task.checkCancellation()

        let audioData: Data
        do {
            audioData = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
        } catch {
            throw StemsSeparationError.fileOperationFailed(error.localizedDescription)
        }
        guard !audioData.isEmpty else {
            throw StemsSeparationError.emptyAudioSource
        }

        let boundary = "----MusicAppStemsBoundary\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        let multipartBody = buildMultipartBody(
            fieldName: "file",
            fileName: sourceURL.lastPathComponent.isEmpty ? "track.wav" : sourceURL.lastPathComponent,
            mimeType: mimeType(for: sourceURL.pathExtension),
            fileData: audioData,
            boundary: boundary
        )

        var headers: [String: String] = [
            "Content-Type": "multipart/form-data; boundary=\(boundary)",
            "Accept": "application/json"
        ]
        let cleanedToken = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let token = cleanedToken, !token.isEmpty {
            headers["Authorization"] = "Bearer \(token)"
        }

        progress?(0.20)
        try Task.checkCancellation()
        let separateURL = endpointURL(base: serverURL, path: "/v1/separate")
        let response = try await httpClient.send(
            HTTPBridgeRequest(
                url: separateURL,
                method: "POST",
                headers: headers,
                body: multipartBody,
                timeoutSeconds: 60
            )
        )

        guard (200..<300).contains(response.statusCode) else {
            throw StemsSeparationError.serverError(
                statusCode: response.statusCode,
                message: response.body.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        struct SeparatePayload: Decodable {
            let jobId: String?
            let model: String?
            let stems: [String: String]

            enum CodingKeys: String, CodingKey {
                case jobId = "job_id"
                case model
                case stems
            }
        }

        try Task.checkCancellation()
        let payload: SeparatePayload
        do {
            payload = try JSONDecoder().decode(SeparatePayload.self, from: response.bodyData)
        } catch {
            throw StemsSeparationError.invalidServerResponse(error.localizedDescription)
        }

        let tempDir = cacheRoot.appendingPathComponent(".tmp-demucs-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        } catch {
            throw StemsSeparationError.fileOperationFailed(error.localizedDescription)
        }
        defer {
            try? fm.removeItem(at: tempDir)
        }

        var downloadedTempURLs: [StemTrackKind: URL] = [:]
        let orderedKinds = StemTrackKind.allCases
        for (idx, kind) in orderedKinds.enumerated() {
            try Task.checkCancellation()
            guard let rawStemRef = payload.stems[kind.rawValue],
                  let stemURL = URL(string: rawStemRef, relativeTo: serverURL)?.absoluteURL else {
                throw StemsSeparationError.missingStemDownload(kind)
            }

            var dlHeaders: [String: String] = [:]
            if let token = cleanedToken, !token.isEmpty,
               HTTPBridgeRedirectPolicy.isSameOrigin(serverURL, stemURL) {
                dlHeaders["Authorization"] = "Bearer \(token)"
            }

            let dlResponse = try await httpClient.send(
                HTTPBridgeRequest(url: stemURL, method: "GET", headers: dlHeaders, timeoutSeconds: 60)
            )
            try Task.checkCancellation()
            guard (200..<300).contains(dlResponse.statusCode), !dlResponse.bodyData.isEmpty else {
                throw StemsSeparationError.serverError(
                    statusCode: dlResponse.statusCode,
                    message: "下载 \(kind.displayName) 分轨失败"
                )
            }

            let ext = stemURL.pathExtension.isEmpty ? "wav" : stemURL.pathExtension.lowercased()
            let dst = tempDir.appendingPathComponent("\(kind.rawValue).\(ext)")
            do {
                try dlResponse.bodyData.write(to: dst, options: .atomic)
            } catch {
                throw StemsSeparationError.fileOperationFailed(error.localizedDescription)
            }
            downloadedTempURLs[kind] = dst
            progress?(0.40 + 0.55 * Double(idx + 1) / Double(orderedKinds.count))
        }

        try Task.checkCancellation()
        var duration: TimeInterval = 0
        for kind in orderedKinds {
            try Task.checkCancellation()
            guard let url = downloadedTempURLs[kind], let file = try? AVAudioFile(forReading: url),
                  file.length > 0, file.processingFormat.sampleRate > 0 else {
                throw StemsSeparationError.invalidServerResponse("无法读取\(kind.displayName)分轨。")
            }
            let seconds = Double(file.length) / file.processingFormat.sampleRate
            if duration > 0, abs(duration - seconds) > 0.1 {
                throw StemsSeparationError.invalidServerResponse("各分轨时长不一致，请重新分轨。")
            }
            duration = max(duration, seconds)
        }
        let bundle = try StemsCachePaths.publish(
            temporary: tempDir, output: outputDir, files: downloadedTempURLs,
            sourceURL: sourceURL, sourceRevision: revision, key: trackKey, mode: .selfHostedDemucs,
            duration: duration, server: serverURL, model: payload.model
        )
        progress?(1)
        return bundle
    }

    private func endpointURL(base: URL, path: String) -> URL {
        var baseStr = base.absoluteString
        while baseStr.hasSuffix("/") {
            baseStr.removeLast()
        }
        return URL(string: baseStr + path) ?? base.appendingPathComponent(path)
    }

    private func buildMultipartBody(
        fieldName: String,
        fileName: String,
        mimeType: String,
        fileData: Data,
        boundary: String
    ) -> Data {
        let sanitizedFileName = fileName.replacingOccurrences(of: "\"", with: "_")
        var data = Data()
        data.append(Data("--\(boundary)\r\n".utf8))
        data.append(Data("Content-Disposition: form-data; name=\"\(fieldName)\"; filename=\"\(sanitizedFileName)\"\r\n".utf8))
        data.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        data.append(fileData)
        data.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return data
    }

    private func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "wav": return "audio/wav"
        case "flac": return "audio/flac"
        case "mp3": return "audio/mpeg"
        case "m4a", "aac": return "audio/mp4"
        case "caf": return "audio/x-caf"
        default: return "application/octet-stream"
        }
    }
}

// MARK: - Engine 3: Local User-Supplied CoreML Model Slot Store

public struct InstalledCoreMLStemModel: Codable, Equatable, Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let fileExtension: String
    public let url: URL
    public let sizeBytes: Int64
    public let importedAt: Date

    public init(
        name: String,
        fileExtension: String,
        url: URL,
        sizeBytes: Int64,
        importedAt: Date
    ) {
        self.name = name
        self.fileExtension = fileExtension
        self.url = url
        self.sizeBytes = sizeBytes
        self.importedAt = importedAt
    }
}

public struct StemsCoreMLModelStore: Sendable {
    public static let supportedExtensions: Set<String> = ["mlmodelc", "mlpackage"]

    public let modelsDirectory: URL

    public init(modelsDirectory: URL? = nil) {
        if let modelsDirectory {
            self.modelsDirectory = modelsDirectory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.modelsDirectory = base.appendingPathComponent("StemsModels", isDirectory: true)
        }
    }

    public func listModels() -> [InstalledCoreMLStemModel] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: modelsDirectory,
            includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return entries.compactMap { url -> InstalledCoreMLStemModel? in
            let ext = url.pathExtension.lowercased()
            guard Self.supportedExtensions.contains(ext) else { return nil }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let date = values?.contentModificationDate ?? values?.creationDate ?? Date()
            return InstalledCoreMLStemModel(
                name: url.lastPathComponent,
                fileExtension: ext,
                url: url,
                sizeBytes: Self.directoryByteSize(at: url),
                importedAt: date
            )
        }
        .sorted { $0.importedAt > $1.importedAt }
    }

    public func importModel(from sourceURL: URL) throws -> InstalledCoreMLStemModel {
        let ext = sourceURL.pathExtension.lowercased()
        guard Self.supportedExtensions.contains(ext) else {
            throw StemsSeparationError.coreMLModelUnsupported("仅支持 .mlmodelc 或 .mlpackage 模型包")
        }

        let fm = FileManager.default
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { sourceURL.stopAccessingSecurityScopedResource() }
        }

        guard fm.fileExists(atPath: sourceURL.path) else {
            throw StemsSeparationError.fileOperationFailed("所选模型路径不存在")
        }

        do {
            try fm.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
            let destination = modelsDirectory.appendingPathComponent(sourceURL.lastPathComponent, isDirectory: true)
            let temp = modelsDirectory.appendingPathComponent(".tmp-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: temp) }
            try fm.copyItem(at: sourceURL, to: temp)
            try Task.checkCancellation()
            try StemsCachePaths.replaceDirectory(temp, at: destination)

            return InstalledCoreMLStemModel(
                name: destination.lastPathComponent,
                fileExtension: ext,
                url: destination,
                sizeBytes: Self.directoryByteSize(at: destination),
                importedAt: Date()
            )
        } catch {
            throw StemsSeparationError.fileOperationFailed(error.localizedDescription)
        }
    }

    public func removeModel(named name: String) throws {
        let fm = FileManager.default
        let target = modelsDirectory.appendingPathComponent(name)
        guard fm.fileExists(atPath: target.path) else { return }
        do {
            try fm.removeItem(at: target)
        } catch {
            throw StemsSeparationError.fileOperationFailed(error.localizedDescription)
        }
    }

    public func resolveModelURL(named name: String) -> URL? {
        let target = modelsDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: target.path) ? target : nil
    }

    @concurrent
    public func importAndInspect(from sourceURL: URL) async throws -> String {
        guard Self.supportedExtensions.contains(sourceURL.pathExtension.lowercased()) else {
            throw StemsSeparationError.coreMLModelUnsupported("仅支持 .mlmodelc 或 .mlpackage 模型包")
        }
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }
        let summary = try await inspect(url: sourceURL)
        try Task.checkCancellation()
        _ = try importModel(from: sourceURL)
        return summary
    }

    /// Inspects model I/O without treating an arbitrary tensor layout as a separation engine.
    @concurrent
    public func inspectModelSummary(named name: String) async throws -> String {
        try Task.checkCancellation()
        guard let url = resolveModelURL(named: name) else {
            throw StemsSeparationError.coreMLModelNotInstalled
        }
        return try await inspect(url: url)
    }

    @concurrent
    private func inspect(url: URL) async throws -> String {
        try Task.checkCancellation()
        #if canImport(CoreML)
        let compiledURL: URL
        if url.pathExtension.lowercased() == "mlpackage" {
            compiledURL = try await MLModel.compileModel(at: url)
        } else {
            compiledURL = url
        }
        defer { if compiledURL != url { try? FileManager.default.removeItem(at: compiledURL) } }
        try Task.checkCancellation()
        let model = try MLModel(contentsOf: compiledURL)
        func describe(_ features: [String: MLFeatureDescription]) -> String {
            features.keys.sorted().map { name in
                guard let shape = features[name]?.multiArrayConstraint?.shape else { return name }
                return "\(name) \(shape.map(\.stringValue).joined(separator: "×"))"
            }.joined(separator: ", ")
        }
        let inputs = describe(model.modelDescription.inputDescriptionsByName)
        let outputs = describe(model.modelDescription.outputDescriptionsByName)
        return "输入 [\(inputs)] · 输出 [\(outputs)]"
        #else
        throw StemsSeparationError.coreMLModelUnsupported("当前设备无法检查 CoreML 模型。")
        #endif
    }

    public static func directoryByteSize(at url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? Int64) ?? 0
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: []
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true, let size = values?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}

// MARK: - Observable Configuration & Cache Store

@Observable
@MainActor
public final class StemsConfigurationStore {
    public static let shared = StemsConfigurationStore()

    private enum Keys {
        static let backendMode = "stems.config.backendMode"
        static let demucsServerURL = "stems.config.demucsServerURL"
        static let demucsModel = "stems.config.demucsModel"
        static let importedCoreMLModelName = "stems.config.importedCoreMLModelName"
        static let demucsBearerTokenSecret = "stems.demucs.bearerToken"
    }

    private let defaults: UserDefaults
    private let secretStore: any SecretStore
    public let cacheDirectory: URL
    public let coreMLStore: StemsCoreMLModelStore

    public var backendMode: StemsBackendMode {
        didSet { defaults.set(backendMode.rawValue, forKey: Keys.backendMode) }
    }

    public var demucsServerURL: String {
        didSet {
            defaults.set(demucsServerURL, forKey: Keys.demucsServerURL)
            if oldValue != demucsServerURL { demucsModel = nil }
        }
    }

    public var demucsModel: String? {
        didSet { defaults.set(demucsModel, forKey: Keys.demucsModel) }
    }

    public var importedCoreMLModelName: String? {
        didSet {
            if let name = importedCoreMLModelName, !name.isEmpty {
                defaults.set(name, forKey: Keys.importedCoreMLModelName)
            } else {
                defaults.removeObject(forKey: Keys.importedCoreMLModelName)
            }
        }
    }

    public private(set) var cachedStemsBytes: Int64 = 0
    public private(set) var cachedBundleCount: Int = 0
    public private(set) var installedCoreMLModels: [InstalledCoreMLStemModel] = []

    public init(
        defaults: UserDefaults = .standard,
        secretStore: any SecretStore = KeychainSecretStore(),
        cacheDirectory: URL = StemsCachePaths.defaultCacheDirectory(),
        coreMLStore: StemsCoreMLModelStore = StemsCoreMLModelStore()
    ) {
        self.defaults = defaults
        self.secretStore = secretStore
        self.cacheDirectory = cacheDirectory
        self.coreMLStore = coreMLStore

        if let rawMode = defaults.string(forKey: Keys.backendMode),
           let parsed = StemsBackendMode(rawValue: rawMode) {
            self.backendMode = parsed
        } else {
            self.backendMode = .instantOnDeviceDSP
            if defaults.string(forKey: Keys.backendMode) != nil {
                defaults.set(StemsBackendMode.instantOnDeviceDSP.rawValue, forKey: Keys.backendMode)
            }
        }
        self.demucsModel = defaults.string(forKey: Keys.demucsModel)
        self.demucsServerURL = defaults.string(forKey: Keys.demucsServerURL) ?? ""
        self.importedCoreMLModelName = defaults.string(forKey: Keys.importedCoreMLModelName)

        refreshCacheStats()
        refreshInstalledCoreMLModels()
    }

    public func loadDemucsBearerToken() -> String {
        (try? secretStore.get(forKey: Keys.demucsBearerTokenSecret)) ?? ""
    }

    public func saveDemucsBearerToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try? secretStore.delete(forKey: Keys.demucsBearerTokenSecret)
        } else {
            try? secretStore.set(trimmed, forKey: Keys.demucsBearerTokenSecret)
        }
    }

    public func refreshCacheStats() {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            cachedStemsBytes = 0
            cachedBundleCount = 0
            return
        }
        var totalBytes: Int64 = 0
        var count = 0
        for entry in entries {
            totalBytes += StemsCoreMLModelStore.directoryByteSize(at: entry)
            if StemsCachePaths.loadManifest(in: entry) != nil {
                count += 1
            }
        }
        cachedStemsBytes = totalBytes
        cachedBundleCount = count
    }

    public func cachedBundle(for trackKey: String, sourceURL: URL) -> SeparatedStemsBundle? {
        let configuration: String
        switch backendMode {
        case .instantOnDeviceDSP:
            configuration = StemsCachePaths.configuration()
        case .selfHostedDemucs:
            guard let server = try? SelfHostedDemucsClient.normalizedBaseURL(from: demucsServerURL) else { return nil }
            configuration = StemsCachePaths.configuration(server: server, model: demucsModel)
        }
        let dir = StemsCachePaths.bundleDirectory(cacheRoot: cacheDirectory, trackKey: trackKey, backendMode: backendMode)
        return StemsCachePaths.cachedBundle(in: dir, key: trackKey, mode: backendMode,
                                            sourceURL: sourceURL, configuration: configuration)
    }

    public func clearCache() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: cacheDirectory.path) {
            try fm.removeItem(at: cacheDirectory)
        }
        refreshCacheStats()
    }

    public func refreshInstalledCoreMLModels() {
        installedCoreMLModels = coreMLStore.listModels()
        if let active = importedCoreMLModelName,
           !installedCoreMLModels.contains(where: { $0.name == active }) {
            importedCoreMLModelName = installedCoreMLModels.first?.name
        }
    }

    @discardableResult
    public func importCoreMLModel(from url: URL) throws -> InstalledCoreMLStemModel {
        let installed = try coreMLStore.importModel(from: url)
        refreshInstalledCoreMLModels()
        importedCoreMLModelName = installed.name
        return installed
    }

    public func removeCoreMLModel(named name: String) throws {
        try coreMLStore.removeModel(named: name)
        if importedCoreMLModelName == name {
            importedCoreMLModelName = nil
        }
        refreshInstalledCoreMLModels()
    }

    /// Runs the configured separation backend for a local/cached audio file.
    public func separate(
        sourceURL: URL,
        trackKey: String,
        forceRecompute: Bool = false,
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> SeparatedStemsBundle {
        let bundle: SeparatedStemsBundle
        switch backendMode {
        case .instantOnDeviceDSP:
            let engine = InstantDSPStemsSeparator(cacheRoot: cacheDirectory)
            bundle = try await engine.separate(
                sourceURL: sourceURL,
                trackKey: trackKey,
                forceRecompute: forceRecompute,
                progress: progress
            )

        case .selfHostedDemucs:
            let serverURL = try SelfHostedDemucsClient.normalizedBaseURL(from: demucsServerURL)
            let token = loadDemucsBearerToken()
            let client = SelfHostedDemucsClient(httpClient: httpClient, cacheRoot: cacheDirectory)
            bundle = try await client.separate(
                sourceURL: sourceURL,
                trackKey: trackKey,
                serverURL: serverURL,
                bearerToken: token.isEmpty ? nil : token,
                forceRecompute: forceRecompute,
                progress: progress
            )
            guard backendMode == .selfHostedDemucs,
                  serverURL == (try? SelfHostedDemucsClient.normalizedBaseURL(from: demucsServerURL)) else {
                throw CancellationError()
            }
            demucsModel = bundle.serverModel
        }
        try Task.checkCancellation()
        guard backendMode == bundle.backendMode else { throw CancellationError() }
        refreshCacheStats()
        return bundle
    }
}
