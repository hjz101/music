import Foundation

// MARK: - Pipeline Options & Stages

public struct LocalPipelineOptions: Codable, Equatable, Sendable {
    public var scrapeMetadata: Bool
    public var fetchLyrics: Bool
    public var scanLoudness: Bool
    public var verifyLosslessSpectrum: Bool
    public var detectDuplicates: Bool
    public var writeAudioTags: Bool
    public var organizeSandboxFolders: Bool

    public init(
        scrapeMetadata: Bool = true,
        fetchLyrics: Bool = true,
        scanLoudness: Bool = true,
        verifyLosslessSpectrum: Bool = true,
        detectDuplicates: Bool = true,
        writeAudioTags: Bool = false,
        organizeSandboxFolders: Bool = false
    ) {
        self.scrapeMetadata = scrapeMetadata
        self.fetchLyrics = fetchLyrics
        self.scanLoudness = scanLoudness
        self.verifyLosslessSpectrum = verifyLosslessSpectrum
        self.detectDuplicates = detectDuplicates
        self.writeAudioTags = writeAudioTags
        self.organizeSandboxFolders = organizeSandboxFolders
    }

    /// True when neither tag writeback nor sandbox folder reorganization is enabled.
    public var isDryRun: Bool {
        !writeAudioTags && !organizeSandboxFolders
    }

    public static let dryRunPreview = LocalPipelineOptions()
    public static let fullApply = LocalPipelineOptions(
        writeAudioTags: true,
        organizeSandboxFolders: true
    )
}

public enum LocalPipelineStage: String, CaseIterable, Identifiable, Codable, Sendable {
    case scrapeMetadata
    case fetchLyrics
    case scanLoudness
    case verifyLosslessSpectrum
    case detectDuplicates
    case tagWriteAndOrganize

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .scrapeMetadata: return "元数据刮削与文件名清洗"
        case .fetchLyrics: return "多源同步歌词补齐"
        case .scanLoudness: return "专辑 LUFS 响度扫描"
        case .verifyLosslessSpectrum: return "真假无损频谱鉴定"
        case .detectDuplicates: return "重复低码率智能检测"
        case .tagWriteAndOrganize: return "回写音频标签与归档"
        }
    }

    public var shortName: String {
        switch self {
        case .scrapeMetadata: return "刮削"
        case .fetchLyrics: return "歌词"
        case .scanLoudness: return "LUFS"
        case .verifyLosslessSpectrum: return "频谱"
        case .detectDuplicates: return "去重"
        case .tagWriteAndOrganize: return "写回"
        }
    }

    public var subtitle: String {
        switch self {
        case .scrapeMetadata: return "清理序号/码率/下划线杂音并多源匹配标题、歌手、专辑与封面"
        case .fetchLyrics: return "通过 AMLL TTML、LRCLIB 与曲库源补齐缺失歌词并写入缓存"
        case .scanLoudness: return "按专辑计算 ITU-R BS.1770 LUFS 与防削波 Album Gain"
        case .verifyLosslessSpectrum: return "对 FLAC / WAV / AIFF / ALAC 执行 FFT 高频截止鉴定"
        case .detectDuplicates: return "识别同名重复版本并标记建议保留的最高音质母带"
        case .tagWriteAndOrganize: return "原子回写 MP3/FLAC/M4A 标签头并按 歌手/专辑 归档沙盒文件"
        }
    }

    public var iconName: String {
        switch self {
        case .scrapeMetadata: return "sparkles.rectangle.stack"
        case .fetchLyrics: return "text.quote"
        case .scanLoudness: return "waveform.badge.magnifyingglass"
        case .verifyLosslessSpectrum: return "waveform.path.ecg"
        case .detectDuplicates: return "doc.on.doc"
        case .tagWriteAndOrganize: return "tag.fill"
        }
    }
}

// MARK: - Verdicts, Inputs, Progress & Reports

public enum PipelineLosslessVerdict: String, Codable, Equatable, Sendable {
    case genuine
    case suspectedFake
    case lossy
    case skipped

    public var displayName: String {
        switch self {
        case .genuine: return "真无损"
        case .suspectedFake: return "疑似假无损"
        case .lossy: return "有损音频"
        case .skipped: return "未检测"
        }
    }
}

public struct CleanedFilenameResult: Equatable, Sendable {
    public let title: String
    public let artist: String?
    public let searchQuery: String

    public init(title: String, artist: String?, searchQuery: String) {
        self.title = title
        self.artist = artist
        self.searchQuery = searchQuery
    }
}

private final class PipelineResultBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?
    init() {}
    func store(_ value: Value) { lock.withLock { stored = value } }
    func load() -> Value? { lock.withLock { stored } }
}

public struct PipelineTrackInput: Identifiable, Sendable {
    public var id: String { "\(track.sourceId)::\(track.id)" }
    public let track: Track
    public let fileURL: URL?
    public let fileExtensionHint: String?
    public let fileAccessor: (@Sendable (_ body: @Sendable (URL) async throws -> Void) async throws -> Void)?

    public init(
        track: Track,
        fileURL: URL? = nil,
        fileExtensionHint: String? = nil,
        fileAccessor: (@Sendable (_ body: @Sendable (URL) async throws -> Void) async throws -> Void)? = nil
    ) {
        self.track = track
        self.fileURL = fileURL
        self.fileExtensionHint = fileExtensionHint ?? fileURL?.pathExtension.lowercased()
        self.fileAccessor = fileAccessor
    }

    fileprivate func withAccessibleURL<T: Sendable>(
        _ work: @escaping @Sendable (URL) async throws -> T
    ) async throws -> T? {
        if let fileURL {
            return try await work(fileURL)
        }
        if let fileAccessor {
            let box = PipelineResultBox<T>()
            try await fileAccessor { url in
                let value = try await work(url)
                box.store(value)
            }
            return box.load()
        }
        return nil
    }
}

public struct LocalPipelineProgress: Equatable, Sendable {
    public let stage: LocalPipelineStage
    public let completedTracks: Int
    public let totalTracks: Int
    public let currentTrackTitle: String
    public let fraction: Double

    public init(
        stage: LocalPipelineStage,
        completedTracks: Int,
        totalTracks: Int,
        currentTrackTitle: String,
        fraction: Double
    ) {
        self.stage = stage
        self.completedTracks = completedTracks
        self.totalTracks = totalTracks
        self.currentTrackTitle = currentTrackTitle
        self.fraction = min(1.0, max(0.0, fraction))
    }
}

public struct LocalPipelineTrackReport: Identifiable, Sendable {
    public var id: String { "\(track.sourceId)::\(track.id)" }
    public let track: Track
    public let cleanedQuery: String?
    public let scrapedMetadata: ScrapedTrackMetadata?
    public let fetchedLyricLineCount: Int
    public let fetchedLyricPayload: LyricPayload?
    public let integratedLUFS: Double?
    public let albumGainDB: Double?
    public let losslessVerdict: PipelineLosslessVerdict
    public let spectrogramCutoffHz: Double?
    public let rawSpectrogramVerdict: LosslessAuthenticityVerdict?
    public let isDuplicateCandidate: Bool
    public let duplicateKeepTitle: String?
    public let tagWriteSucceeded: Bool
    public let notes: [String]

    public init(
        track: Track,
        cleanedQuery: String? = nil,
        scrapedMetadata: ScrapedTrackMetadata? = nil,
        fetchedLyricLineCount: Int = 0,
        fetchedLyricPayload: LyricPayload? = nil,
        integratedLUFS: Double? = nil,
        albumGainDB: Double? = nil,
        losslessVerdict: PipelineLosslessVerdict = .skipped,
        spectrogramCutoffHz: Double? = nil,
        rawSpectrogramVerdict: LosslessAuthenticityVerdict? = nil,
        isDuplicateCandidate: Bool = false,
        duplicateKeepTitle: String? = nil,
        tagWriteSucceeded: Bool = false,
        notes: [String] = []
    ) {
        self.track = track
        self.cleanedQuery = cleanedQuery
        self.scrapedMetadata = scrapedMetadata
        self.fetchedLyricLineCount = fetchedLyricLineCount
        self.fetchedLyricPayload = fetchedLyricPayload
        self.integratedLUFS = integratedLUFS
        self.albumGainDB = albumGainDB
        self.losslessVerdict = losslessVerdict
        self.spectrogramCutoffHz = spectrogramCutoffHz
        self.rawSpectrogramVerdict = rawSpectrogramVerdict
        self.isDuplicateCandidate = isDuplicateCandidate
        self.duplicateKeepTitle = duplicateKeepTitle
        self.tagWriteSucceeded = tagWriteSucceeded
        self.notes = notes
    }
}

public struct LocalPipelineSummary: Sendable {
    public let reports: [LocalPipelineTrackReport]
    public let scrapedCount: Int
    public let lyricsFetchedCount: Int
    public let lufsScannedCount: Int
    public let lufsAlbumCount: Int
    public let genuineLosslessCount: Int
    public let fakeLosslessSuspectCount: Int
    public let duplicateGroupCount: Int
    public let duplicateRemovableCount: Int
    public let tagsWrittenCount: Int
    public let organizedFolderCount: Int
    public let elapsedSeconds: TimeInterval
    public let isDryRun: Bool
    public let wasCancelled: Bool

    public init(
        reports: [LocalPipelineTrackReport],
        scrapedCount: Int,
        lyricsFetchedCount: Int,
        lufsScannedCount: Int,
        lufsAlbumCount: Int = 0,
        genuineLosslessCount: Int,
        fakeLosslessSuspectCount: Int,
        duplicateGroupCount: Int,
        duplicateRemovableCount: Int,
        tagsWrittenCount: Int,
        organizedFolderCount: Int,
        elapsedSeconds: TimeInterval,
        isDryRun: Bool,
        wasCancelled: Bool = false
    ) {
        self.reports = reports
        self.scrapedCount = scrapedCount
        self.lyricsFetchedCount = lyricsFetchedCount
        self.lufsScannedCount = lufsScannedCount
        self.lufsAlbumCount = lufsAlbumCount
        self.genuineLosslessCount = genuineLosslessCount
        self.fakeLosslessSuspectCount = fakeLosslessSuspectCount
        self.duplicateGroupCount = duplicateGroupCount
        self.duplicateRemovableCount = duplicateRemovableCount
        self.tagsWrittenCount = tagsWrittenCount
        self.organizedFolderCount = organizedFolderCount
        self.elapsedSeconds = elapsedSeconds
        self.isDryRun = isDryRun
        self.wasCancelled = wasCancelled
    }
}

// MARK: - Full-Auto Local Library Acoustic Organizer Pipeline

/// Orchestrates existing local metadata scraping, multi-source lyric enrichment, BS.1770 album LUFS scanning,
/// FFT lossless spectrogram authenticity verification, fuzzy duplicate detection, and opt-in atomic tag writeback
/// & sandbox organization into a single cancellable, preview-first audiophile pipeline.
public final class LocalLibraryAutoOrganizerPipeline: Sendable {
    private static let losslessCandidateExtensions: Set<String> = ["flac", "wav", "aiff", "aif", "alac", "m4a"]
    private static let knownLossyExtensions: Set<String> = ["mp3", "aac", "ogg", "opus", "mp2", "wma"]
    private static let strippableExtensions: Set<String> = LocalLibraryManager.supportedExtensions
        .union(["lrc", "ogg", "opus", "wma", "ape", "dsf", "dff"])

    private let loudnessAnalyzer: LoudnessAnalyzer
    private let lyricCacheStore: LyricCacheStore?
    private let amllProvider: AMLLLyricProvider?
    private let lrclibProvider: LRCLIBProvider?
    private let metadataScraper: LocalMetadataScraperService
    private let fallbackToOfficialScraperWhenProvidersEmpty: Bool

    public init(
        loudnessAnalyzer: LoudnessAnalyzer = .shared,
        lyricCacheStore: LyricCacheStore? = nil,
        amllProvider: AMLLLyricProvider? = .shared,
        lrclibProvider: LRCLIBProvider? = LRCLIBProvider(),
        metadataScraper: LocalMetadataScraperService = LocalMetadataScraperService(),
        fallbackToOfficialScraperWhenProvidersEmpty: Bool = true
    ) {
        self.loudnessAnalyzer = loudnessAnalyzer
        self.lyricCacheStore = lyricCacheStore
        self.amllProvider = amllProvider
        self.lrclibProvider = lrclibProvider
        self.metadataScraper = metadataScraper
        self.fallbackToOfficialScraperWhenProvidersEmpty = fallbackToOfficialScraperWhenProvidersEmpty
    }

    // MARK: - Filename Noise Cleaning

    /// Cleans noisy filenames such as `"01. Track_Name (320k).flac"` or `"02_Jay_Chou_-_Qingtian_[FLAC_24bit].flac"`
    /// into normalized title, optional artist, and search query strings before online catalog scraping.
    public static func cleanNoisyFilename(_ raw: String) -> CleanedFilenameResult {
        let lastComponent = (raw as NSString).lastPathComponent
        let ext = (lastComponent as NSString).pathExtension.lowercased()
        var stem: String
        if !ext.isEmpty, strippableExtensions.contains(ext) {
            stem = (lastComponent as NSString).deletingPathExtension
        } else {
            stem = lastComponent
        }
        stem = stem.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip trailing website watermarks like "[www.example.com]" or "- example.com".
        let sitePattern = "(?i)(?:\\s*[\\[【\\(（][^\\]】\\)）]*(?:www\\.|\\.com|\\.net|\\.org|\\.cn)[^\\]】\\)）]*[\\]】\\)）]|\\s*[-_]+\\s*(?:www\\.)?[a-z0-9\\-]+\\.(?:com|net|org|cn)\\b)"
        stem = stem.replacingOccurrences(of: sitePattern, with: "", options: .regularExpression)

        // Strip bracketed bitrate / format / audio-quality badges (supports spaces or underscores inside brackets).
        let badgePattern = "(?i)\\s*[\\[【\\(（][^\\]】\\)）]*(?:flac|alac|wav|aiff|mp3|aac|ape|dsd|hi[\\s_\\-]?res|sq|hq|320k(?:bps)?|256k(?:bps)?|192k(?:bps)?|128k(?:bps)?|24[\\s_\\-]?bit|16[\\s_\\-]?bit|44\\.1k(?:hz)?|48k(?:hz)?|96k(?:hz)?|192k(?:hz)?|lossless|无损|母带|cd[\\s_\\-]?rip|official[\\s_\\-]?(?:audio|mv|video))[^\\]】\\)）]*[\\]】\\)）]"
        stem = stem.replacingOccurrences(of: badgePattern, with: "", options: .regularExpression)

        // Strip leading disc/track numbers like "CD1-02. ", "01. ", "01 - ", "01_", "(01) ", "[01] ", "01 ".
        let trackPrefixPattern = "^(?i)(?:(?:cd|disc)\\s*\\d{1,2}\\s*[-_\\.]\\s*)?(?:[\\[\\(]?\\d{1,3}[\\]\\)]?\\s*[\\._\\-、]+\\s*|\\d{1,2}\\s+)"
        stem = stem.replacingOccurrences(of: trackPrefixPattern, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip trailing standalone bitrate/format tokens like "_320k" or " FLAC".
        let trailingTokenPattern = "(?i)(?:[\\s_\\-]+(?:320k(?:bps)?|256k(?:bps)?|192k(?:bps)?|128k(?:bps)?|flac|alac|wav|mp3|aac|hq|sq|lossless|hi-?res))+$"
        stem = stem.replacingOccurrences(of: trailingTokenPattern, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Normalize explicit artist-title separators (" - ", " — ", " – ", "_-_") before converting underscores to spaces.
        let sepNormalized = stem.replacingOccurrences(
            of: "(?:\\s+|_+)[—–-](?:\\s+|_+)",
            with: " | ",
            options: .regularExpression
        )
        let parts = sepNormalized
            .components(separatedBy: " | ")
            .map { cleanupSegment($0) }
            .filter { !$0.isEmpty }

        let title: String
        let artist: String?
        if parts.count >= 3 {
            artist = parts[0]
            title = parts.dropFirst(2).joined(separator: " - ")
        } else if parts.count == 2 {
            artist = parts[0]
            title = parts[1]
        } else {
            title = cleanupSegment(stem)
            artist = nil
        }

        let queryParts: [String]
        if let artist, !artist.isEmpty, EntityDetailAggregator.isMeaningfulName(artist) {
            queryParts = [title, artist]
        } else {
            queryParts = [title]
        }
        let searchQuery = queryParts.filter { !$0.isEmpty }.joined(separator: " ")
        return CleanedFilenameResult(title: title, artist: artist, searchQuery: searchQuery)
    }

    private static func cleanupSegment(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Pipeline Execution

    public func run(
        items: [PipelineTrackInput],
        providers: [any MusicSourceProvider],
        options: LocalPipelineOptions = LocalPipelineOptions(),
        targetLUFS: Double = LoudnessSettings.defaultTargetLUFS,
        organizeSandboxHandler: (@Sendable () async -> Int)? = nil,
        artworkDataFetcher: (@Sendable (URL) async -> Data?)? = nil,
        onProgress: @escaping @Sendable (LocalPipelineProgress) -> Void = { _ in }
    ) async -> LocalPipelineSummary {
        let startClock = Date()
        let isDryRun = options.isDryRun

        guard !items.isEmpty else {
            return LocalPipelineSummary(
                reports: [],
                scrapedCount: 0,
                lyricsFetchedCount: 0,
                lufsScannedCount: 0,
                lufsAlbumCount: 0,
                genuineLosslessCount: 0,
                fakeLosslessSuspectCount: 0,
                duplicateGroupCount: 0,
                duplicateRemovableCount: 0,
                tagsWrittenCount: 0,
                organizedFolderCount: 0,
                elapsedSeconds: 0,
                isDryRun: isDryRun,
                wasCancelled: Task.isCancelled
            )
        }

        let activeStages = enabledStages(for: options)
        let stageCount = max(1, activeStages.count)
        let totalTracks = items.count

        func overallFraction(stage: LocalPipelineStage, completed: Int, total: Int) -> Double {
            guard let stageIndex = activeStages.firstIndex(of: stage) else { return 0 }
            let stageProgress = total > 0 ? min(1.0, max(0.0, Double(completed) / Double(total))) : 1.0
            return (Double(stageIndex) + stageProgress) / Double(stageCount)
        }

        // Mutable working state per track index (strictly owned by this single async task).
        struct WorkingState {
            let input: PipelineTrackInput
            var effectiveTrack: Track
            var cleanedQuery: String?
            var scrapedMetadata: ScrapedTrackMetadata?
            var matchedProvider: (any MusicSourceProvider)?
            var fetchedLyricLineCount: Int = 0
            var fetchedLyricPayload: LyricPayload?
            var integratedLUFS: Double?
            var albumGainDB: Double?
            var losslessVerdict: PipelineLosslessVerdict = .skipped
            var spectrogramCutoffHz: Double?
            var rawSpectrogramVerdict: LosslessAuthenticityVerdict?
            var isDuplicateCandidate: Bool = false
            var duplicateKeepTitle: String?
            var tagWriteSucceeded: Bool = false
            var notes: [String] = []
        }

        var states: [WorkingState] = items.map { WorkingState(input: $0, effectiveTrack: $0.track) }
        var indexById: [String: Int] = [:]
        for (idx, item) in items.enumerated() {
            if indexById[item.id] == nil {
                indexById[item.id] = idx
            }
        }

        var scrapedCount = 0
        var lyricsFetchedCount = 0
        var lufsScannedCount = 0
        var lufsAlbumCount = 0
        var genuineLosslessCount = 0
        var fakeLosslessSuspectCount = 0
        var duplicateGroupCount = 0
        var duplicateRemovableCount = 0
        var tagsWrittenCount = 0
        var organizedFolderCount = 0
        var wasCancelled = false

        // MARK: Stage 1 - Scrape Metadata & Clean Filenames
        if options.scrapeMetadata && !Task.isCancelled {
            let searchableProviders = providers.filter { $0.capabilities.contains(.search) }
            for idx in states.indices {
                if Task.isCancelled {
                    wasCancelled = true
                    break
                }
                let track = states[idx].input.track
                onProgress(LocalPipelineProgress(
                    stage: .scrapeMetadata,
                    completedTracks: idx,
                    totalTracks: totalTracks,
                    currentTrackTitle: track.title,
                    fraction: overallFraction(stage: .scrapeMetadata, completed: idx, total: totalTracks)
                ))

                let cleaned = cleanTrackForScraping(track, fileURL: states[idx].input.fileURL)
                states[idx].cleanedQuery = cleaned.query
                if cleaned.cleanedTitle != track.title {
                    states[idx].notes.append("文件名清洗：\(track.title) → \(cleaned.cleanedTitle)")
                }
                states[idx].effectiveTrack = cleaned.cleanedTrack

                let match = await scrapeWithProviders(
                    originalTrack: track,
                    cleanedTrack: cleaned.cleanedTrack,
                    query: cleaned.query,
                    providers: searchableProviders
                )

                if let match {
                    states[idx].scrapedMetadata = match.metadata
                    states[idx].matchedProvider = match.provider
                    states[idx].effectiveTrack = Track(
                        id: track.id,
                        sourceId: track.sourceId,
                        sourceKind: track.sourceKind,
                        platformCode: track.platformCode,
                        title: match.metadata.matchedTitle,
                        artist: match.metadata.matchedArtist,
                        album: match.metadata.matchedAlbum ?? track.album,
                        artworkURL: match.metadata.artworkURL ?? track.artworkURL,
                        duration: track.duration ?? match.metadata.matchedRemoteTrack.duration,
                        rawPayload: track.rawPayload
                    )
                    states[idx].notes.append("刮削命中（\(Int(match.metadata.confidenceScore))分）：\(match.metadata.matchedTitle) - \(match.metadata.matchedArtist)")
                    scrapedCount += 1
                }
            }
            if !wasCancelled {
                onProgress(LocalPipelineProgress(
                    stage: .scrapeMetadata,
                    completedTracks: totalTracks,
                    totalTracks: totalTracks,
                    currentTrackTitle: "",
                    fraction: overallFraction(stage: .scrapeMetadata, completed: totalTracks, total: totalTracks)
                ))
            }
        }

        // MARK: Stage 2 - Fetch Missing Lyrics (AMLL TTML / Matched Source / Cross-Source + LRCLIB)
        if options.fetchLyrics && !wasCancelled && !Task.isCancelled {
            var lyricProviders: [any MusicSourceProvider] = providers
            if let lrclibProvider, !lyricProviders.contains(where: { $0.sourceId == lrclibProvider.sourceId }) {
                lyricProviders.append(lrclibProvider)
            }

            for idx in states.indices {
                if Task.isCancelled {
                    wasCancelled = true
                    break
                }
                let originalTrack = states[idx].input.track
                let effectiveTrack = states[idx].effectiveTrack
                onProgress(LocalPipelineProgress(
                    stage: .fetchLyrics,
                    completedTracks: idx,
                    totalTracks: totalTracks,
                    currentTrackTitle: effectiveTrack.title,
                    fraction: overallFraction(stage: .fetchLyrics, completed: idx, total: totalTracks)
                ))

                if let existingDoc = lyricCacheStore?.loadDocument(for: originalTrack), !existingDoc.lines.isEmpty {
                    states[idx].fetchedLyricLineCount = existingDoc.lines.count
                    states[idx].fetchedLyricPayload = lyricCacheStore?.loadPayload(for: originalTrack)
                    states[idx].notes.append("已有缓存歌词（\(existingDoc.lines.count) 行）")
                    continue
                }

                var fetchedPayload: LyricPayload?
                var sourceTag: String = ""

                // 1) Try AMLL word-timed TTML using matched remote track ID if available.
                if let amllProvider, let remote = states[idx].scrapedMetadata?.matchedRemoteTrack,
                   let ttml = await amllProvider.fetchLyric(for: remote) {
                    fetchedPayload = ttml
                    sourceTag = "AMLL TTML"
                }

                // 2) Try the matched catalog provider from Stage 1 directly.
                if fetchedPayload == nil,
                   let scraped = states[idx].scrapedMetadata,
                   let matchedProvider = states[idx].matchedProvider,
                   matchedProvider.capabilities.contains(.lyric),
                   let payload = try? await matchedProvider.fetchLyric(track: scraped.matchedRemoteTrack),
                   !payload.rawLyric.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    fetchedPayload = payload
                    sourceTag = matchedProvider.displayName
                }

                // 3) Fallback to cross-source lyric rescue (includes LRCLIB when enabled).
                if fetchedPayload == nil && !Task.isCancelled && !lyricProviders.isEmpty {
                    if let rescue = await LyricMatcher.findBestCrossSourceLyric(
                        for: effectiveTrack,
                        providers: lyricProviders,
                        currentBestScore: 0,
                        maxProviders: max(4, lyricProviders.count),
                        minimumTrackScore: 45.0
                    ) {
                        fetchedPayload = rescue.payload
                        sourceTag = rescue.sourceId
                    }
                }

                if let payload = fetchedPayload {
                    let doc = LRCParser.parse(lyric: payload.rawLyric, translation: payload.translation)
                    let lineCount = doc.lines.count
                    if lineCount > 0 {
                        lyricCacheStore?.save(payload: payload, for: originalTrack)
                        states[idx].fetchedLyricLineCount = lineCount
                        states[idx].fetchedLyricPayload = payload
                        states[idx].notes.append("已补齐歌词（\(lineCount) 行 · \(sourceTag)）")
                        lyricsFetchedCount += 1
                    }
                }
            }
            if !wasCancelled {
                onProgress(LocalPipelineProgress(
                    stage: .fetchLyrics,
                    completedTracks: totalTracks,
                    totalTracks: totalTracks,
                    currentTrackTitle: "",
                    fraction: overallFraction(stage: .fetchLyrics, completed: totalTracks, total: totalTracks)
                ))
            }
        }

        // MARK: Stage 3 - Batch Per-Track & Per-Album LUFS Scan (Reusing BatchLoudnessScanner)
        if options.scanLoudness && !wasCancelled && !Task.isCancelled {
            let scanner = BatchLoudnessScanner(analyzer: loudnessAnalyzer)
            let batchItems: [BatchLoudnessInputItem] = states.map { state in
                BatchLoudnessInputItem(
                    id: state.input.id,
                    title: state.effectiveTrack.title,
                    artist: state.effectiveTrack.artist,
                    albumName: state.effectiveTrack.album,
                    fileURL: state.input.fileURL
                )
            }
            let inputById: [String: PipelineTrackInput] = Dictionary(
                uniqueKeysWithValues: items.map { ($0.id, $0) }
            )
            let analyzerRef = loudnessAnalyzer
            let stageIdx = activeStages.firstIndex(of: .scanLoudness) ?? 0
            let totalStages = stageCount

            let lufsResult = await scanner.scan(
                items: batchItems,
                forceRescan: false,
                measureItem: { item, shouldForce in
                    if Task.isCancelled {
                        scanner.cancel()
                        throw CancellationError()
                    }
                    guard let input = inputById[item.id] else { return nil }
                    return try await input.withAccessibleURL { url in
                        try await analyzerRef.analyzeAndCache(
                            fileURL: url,
                            cacheKey: item.id,
                            forceRescan: shouldForce
                        )
                    }
                },
                onProgress: { snapshot in
                    let stageFrac = snapshot.fractionCompleted
                    let overall = (Double(stageIdx) + stageFrac) / Double(totalStages)
                    onProgress(LocalPipelineProgress(
                        stage: .scanLoudness,
                        completedTracks: snapshot.completedCount,
                        totalTracks: snapshot.totalCount,
                        currentTrackTitle: snapshot.currentTitle,
                        fraction: overall
                    ))
                }
            )

            if lufsResult.isCancelled || Task.isCancelled {
                wasCancelled = true
            }

            lufsAlbumCount = lufsResult.albumResults.count
            for album in lufsResult.albumResults {
                let gainDB = album.albumGainDB(targetLUFS: targetLUFS, preventClipping: true)
                for tr in album.tracks {
                    guard let idx = indexById[tr.id] else { continue }
                    states[idx].integratedLUFS = tr.measurement.integratedLUFS
                    states[idx].albumGainDB = gainDB
                    states[idx].notes.append(
                        String(format: "响度 %.1f LUFS · 专辑增益 %+.1f dB", tr.measurement.integratedLUFS, gainDB)
                    )
                    lufsScannedCount += 1
                }
            }
        }

        // MARK: Stage 4 - Lossless Spectrogram Verification (Reusing AudioSpectrogramAnalyzer)
        if options.verifyLosslessSpectrum && !wasCancelled && !Task.isCancelled {
            for idx in states.indices {
                if Task.isCancelled {
                    wasCancelled = true
                    break
                }
                let input = states[idx].input
                onProgress(LocalPipelineProgress(
                    stage: .verifyLosslessSpectrum,
                    completedTracks: idx,
                    totalTracks: totalTracks,
                    currentTrackTitle: states[idx].effectiveTrack.title,
                    fraction: overallFraction(stage: .verifyLosslessSpectrum, completed: idx, total: totalTracks)
                ))

                let hintedExt = input.fileExtensionHint?.lowercased() ?? ""
                if !hintedExt.isEmpty && Self.knownLossyExtensions.contains(hintedExt) {
                    states[idx].losslessVerdict = .lossy
                    continue
                }

                let analysisOutcome: (ext: String, result: AudioSpectrogramResult?)? = try? await input.withAccessibleURL { url in
                    let ext = url.pathExtension.lowercased()
                    if Self.knownLossyExtensions.contains(ext) {
                        return (ext, nil)
                    }
                    guard Self.losslessCandidateExtensions.contains(ext) else {
                        return (ext, nil)
                    }
                    let res = try await Task.detached(priority: .utility) {
                        try AudioSpectrogramAnalyzer.analyze(fileURL: url)
                    }.value
                    return (ext, res)
                }

                guard let outcome = analysisOutcome else {
                    states[idx].losslessVerdict = .skipped
                    continue
                }

                if Self.knownLossyExtensions.contains(outcome.ext) {
                    states[idx].losslessVerdict = .lossy
                } else if let spec = outcome.result {
                    states[idx].spectrogramCutoffHz = spec.estimatedCutoffHz
                    states[idx].rawSpectrogramVerdict = spec.verdict
                    let mapped = Self.mapSpectrogramVerdict(spec.verdict)
                    states[idx].losslessVerdict = mapped
                    switch mapped {
                    case .genuine:
                        genuineLosslessCount += 1
                        states[idx].notes.append(
                            String(format: "真无损验证通过（截止 %.1f kHz）", spec.estimatedCutoffHz / 1000.0)
                        )
                    case .suspectedFake:
                        fakeLosslessSuspectCount += 1
                        states[idx].notes.append(
                            String(format: "疑似假无损（高频在 %.1f kHz 截断）", spec.estimatedCutoffHz / 1000.0)
                        )
                    case .lossy:
                        states[idx].notes.append("容器内为有损编码（\(outcome.ext.uppercased())）")
                    case .skipped:
                        states[idx].notes.append("频谱证据不足，跳过无损判定")
                    }
                } else {
                    states[idx].losslessVerdict = .skipped
                }
            }
            if !wasCancelled {
                onProgress(LocalPipelineProgress(
                    stage: .verifyLosslessSpectrum,
                    completedTracks: totalTracks,
                    totalTracks: totalTracks,
                    currentTrackTitle: "",
                    fraction: overallFraction(stage: .verifyLosslessSpectrum, completed: totalTracks, total: totalTracks)
                ))
            }
        }

        // MARK: Stage 5 - Fuzzy Duplicate Detection (Reusing LibraryDeduplicator, Non-Destructive)
        if options.detectDuplicates && !wasCancelled && !Task.isCancelled {
            onProgress(LocalPipelineProgress(
                stage: .detectDuplicates,
                completedTracks: 0,
                totalTracks: totalTracks,
                currentTrackTitle: "正在聚类分析重复曲目…",
                fraction: overallFraction(stage: .detectDuplicates, completed: 0, total: totalTracks)
            ))

            var audioInfoByKey: [String: AudioTechnicalInfo] = [:]
            var effectiveTracks: [Track] = []
            effectiveTracks.reserveCapacity(states.count)

            for state in states {
                effectiveTracks.append(state.effectiveTrack)
                if let ext = state.input.fileExtensionHint, !ext.isEmpty {
                    let sr: Double? = state.spectrogramCutoffHz.map { $0 > 22_000 ? 96_000 : 44_100 }
                    audioInfoByKey[state.input.id] = AudioTechnicalInfo(
                        codec: ext.uppercased(),
                        sampleRateHz: sr,
                        fileExtension: ext
                    )
                }
            }

            let clusters = LibraryDeduplicator.findDuplicateClusters(
                tracks: effectiveTracks,
                audioInfoByTrackKey: audioInfoByKey
            )
            duplicateGroupCount = clusters.count

            for cluster in clusters {
                let keepCandidate = cluster.candidates.first(where: { $0.id == cluster.recommendedKeepId })
                    ?? cluster.candidates.first
                let keepTitle = keepCandidate?.track.title ?? cluster.canonicalTitle
                let keepQualityLabel = keepCandidate?.qualityTier.displayName ?? "高音质"

                for candidate in cluster.candidates where candidate.id != cluster.recommendedKeepId {
                    guard let idx = indexById[candidate.id] else { continue }
                    states[idx].isDuplicateCandidate = true
                    states[idx].duplicateKeepTitle = keepTitle
                    states[idx].notes.append("重复低码率候选（建议保留：\(keepTitle) · \(keepQualityLabel)）")
                    duplicateRemovableCount += 1
                }
            }

            onProgress(LocalPipelineProgress(
                stage: .detectDuplicates,
                completedTracks: totalTracks,
                totalTracks: totalTracks,
                currentTrackTitle: "",
                fraction: overallFraction(stage: .detectDuplicates, completed: totalTracks, total: totalTracks)
            ))
        }

        // MARK: Stage 6 - Opt-In Atomic Tag Writeback & Sandbox Folder Organization
        if !isDryRun && !wasCancelled && !Task.isCancelled {
            if options.writeAudioTags {
                for idx in states.indices {
                    if Task.isCancelled {
                        wasCancelled = true
                        break
                    }
                    let state = states[idx]
                    onProgress(LocalPipelineProgress(
                        stage: .tagWriteAndOrganize,
                        completedTracks: idx,
                        totalTracks: totalTracks,
                        currentTrackTitle: state.effectiveTrack.title,
                        fraction: overallFraction(stage: .tagWriteAndOrganize, completed: idx, total: totalTracks)
                    ))

                    let scraped = state.scrapedMetadata
                    let lyrics = state.fetchedLyricPayload?.rawLyric
                    guard scraped != nil || lyrics != nil else { continue }

                    var artworkData: Data?
                    if let artURL = scraped?.artworkURL {
                        if let artworkDataFetcher {
                            artworkData = await artworkDataFetcher(artURL)
                        } else if !AppExperienceModesStore.isOffline, let (raw, resp) = try? await URLSession.shared.data(from: artURL),
                                  (resp as? HTTPURLResponse)?.statusCode == 200 {
                            artworkData = raw
                        }
                    }

                    let tagMetadata = AudioTagMetadata(
                        title: scraped?.matchedTitle ?? state.effectiveTrack.title,
                        artist: scraped?.matchedArtist ?? state.effectiveTrack.artist,
                        album: scraped?.matchedAlbum ?? state.effectiveTrack.album,
                        lyrics: lyrics,
                        artworkJPEGData: artworkData
                    )

                    do {
                        let written: Bool? = try await state.input.withAccessibleURL { url in
                            guard AudioTagWriter.supportedExtensions().contains(url.pathExtension.lowercased()) else {
                                return false
                            }
                            try await Task.detached(priority: .utility) {
                                try await AudioTagWriter.write(metadata: tagMetadata, to: url)
                            }.value
                            return true
                        }
                        if written == true {
                            states[idx].tagWriteSucceeded = true
                            states[idx].notes.append("已原子回写音频文件标签")
                            tagsWrittenCount += 1
                        }
                    } catch {
                        states[idx].tagWriteSucceeded = false
                        states[idx].notes.append("标签回写失败：\(error.localizedDescription)")
                    }
                }
            }

            if options.organizeSandboxFolders && !wasCancelled && !Task.isCancelled,
               let organizeSandboxHandler {
                organizedFolderCount = await organizeSandboxHandler()
            }

            if !wasCancelled {
                onProgress(LocalPipelineProgress(
                    stage: .tagWriteAndOrganize,
                    completedTracks: totalTracks,
                    totalTracks: totalTracks,
                    currentTrackTitle: "",
                    fraction: 1.0
                ))
            }
        }

        let reports = states.map { state in
            LocalPipelineTrackReport(
                track: state.input.track,
                cleanedQuery: state.cleanedQuery,
                scrapedMetadata: state.scrapedMetadata,
                fetchedLyricLineCount: state.fetchedLyricLineCount,
                fetchedLyricPayload: state.fetchedLyricPayload,
                integratedLUFS: state.integratedLUFS,
                albumGainDB: state.albumGainDB,
                losslessVerdict: state.losslessVerdict,
                spectrogramCutoffHz: state.spectrogramCutoffHz,
                rawSpectrogramVerdict: state.rawSpectrogramVerdict,
                isDuplicateCandidate: state.isDuplicateCandidate,
                duplicateKeepTitle: state.duplicateKeepTitle,
                tagWriteSucceeded: state.tagWriteSucceeded,
                notes: state.notes
            )
        }

        let elapsed = max(0, Date().timeIntervalSince(startClock))
        return LocalPipelineSummary(
            reports: reports,
            scrapedCount: scrapedCount,
            lyricsFetchedCount: lyricsFetchedCount,
            lufsScannedCount: lufsScannedCount,
            lufsAlbumCount: lufsAlbumCount,
            genuineLosslessCount: genuineLosslessCount,
            fakeLosslessSuspectCount: fakeLosslessSuspectCount,
            duplicateGroupCount: duplicateGroupCount,
            duplicateRemovableCount: duplicateRemovableCount,
            tagsWrittenCount: tagsWrittenCount,
            organizedFolderCount: organizedFolderCount,
            elapsedSeconds: elapsed,
            isDryRun: isDryRun,
            wasCancelled: wasCancelled || Task.isCancelled
        )
    }

    // MARK: - Private Helpers

    private func enabledStages(for options: LocalPipelineOptions) -> [LocalPipelineStage] {
        var stages: [LocalPipelineStage] = []
        if options.scrapeMetadata { stages.append(.scrapeMetadata) }
        if options.fetchLyrics { stages.append(.fetchLyrics) }
        if options.scanLoudness { stages.append(.scanLoudness) }
        if options.verifyLosslessSpectrum { stages.append(.verifyLosslessSpectrum) }
        if options.detectDuplicates { stages.append(.detectDuplicates) }
        if !options.isDryRun { stages.append(.tagWriteAndOrganize) }
        return stages
    }

    private func cleanTrackForScraping(
        _ track: Track,
        fileURL: URL?
    ) -> (cleanedTrack: Track, cleanedTitle: String, query: String) {
        let rawSource: String
        if let fileURL {
            rawSource = fileURL.lastPathComponent
        } else {
            rawSource = FilenameMetadataParser.sourceFilename(for: track)
        }
        let parsedFromSource = Self.cleanNoisyFilename(rawSource)
        let parsedFromTitle = Self.cleanNoisyFilename(track.title)

        let titleLooksNoisy = parsedFromTitle.title != track.title
            || !EntityDetailAggregator.isMeaningfulName(track.artist)
        let resolvedTitle = !parsedFromTitle.title.isEmpty
            ? parsedFromTitle.title
            : (!parsedFromSource.title.isEmpty ? parsedFromSource.title : track.title)

        let resolvedArtist: String
        if EntityDetailAggregator.isMeaningfulName(track.artist) {
            resolvedArtist = track.artist
        } else if let a = parsedFromTitle.artist, EntityDetailAggregator.isMeaningfulName(a) {
            resolvedArtist = a
        } else if let a = parsedFromSource.artist, EntityDetailAggregator.isMeaningfulName(a) {
            resolvedArtist = a
        } else {
            resolvedArtist = track.artist
        }

        let effectiveTitle = titleLooksNoisy ? resolvedTitle : track.title
        let cleanedTrack = Track(
            id: track.id,
            sourceId: track.sourceId,
            sourceKind: track.sourceKind,
            platformCode: track.platformCode,
            title: effectiveTitle,
            artist: resolvedArtist,
            album: track.album,
            artworkURL: track.artworkURL,
            duration: track.duration,
            rawPayload: track.rawPayload
        )

        let query: String
        if EntityDetailAggregator.isMeaningfulName(resolvedArtist) {
            query = "\(effectiveTitle) \(EntityDetailAggregator.primaryArtistName(from: resolvedArtist))"
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            query = effectiveTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (cleanedTrack, effectiveTitle, query)
    }

    private func scrapeWithProviders(
        originalTrack: Track,
        cleanedTrack: Track,
        query: String,
        providers: [any MusicSourceProvider]
    ) async -> (metadata: ScrapedTrackMetadata, provider: (any MusicSourceProvider)?)? {
        guard !query.isEmpty else { return nil }

        if providers.isEmpty {
            guard fallbackToOfficialScraperWhenProvidersEmpty else { return nil }
            if let hit = await metadataScraper.scrapeMetadata(for: cleanedTrack) {
                let rebound = ScrapedTrackMetadata(
                    localTrack: originalTrack,
                    matchedTitle: hit.matchedTitle,
                    matchedArtist: hit.matchedArtist,
                    matchedAlbum: hit.matchedAlbum,
                    artworkURL: hit.artworkURL,
                    matchedPlatform: hit.matchedPlatform,
                    matchedRemoteTrack: hit.matchedRemoteTrack,
                    confidenceScore: hit.confidenceScore
                )
                return (rebound, nil)
            }
            return nil
        }

        struct CandidateHit: Sendable {
            let providerIndex: Int
            let track: Track
            let score: Double
        }

        let bestHit: CandidateHit? = await withTaskGroup(of: [CandidateHit].self, returning: CandidateHit?.self) { group in
            for (pIdx, provider) in providers.enumerated() {
                group.addTask {
                    guard !Task.isCancelled else { return [] }
                    guard let page = try? await provider.search(query: query, page: 1, type: .music) else {
                        return []
                    }
                    return page.tracks.prefix(6).map { candidate in
                        var score = LyricMatcher.scoreCandidateTrack(target: cleanedTrack, candidate: candidate)
                        if candidate.artworkURL != nil { score += 10 }
                        if let alb = candidate.album, EntityDetailAggregator.isMeaningfulName(alb) { score += 5 }
                        return CandidateHit(providerIndex: pIdx, track: candidate, score: score)
                    }
                }
            }
            var best: CandidateHit?
            for await batch in group {
                for hit in batch {
                    if let current = best {
                        if hit.score > current.score { best = hit }
                    } else {
                        best = hit
                    }
                }
            }
            return best
        }

        guard let bestHit, bestHit.score >= 45 else { return nil }
        let matchedProvider = providers[bestHit.providerIndex]
        let platform = bestHit.track.platformCode ?? .custom(matchedProvider.sourceId)
        let metadata = ScrapedTrackMetadata(
            localTrack: originalTrack,
            matchedTitle: bestHit.track.title,
            matchedArtist: bestHit.track.artist,
            matchedAlbum: bestHit.track.album,
            artworkURL: bestHit.track.artworkURL,
            matchedPlatform: platform,
            matchedRemoteTrack: bestHit.track,
            confidenceScore: min(100, max(0, bestHit.score))
        )
        return (metadata, matchedProvider)
    }

    private static func mapSpectrogramVerdict(_ verdict: LosslessAuthenticityVerdict) -> PipelineLosslessVerdict {
        switch verdict {
        case .hiResAuthentic, .cdLosslessAuthentic:
            return .genuine
        case .suspected320kTranscode, .suspectedLowBitrateTranscode:
            return .suspectedFake
        case .lossySource:
            return .lossy
        case .inconclusive:
            return .skipped
        }
    }
}
