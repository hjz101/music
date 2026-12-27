import Accelerate
@preconcurrency import AVFoundation
import Foundation
import Observation

// MARK: - AudioChapter

public struct AudioChapter: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let startSeconds: TimeInterval
    public let endSeconds: TimeInterval?
    public let artworkData: Data?

    public init(
        id: String? = nil,
        title: String,
        startSeconds: TimeInterval,
        endSeconds: TimeInterval? = nil,
        artworkData: Data? = nil
    ) {
        let safeStart = max(0, startSeconds.isFinite ? startSeconds : 0)
        let safeEnd: TimeInterval? = endSeconds.flatMap { value in
            value.isFinite && value >= safeStart ? value : nil
        }
        self.id = id ?? "\(Int(safeStart * 1000))::\(title)"
        self.title = title
        self.startSeconds = safeStart
        self.endSeconds = safeEnd
        self.artworkData = artworkData
    }

    public func contains(time: TimeInterval) -> Bool {
        guard time.isFinite, time >= startSeconds else { return false }
        if let endSeconds {
            return time < endSeconds
        }
        return true
    }

    public var formattedStartTime: String {
        Self.formatTimestamp(startSeconds)
    }

    public static func formatTimestamp(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.isFinite ? seconds : 0))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

// MARK: - ChapterExtractor

public enum ChapterExtractor {
    /// Extracts embedded chapter markers from MP4 / M4B / M4A / QuickTime assets.
    public static func extractEmbeddedChapters(from url: URL) async throws -> [AudioChapter] {
        let asset = AVURLAsset(url: url)
        let preferred = Locale.preferredLanguages
        var groups = try await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: preferred)
        if groups.isEmpty {
            let locales = try await asset.load(.availableChapterLocales)
            if let firstLocale = locales.first {
                groups = try await asset.loadChapterMetadataGroups(
                    withTitleLocale: firstLocale,
                    containingItemsWithCommonKeys: [.commonKeyArtwork]
                )
            }
        }
        guard !groups.isEmpty else { return [] }

        var chapters: [AudioChapter] = []
        chapters.reserveCapacity(groups.count)

        for (index, group) in groups.enumerated() {
            let start = group.timeRange.start.seconds
            let duration = group.timeRange.duration.seconds
            let end: TimeInterval? = (duration.isFinite && duration > 0) ? (start + duration) : nil

            var title = "第 \(index + 1) 章"
            var artwork: Data?

            for item in group.items {
                if item.commonKey == .commonKeyTitle || item.identifier == .commonIdentifierTitle {
                    if let loadedTitle = try? await item.load(.stringValue),
                       !loadedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        title = loadedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                } else if item.commonKey == .commonKeyArtwork || item.identifier == .commonIdentifierArtwork {
                    if let data = try? await item.load(.dataValue), !data.isEmpty {
                        artwork = data
                    }
                }
            }

            chapters.append(
                AudioChapter(
                    id: "embedded-\(index)-\(Int(max(0, start) * 1000))",
                    title: title,
                    startSeconds: max(0, start.isFinite ? start : 0),
                    endSeconds: end,
                    artworkData: artwork
                )
            )
        }

        return finalizeChapterBounds(chapters, totalDuration: nil)
    }

    /// Parses timestamped chapters from podcast show notes / descriptions
    /// (e.g. `00:00 Intro`, `1:02:15 Outro`, `[05:30] - Topic`, `- (12:45) Chapter`).
    public static func parseChapters(
        fromDescription text: String,
        totalDuration: TimeInterval? = nil
    ) -> [AudioChapter] {
        let lines = text.components(separatedBy: .newlines)
        // Matches optional list prefix, optional opening bracket, HH:MM:SS or MM:SS, optional closing bracket
        let pattern = #"(?:^|\s)[\(\[\{]?(\d{1,2}:\d{2}(?::\d{2})?)[\)\]\}]?(?=\s|$|[-–—:：])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

        var rawChapters: [(start: TimeInterval, title: String)] = []

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let nsLine = trimmed as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)
            guard let match = regex.firstMatch(in: trimmed, range: fullRange),
                  match.numberOfRanges >= 2 else { continue }

            let tsRange = match.range(at: 1)
            let tsString = nsLine.substring(with: tsRange)
            guard let seconds = parseTimestamp(tsString) else { continue }

            let fullMatchRange = match.range(at: 0)
            let before = nsLine.substring(to: fullMatchRange.location)
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—•*·:：")))
            let after = nsLine.substring(from: fullMatchRange.location + fullMatchRange.length)
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—•*·:：")))

            let titleCandidate = !after.isEmpty ? after : before
            let cleanedTitle = titleCandidate.isEmpty ? "章节 \(AudioChapter.formatTimestamp(seconds))" : titleCandidate
            rawChapters.append((seconds, cleanedTitle))
        }

        guard !rawChapters.isEmpty else { return [] }

        let sorted = rawChapters.sorted { $0.start < $1.start }
        var deduped: [(start: TimeInterval, title: String)] = []
        for item in sorted {
            if let last = deduped.last, abs(last.start - item.start) < 0.5 {
                continue
            }
            deduped.append(item)
        }

        let preliminary = deduped.enumerated().map { idx, item in
            AudioChapter(
                id: "note-\(idx)-\(Int(item.start * 1000))",
                title: item.title,
                startSeconds: item.start,
                endSeconds: nil,
                artworkData: nil
            )
        }
        return finalizeChapterBounds(preliminary, totalDuration: totalDuration)
    }

    /// Returns the index of the chapter active at `time`.
    public static func currentChapterIndex(at time: TimeInterval, in chapters: [AudioChapter]) -> Int? {
        guard !chapters.isEmpty, time.isFinite else { return nil }
        let clamped = max(0, time)
        var bestIndex: Int?
        for (idx, chapter) in chapters.enumerated() {
            if chapter.startSeconds <= clamped + 0.05 {
                bestIndex = idx
            } else {
                break
            }
        }
        return bestIndex
    }

    private static func parseTimestamp(_ raw: String) -> TimeInterval? {
        let parts = raw.split(separator: ":").compactMap { Int($0) }
        if parts.count == 2 {
            let m = parts[0], s = parts[1]
            guard m >= 0, (0..<60).contains(s) else { return nil }
            return TimeInterval(m * 60 + s)
        } else if parts.count == 3 {
            let h = parts[0], m = parts[1], s = parts[2]
            guard h >= 0, (0..<60).contains(m), (0..<60).contains(s) else { return nil }
            return TimeInterval(h * 3600 + m * 60 + s)
        }
        return nil
    }

    private static func finalizeChapterBounds(
        _ chapters: [AudioChapter],
        totalDuration: TimeInterval?
    ) -> [AudioChapter] {
        let sorted = chapters.sorted { $0.startSeconds < $1.startSeconds }
        return sorted.enumerated().map { idx, chapter in
            let computedEnd: TimeInterval?
            if let explicit = chapter.endSeconds, explicit > chapter.startSeconds {
                computedEnd = explicit
            } else if idx + 1 < sorted.count {
                computedEnd = max(chapter.startSeconds, sorted[idx + 1].startSeconds)
            } else if let totalDuration, totalDuration.isFinite, totalDuration > chapter.startSeconds {
                computedEnd = totalDuration
            } else {
                computedEnd = nil
            }
            return AudioChapter(
                id: chapter.id,
                title: chapter.title,
                startSeconds: chapter.startSeconds,
                endSeconds: computedEnd,
                artworkData: chapter.artworkData
            )
        }
    }
}

// MARK: - ShowPlaybackProfile & Store

public struct ShowPlaybackProfile: Codable, Equatable, Identifiable, Sendable {
    public static let minPlaybackRate: Double = 0.75
    public static let maxPlaybackRate: Double = 3.0
    public static let maxSkipSeconds: Double = 600.0

    public var id: String { showKey }
    public let showKey: String
    public var playbackRate: Double
    public var hasExplicitPlaybackRate: Bool?
    public var smartSpeedEnabled: Bool
    public var vocalBoostEnabled: Bool
    public var skipIntroSeconds: Double
    public var skipOutroSeconds: Double
    public var lastTrackId: String?
    public var lastPositionSeconds: Double
    public var lastChapterIndex: Int?
    public var updatedAt: Date

    public init(
        showKey: String,
        playbackRate: Double = 1.0,
        smartSpeedEnabled: Bool = false,
        vocalBoostEnabled: Bool = false,
        skipIntroSeconds: Double = 0,
        skipOutroSeconds: Double = 0,
        lastTrackId: String? = nil,
        lastPositionSeconds: Double = 0,
        lastChapterIndex: Int? = nil,
        updatedAt: Date = Date()
    ) {
        self.showKey = showKey
        self.playbackRate = Self.clampRate(playbackRate)
        self.smartSpeedEnabled = smartSpeedEnabled
        self.vocalBoostEnabled = vocalBoostEnabled
        self.skipIntroSeconds = Self.clampSkip(skipIntroSeconds)
        self.skipOutroSeconds = Self.clampSkip(skipOutroSeconds)
        self.lastTrackId = lastTrackId
        self.lastPositionSeconds = max(0, lastPositionSeconds.isFinite ? lastPositionSeconds : 0)
        self.lastChapterIndex = lastChapterIndex
        self.updatedAt = updatedAt
    }

    public static func clampRate(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(maxPlaybackRate, max(minPlaybackRate, value))
    }

    public static func clampSkip(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(maxSkipSeconds, max(0, value))
    }

    /// Derives a stable per-show / per-book key grouping episodes of the same podcast or chapters of the same audiobook.
    public static func showKey(for track: Track) -> String {
        let album = (track.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let groupName: String
        if !album.isEmpty {
            groupName = album
        } else {
            let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            groupName = artist.isEmpty ? track.title : artist
        }
        return "\(track.sourceId)::\(groupName.lowercased())"
    }
}

/// Persists per-show / per-book playback preferences (speed, Smart Speed, vocal boost, skip intro/outro, last chapter).
@Observable
@MainActor
public final class ShowPlaybackProfileStore {
    public static let shared = ShowPlaybackProfileStore()

    public private(set) var profilesByKey: [String: ShowPlaybackProfile] = [:]
    public private(set) var revision: UInt64 = 0

    private let fileURL: URL

    public init(directory: URL? = nil) {
        let targetDir: URL
        if let directory {
            targetDir = directory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            targetDir = appSupport.appendingPathComponent("AudiobookShowProfiles", isDirectory: true)
        }
        self.fileURL = targetDir.appendingPathComponent("show_profiles.json")
        try? FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        loadFromDisk()
    }

    public func existingProfile(for showKey: String) -> ShowPlaybackProfile? {
        profilesByKey[showKey]
    }

    public func profile(for showKey: String) -> ShowPlaybackProfile {
        profilesByKey[showKey] ?? ShowPlaybackProfile(showKey: showKey)
    }

    public func profile(for track: Track) -> ShowPlaybackProfile {
        profile(for: ShowPlaybackProfile.showKey(for: track))
    }

    public func save(_ profile: ShowPlaybackProfile) {
        var normalized = profile
        normalized.playbackRate = ShowPlaybackProfile.clampRate(profile.playbackRate)
        if normalized.playbackRate != (profilesByKey[profile.showKey]?.playbackRate ?? 1) {
            normalized.hasExplicitPlaybackRate = true
        }
        normalized.skipIntroSeconds = ShowPlaybackProfile.clampSkip(profile.skipIntroSeconds)
        normalized.skipOutroSeconds = ShowPlaybackProfile.clampSkip(profile.skipOutroSeconds)
        normalized.lastPositionSeconds = max(0, profile.lastPositionSeconds.isFinite ? profile.lastPositionSeconds : 0)
        normalized.updatedAt = Date()
        var next = profilesByKey
        next[normalized.showKey] = normalized
        persist(next)
    }

    @discardableResult
    public func update(showKey: String, _ mutate: (inout ShowPlaybackProfile) -> Void) -> ShowPlaybackProfile {
        var current = profile(for: showKey)
        mutate(&current)
        save(current)
        return profile(for: showKey)
    }

    public func recordProgress(
        showKey: String,
        trackId: String,
        positionSeconds: Double,
        chapterIndex: Int?
    ) {
        _ = update(showKey: showKey) { profile in
            profile.lastTrackId = trackId
            profile.lastPositionSeconds = max(0, positionSeconds.isFinite ? positionSeconds : 0)
            profile.lastChapterIndex = chapterIndex
        }
    }

    /// Bridges playback rate and long-audio enablement into existing `LongAudioBookmarkStore`.
    public func syncToBookmarkStore(_ bookmarkStore: LongAudioBookmarkStore, for track: Track) {
        let p = profile(for: track)
        bookmarkStore.setManualLongAudio(true, for: track)
        bookmarkStore.setCustomPlaybackRate(Float(ShowPlaybackProfile.clampRate(p.playbackRate)), for: track)
    }

    public func removeProfile(for showKey: String) {
        var next = profilesByKey
        guard next.removeValue(forKey: showKey) != nil else { return }
        persist(next)
    }

    public private(set) var lastWriteError: String?
    private var unreadable = false

    private func loadFromDisk() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            profilesByKey = try JSONDecoder().decode([String: ShowPlaybackProfile].self, from: Data(contentsOf: fileURL))
        } catch {
            unreadable = true
            lastWriteError = "节目设置无法读取，已保留原文件。"
        }
    }

    private func persist(_ next: [String: ShowPlaybackProfile]) {
        guard !unreadable else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: fileURL, options: .atomic)
            profilesByKey = next
            revision &+= 1
            lastWriteError = nil
        } catch {
            lastWriteError = "节目设置未保存：\(error.localizedDescription)"
        }
    }
}

// MARK: - SmartSpeedAnalyzer

public struct SilenceSpan: Codable, Equatable, Hashable, Sendable {
    public let startSeconds: TimeInterval
    public let endSeconds: TimeInterval

    public var duration: TimeInterval { max(0, endSeconds - startSeconds) }

    public init(startSeconds: TimeInterval, endSeconds: TimeInterval) {
        let s = max(0, startSeconds.isFinite ? startSeconds : 0)
        let e = max(s, endSeconds.isFinite ? endSeconds : s)
        self.startSeconds = s
        self.endSeconds = e
    }

    public func contains(_ time: TimeInterval) -> Bool {
        time >= startSeconds && time < endSeconds
    }
}

public struct SmartSpeedAnalysis: Codable, Equatable, Sendable {
    public let totalDurationSeconds: TimeInterval
    public let silenceSpans: [SilenceSpan]
    public let totalSilenceSeconds: TimeInterval
    public let estimatedTimeSavedSeconds: TimeInterval
    public let thresholdDB: Double
    public let minSilenceDuration: TimeInterval

    public init(
        totalDurationSeconds: TimeInterval,
        silenceSpans: [SilenceSpan],
        totalSilenceSeconds: TimeInterval,
        estimatedTimeSavedSeconds: TimeInterval,
        thresholdDB: Double,
        minSilenceDuration: TimeInterval
    ) {
        self.totalDurationSeconds = totalDurationSeconds
        self.silenceSpans = silenceSpans
        self.totalSilenceSeconds = totalSilenceSeconds
        self.estimatedTimeSavedSeconds = estimatedTimeSavedSeconds
        self.thresholdDB = thresholdDB
        self.minSilenceDuration = minSilenceDuration
    }

    /// Computes real-time speed multiplier at `time`: `1.0x` on speech, `1.65x`–`2.2x` on silent pauses.
    public func speedMultiplier(at time: TimeInterval) -> Double {
        guard time.isFinite else { return 1.0 }
        // Binary search over sorted silence spans
        var low = 0
        var high = silenceSpans.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let span = silenceSpans[mid]
            if time < span.startSeconds {
                high = mid - 1
            } else if time >= span.endSeconds {
                low = mid + 1
            } else {
                return Self.multiplier(forSilenceDuration: span.duration)
            }
        }
        return 1.0
    }

    /// Returns effective playback rate applying Smart Speed on top of the user's preferred `baseRate`.
    public func effectiveRate(at time: TimeInterval, baseRate: Double) -> Double {
        let safeBase = ShowPlaybackProfile.clampRate(baseRate)
        return min(ShowPlaybackProfile.maxPlaybackRate, safeBase * speedMultiplier(at: time))
    }

    /// Maps silence span duration to an adaptive multiplier in `[1.65, 2.2]`.
    public static func multiplier(forSilenceDuration duration: TimeInterval) -> Double {
        let normalized = min(1.0, max(0.0, (duration - 0.6) / 2.4))
        return 1.65 + normalized * (2.2 - 1.65)
    }
}

/// Scans local audio via `AVAudioFile` to locate silent pauses (`> 0.6s` below `-38 dB`) for Smart Speed acceleration.
public enum SmartSpeedAnalyzer {
    public static let defaultThresholdDB: Double = -38.0
    public static let defaultMinSilenceDuration: TimeInterval = 0.6

    public static func analyzeAsync(fileURL: URL) async throws -> SmartSpeedAnalysis {
        let task = Task.detached(priority: .utility) { try analyze(fileURL: fileURL) }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    public static func analyze(
        fileURL: URL,
        thresholdDB: Double = SmartSpeedAnalyzer.defaultThresholdDB,
        minSilenceDuration: TimeInterval = SmartSpeedAnalyzer.defaultMinSilenceDuration,
        frameDurationSeconds: TimeInterval = 0.02
    ) throws -> SmartSpeedAnalysis {
        let audioFile = try AVAudioFile(forReading: fileURL)
        let format = audioFile.processingFormat
        let sampleRate = max(8_000.0, format.sampleRate)
        let channelCount = max(1, Int(format.channelCount))
        let totalFrames = Int(audioFile.length)
        let totalDuration = Double(totalFrames) / sampleRate

        guard totalFrames > 0, totalDuration > 0 else {
            return SmartSpeedAnalysis(
                totalDurationSeconds: 0,
                silenceSpans: [],
                totalSilenceSeconds: 0,
                estimatedTimeSavedSeconds: 0,
                thresholdDB: thresholdDB,
                minSilenceDuration: minSilenceDuration
            )
        }

        let safeFrameDuration = min(0.1, max(0.01, frameDurationSeconds))
        let windowFrames = max(64, Int(sampleRate * safeFrameDuration))
        let readChunkFrames = AVAudioFrameCount(windowFrames * 32)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: readChunkFrames) else {
            return SmartSpeedAnalysis(
                totalDurationSeconds: totalDuration,
                silenceSpans: [],
                totalSilenceSeconds: 0,
                estimatedTimeSavedSeconds: 0,
                thresholdDB: thresholdDB,
                minSilenceDuration: minSilenceDuration
            )
        }

        var spans: [SilenceSpan] = []
        var currentSilenceStart: TimeInterval?
        var processedFrames = 0

        while audioFile.framePosition < audioFile.length {
            try Task.checkCancellation()
            buffer.frameLength = 0
            try audioFile.read(into: buffer, frameCount: readChunkFrames)
            let count = Int(buffer.frameLength)
            if count == 0 { break }
            guard let channelData = buffer.floatChannelData else { break }

            var offset = 0
            while offset < count {
                let sliceLen = min(windowFrames, count - offset)
                var maxChannelRMS: Float = 0
                for ch in 0..<channelCount {
                    var rms: Float = 0
                    vDSP_rmsqv(channelData[ch].advanced(by: offset), 1, &rms, vDSP_Length(sliceLen))
                    if rms > maxChannelRMS {
                        maxChannelRMS = rms
                    }
                }

                let db = 20.0 * log10(Double(max(maxChannelRMS, 1e-9)))
                let windowStartTime = Double(processedFrames + offset) / sampleRate
                let windowEndTime = Double(processedFrames + offset + sliceLen) / sampleRate

                if db < thresholdDB {
                    if currentSilenceStart == nil {
                        currentSilenceStart = windowStartTime
                    }
                } else if let start = currentSilenceStart {
                    let duration = windowStartTime - start
                    if duration > minSilenceDuration {
                        spans.append(SilenceSpan(startSeconds: start, endSeconds: windowStartTime))
                    }
                    currentSilenceStart = nil
                }

                offset += sliceLen
                _ = windowEndTime
            }
            processedFrames += count
        }

        if let start = currentSilenceStart {
            let duration = totalDuration - start
            if duration > minSilenceDuration {
                spans.append(SilenceSpan(startSeconds: start, endSeconds: totalDuration))
            }
        }

        let totalSilence = spans.reduce(0.0) { $0 + $1.duration }
        let saved = spans.reduce(0.0) { acc, span in
            let mult = SmartSpeedAnalysis.multiplier(forSilenceDuration: span.duration)
            return acc + span.duration * (1.0 - 1.0 / mult)
        }

        return SmartSpeedAnalysis(
            totalDurationSeconds: totalDuration,
            silenceSpans: spans,
            totalSilenceSeconds: totalSilence,
            estimatedTimeSavedSeconds: saved,
            thresholdDB: thresholdDB,
            minSilenceDuration: minSilenceDuration
        )
    }
}
