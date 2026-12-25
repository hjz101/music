import AVFoundation
import Foundation
import MusicCore
import Observation
import Speech

enum SpeechLyricsLocale: String, CaseIterable, Identifiable, Sendable {
    case zhCN = "zh-CN"
    case yueHK = "yue-HK"
    case enUS = "en-US"
    case jaJP = "ja-JP"
    case koKR = "ko-KR"

    var id: String { rawValue }

    var locale: Locale {
        Locale(identifier: rawValue)
    }

    var displayName: String {
        switch self {
        case .zhCN: return "中文（普通话）"
        case .yueHK: return "粤语（香港）"
        case .enUS: return "English (US)"
        case .jaJP: return "日本語"
        case .koKR: return "한국어"
        }
    }

    var shortName: String {
        switch self {
        case .zhCN: return "普通话"
        case .yueHK: return "粤语"
        case .enUS: return "英文"
        case .jaJP: return "日语"
        case .koKR: return "韩语"
        }
    }
}

enum SpeechToLyricsError: LocalizedError, Sendable {
    case permissionDenied
    case permissionRestricted
    case recognizerUnavailable(String)
    case onDeviceUnsupported(String)
    case audioFileUnavailable
    case noSpeechDetected
    case cancelled
    case recognitionFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "未授予语音识别权限，请在系统「设置 > 隐私与安全性 > 语音识别」中允许本应用。"
        case .permissionRestricted:
            return "当前设备受策略限制，无法使用系统语音识别。"
        case .recognizerUnavailable(let lang):
            return "系统语音识别器（\(lang)）当前不可用，请稍后重试或检查系统语音模型。"
        case .onDeviceUnsupported(let lang):
            return "当前设备尚未支持「\(lang)」离线端侧识别。可开启「允许云端回退」或在系统设置下载离线听写模型。"
        case .audioFileUnavailable:
            return "找不到可读的本地或缓存音频文件。"
        case .noSpeechDetected:
            return "未在音频中识别到清晰人声歌词（可能为纯音乐或伴奏比例过高）。"
        case .cancelled:
            return "已取消语音转歌词。"
        case .recognitionFailed(let reason):
            return "语音转歌词失败：\(reason)"
        }
    }
}

/// Coordinates Apple `Speech` framework audio-file transcription into timestamped `.lrc` lyrics.
/// Prefers on-device recognition (`supportsOnDeviceRecognition`) with optional graceful fallback.
@Observable
@MainActor
final class SpeechToLyricsService {
    private(set) var isTranscribing = false
    private(set) var progress: Double = 0
    private(set) var statusText: String = "准备就绪"
    private(set) var partialTranscript: String = ""
    private(set) var generatedLRC: String = ""
    private(set) var generatedLineCount: Int = 0
    private(set) var usedOnDeviceRecognition = false
    private(set) var errorMessage: String?
    private(set) var authorizationStatus: SFSpeechRecognizerAuthorizationStatus = SFSpeechRecognizer.authorizationStatus()

    private var activeTask: SFSpeechRecognitionTask?
    private var cancelRequested = false

    func supportsOnDevice(for locale: SpeechLyricsLocale) -> Bool {
        SFSpeechRecognizer(locale: locale.locale)?.supportsOnDeviceRecognition ?? false
    }

    func refreshAuthorizationStatus() {
        authorizationStatus = SFSpeechRecognizer.authorizationStatus()
    }

    func requestAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined {
            authorizationStatus = current
            return current
        }
        let granted = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        authorizationStatus = granted
        return granted
    }

    func cancel() {
        cancelRequested = true
        activeTask?.cancel()
        activeTask = nil
        isTranscribing = false
        statusText = "已取消转写"
    }

    func reset() {
        cancel()
        progress = 0
        partialTranscript = ""
        generatedLRC = ""
        generatedLineCount = 0
        usedOnDeviceRecognition = false
        errorMessage = nil
        statusText = "准备就绪"
    }

    @discardableResult
    func transcribe(
        audioURL: URL,
        locale: SpeechLyricsLocale,
        preferOnDevice: Bool = true,
        allowCloudFallback: Bool = true,
        title: String? = nil,
        artist: String? = nil,
        options: SpeechLyricFormattingOptions = .init()
    ) async throws -> String {
        guard FileManager.default.fileExists(atPath: audioURL.path) else {
            let err = SpeechToLyricsError.audioFileUnavailable
            errorMessage = err.localizedDescription
            throw err
        }

        cancel()
        cancelRequested = false
        isTranscribing = true
        progress = 0.04
        partialTranscript = ""
        generatedLRC = ""
        generatedLineCount = 0
        errorMessage = nil
        statusText = "正在检查语音识别权限…"

        defer {
            activeTask = nil
            isTranscribing = false
        }

        let auth = await requestAuthorization()
        switch auth {
        case .authorized:
            break
        case .denied:
            let err = SpeechToLyricsError.permissionDenied
            errorMessage = err.localizedDescription
            statusText = "权限未开启"
            throw err
        case .restricted:
            let err = SpeechToLyricsError.permissionRestricted
            errorMessage = err.localizedDescription
            statusText = "设备受限"
            throw err
        case .notDetermined:
            let err = SpeechToLyricsError.permissionDenied
            errorMessage = err.localizedDescription
            statusText = "未确认权限"
            throw err
        @unknown default:
            let err = SpeechToLyricsError.permissionDenied
            errorMessage = err.localizedDescription
            throw err
        }

        guard let recognizer = SFSpeechRecognizer(locale: locale.locale), recognizer.isAvailable else {
            let err = SpeechToLyricsError.recognizerUnavailable(locale.displayName)
            errorMessage = err.localizedDescription
            statusText = "识别器不可用"
            throw err
        }

        let onDeviceAvailable = recognizer.supportsOnDeviceRecognition
        let request = SFSpeechURLRecognitionRequest(url: audioURL)
        request.shouldReportPartialResults = true
        request.addsPunctuation = true

        if preferOnDevice {
            if onDeviceAvailable {
                request.requiresOnDeviceRecognition = true
                usedOnDeviceRecognition = true
                statusText = "正在离线端侧识别（\(locale.shortName)）…"
            } else if allowCloudFallback {
                request.requiresOnDeviceRecognition = false
                usedOnDeviceRecognition = false
                statusText = "端侧暂不支持，已自动回退在线识别（\(locale.shortName)）…"
            } else {
                let err = SpeechToLyricsError.onDeviceUnsupported(locale.displayName)
                errorMessage = err.localizedDescription
                statusText = "端侧模型不可用"
                throw err
            }
        } else {
            request.requiresOnDeviceRecognition = false
            usedOnDeviceRecognition = false
            statusText = "正在识别人声歌词（\(locale.shortName)）…"
        }

        let totalDuration = Self.probeDuration(for: audioURL)

        let words: [TimedSpeechWord] = try await withCheckedThrowingContinuation { continuation in
            let guardBox = ContinuationGuard(continuation)
            let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                if let result {
                    let transcription = result.bestTranscription
                    let segments = transcription.segments
                    let extractedWords = segments.map { seg in
                        TimedSpeechWord(
                            text: seg.substring,
                            timestamp: seg.timestamp,
                            duration: seg.duration
                        )
                    }
                    let lastTimestamp = segments.last.map { $0.timestamp + $0.duration } ?? 0
                    let computedProgress: Double = {
                        if result.isFinal { return 1.0 }
                        guard totalDuration > 0.5 else {
                            return min(0.88, 0.12 + Double(segments.count) * 0.015)
                        }
                        return max(0.08, min(0.95, lastTimestamp / totalDuration))
                    }()
                    let preview = transcription.formattedString

                    Task { @MainActor [weak self] in
                        guard let self, !self.cancelRequested else { return }
                        self.progress = computedProgress
                        self.partialTranscript = preview
                    }

                    if result.isFinal {
                        guardBox.resume(returning: extractedWords)
                        return
                    }
                }

                if let error {
                    let nsErr = error as NSError
                    // Speech framework cancellation code (216 / 203 / user cancelled)
                    if nsErr.domain == "kAFAssistantErrorDomain" && (nsErr.code == 216 || nsErr.code == 203) {
                        guardBox.resume(throwing: SpeechToLyricsError.cancelled)
                    } else {
                        guardBox.resume(throwing: SpeechToLyricsError.recognitionFailed(error.localizedDescription))
                    }
                }
            }
            self.activeTask = task
        }

        if cancelRequested {
            throw SpeechToLyricsError.cancelled
        }

        let lines = SpeechToLyricsFormatter.groupLines(from: words, options: options)
        guard !lines.isEmpty else {
            let err = SpeechToLyricsError.noSpeechDetected
            errorMessage = err.localizedDescription
            statusText = "未识别到歌词"
            throw err
        }

        let lrc = SpeechToLyricsFormatter.formatLRC(from: lines, title: title, artist: artist)
        generatedLRC = lrc
        generatedLineCount = lines.count
        progress = 1.0
        statusText = "已生成 \(lines.count) 行时间轴歌词"
        return lrc
    }

    private static func probeDuration(for url: URL) -> TimeInterval {
        if let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 {
            return Double(file.length) / file.processingFormat.sampleRate
        }
        return 0
    }
}

private final class ContinuationGuard<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(throwing: error)
    }
}
