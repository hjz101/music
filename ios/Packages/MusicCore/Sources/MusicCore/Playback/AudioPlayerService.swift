import Foundation
import Observation

public enum PlayMode: String, Codable, CaseIterable, Sendable {
    case sequential
    case loopAll
    case loopOne
    case shuffle

    public var displayName: String {
        switch self {
        case .sequential: return "顺序播放"
        case .loopAll: return "列表循环"
        case .loopOne: return "单曲循环"
        case .shuffle: return "随机播放"
        }
    }

    public var systemImage: String {
        switch self {
        case .sequential: return "text.line.first.and.arrowtriangle.forward"
        case .loopAll: return "repeat"
        case .loopOne: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }
}

public enum PlaybackStatus: Equatable, Sendable {
    case idle
    case loading
    case playing
    case paused
    case failed(String)
}

public enum SleepTimerMode: Equatable, Sendable {
    case off
    case countdown(TimeInterval)
    case endOfTrack

    public var isActive: Bool {
        if case .off = self { return false }
        return true
    }
}

public struct ABLoopRange: Equatable, Sendable {
    public let start: TimeInterval
    public let end: TimeInterval?

    public init(start: TimeInterval, end: TimeInterval? = nil) {
        self.start = max(0, start)
        self.end = end
    }

    public var isComplete: Bool {
        if let end { return end > start }
        return false
    }
}

public struct PlaybackSnapshot: Codable, Equatable, Sendable {
    public let queue: [Track]
    public let currentIndex: Int?
    public let playMode: PlayMode
    public let positionSeconds: TimeInterval
    public let preferredQuality: AudioQuality

    public init(
        queue: [Track],
        currentIndex: Int?,
        playMode: PlayMode,
        positionSeconds: TimeInterval,
        preferredQuality: AudioQuality
    ) {
        self.queue = queue
        self.currentIndex = currentIndex
        self.playMode = playMode
        self.positionSeconds = positionSeconds
        self.preferredQuality = preferredQuality
    }
}

@Observable
@MainActor
public final class AudioPlayerService {
    public private(set) var queue: [Track] = []
    public private(set) var queueEntryIds: [UUID] = []
    public private(set) var currentIndex: Int?
    public private(set) var status: PlaybackStatus = .idle
    public private(set) var currentTime: TimeInterval = 0
    public private(set) var duration: TimeInterval = 0
    public var playMode: PlayMode = .loopAll {
        didSet {
            if playMode != oldValue {
                invalidatePreload()
            }
            persistSnapshot()
        }
    }
    public var preferredQuality: AudioQuality = .flac {
        didSet {
            if preferredQuality != oldValue {
                invalidatePreload()
            }
            persistSnapshot()
        }
    }
    public var nextTrackPreloadEnabled: Bool = true {
        didSet {
            if !nextTrackPreloadEnabled {
                invalidatePreload()
            }
        }
    }
    public var equalizerSettings: EqualizerSettings = EqualizerSettings() {
        didSet {
            if !equalizerSettings.isEnabled || !equalizerSettings.silenceSkipEnabled {
                silenceDetectedSince = nil
            }
            if !equalizerSettings.silenceSkipEnabled {
                activeSilenceTrimTask?.cancel()
                activeSilenceTrimTask = nil
                activeSilenceTrimResult = nil
            }
            applyShowEqualizer()
            backend.setPitchShift(equalizerSettings.pitchShift)
        }
    }
    public var spectrumVisualizerEnabled: Bool = true {
        didSet { backend.setSpectrumEnabled(spectrumVisualizerEnabled) }
    }
    public var routePolicy: AudioRoutePolicy = AudioRoutePolicy() {
        didSet { backend.setRoutePolicy(routePolicy) }
    }
    public var playbackRate: Float = 1.0 {
        didSet {
            let clamped = min(2.0, max(0.5, playbackRate.isFinite ? playbackRate : 1.0))
            if playbackRate != clamped {
                playbackRate = clamped
            }
            applyEffectivePlaybackRate()
        }
    }
    public var temporaryPlaybackRateOverride: Float? = nil {
        didSet {
            if let v = temporaryPlaybackRateOverride {
                let clamped = min(2.0, max(0.5, v.isFinite ? v : 1.0))
                if temporaryPlaybackRateOverride != clamped {
                    temporaryPlaybackRateOverride = clamped
                }
            }
            applyEffectivePlaybackRate()
        }
    }
    public var effectivePlaybackRate: Float {
        if let temp = temporaryPlaybackRateOverride {
            return temp
        }
        if let smartRate = activeSmartSpeedRateOverride {
            return smartRate
        }
        return basePlaybackRate
    }

    private var basePlaybackRate: Float {
        if let profile = activeShowProfile, profile.hasExplicitPlaybackRate == true || abs(profile.playbackRate - 1.0) >= 0.01 {
            return Float(ShowPlaybackProfile.clampRate(profile.playbackRate))
        }
        if let track = currentTrack, let custom = longAudioBookmarkStore?.customPlaybackRate(for: track) {
            return custom
        }
        return playbackRate
    }
    public var crossfadeDuration: TimeInterval = 0 {
        didSet {
            let clamped = min(8.0, max(0.0, crossfadeDuration.isFinite ? crossfadeDuration : 0))
            if crossfadeDuration != clamped {
                crossfadeDuration = clamped
                return
            }
            if clamped == 0 || isFadingOut {
                cancelFadeAndRestoreVolume()
            }
            if clamped > 0 {
                invalidatePreload()
            }
        }
    }
    public var gaplessPlaybackEnabled: Bool = true {
        didSet {
            if !gaplessPlaybackEnabled {
                invalidatePreload()
            }
        }
    }
    public var isGaplessReadyForNext: Bool {
        gaplessPlaybackEnabled && crossfadeDuration <= 0 && preloadedNextTrack != nil
    }
    public var sandboxLocalPreloadLookup: (@MainActor (Track) -> ResolvedMediaSource?)?
    public private(set) var activeQuality: AudioQuality?
    private var resolvedLocalExtension: String?

    /// Local quality tiers are used for ranking. The source file determines the displayed format.
    public func localFileFormat(for track: Track) -> String? {
        guard track.sourceKind == .local else { return nil }
        let name = track.rawPayload?["relativePath"]?.stringValue ?? track.rawPayload?["fileName"]?.stringValue
        let candidates = [lastLoadedTrackKey == trackKey(track) ? resolvedLocalExtension : nil,
                          track.rawPayload?["fileExtension"]?.stringValue, name.map { ($0 as NSString).pathExtension }]
        for case let ext? in candidates {
            let normalized = ext.lowercased()
            if LocalLibraryManager.supportedExtensions.contains(normalized) {
                return normalized == "aif" ? "AIFF" : normalized.uppercased()
            }
        }
        return "原文件"
    }

    public private(set) var qualityVerified: Bool = false
    public private(set) var qualityDetail: String?
    public private(set) var activeResolverId: String?
    public private(set) var lyrics: LyricDocument?
    public private(set) var sleepTimerMode: SleepTimerMode = .off
    public private(set) var sleepTimerRemaining: TimeInterval?
    public var sleepTimerFadeOutSeconds: TimeInterval = 15.0 {
        didSet {
            let clamped = min(60.0, max(0.0, sleepTimerFadeOutSeconds.isFinite ? sleepTimerFadeOutSeconds : 0.0))
            if sleepTimerFadeOutSeconds != clamped {
                sleepTimerFadeOutSeconds = clamped
                return
            }
            if clamped == 0 && sleepTimerVolumeFactor < 1.0 {
                sleepTimerVolumeFactor = 1.0
                applyCombinedVolume()
            }
        }
    }
    public var sleepTimerFinishCurrentTrack: Bool = false {
        didSet {
            if sleepTimerFinishCurrentTrack, case .countdown = sleepTimerMode, sleepTimerVolumeFactor < 1.0 {
                sleepTimerVolumeFactor = 1.0
                applyCombinedVolume()
            }
        }
    }
    public var abLoop: ABLoopRange? { abChorusEngine.abState.asABLoopRange }
    public let abChorusEngine = ABRepeatAndChorusEngine()

    public var onNowPlayingPresentationChanged: (@MainActor () -> Void)?
    public var isTrackFavoriteProvider: (@MainActor (Track) -> Bool)?
    public var onToggleTrackFavorite: (@MainActor (Track) -> Void)?
    public var shuffleExcludePredicate: (@MainActor (Track) -> Bool)? {
        didSet { invalidatePreload() }
    }
    public var lyricCacheStore: LyricCacheStore?
    public var longAudioBookmarkStore: LongAudioBookmarkStore?
    public var crossSourceLyricLookup: (@MainActor (Track, Int) async -> LyricDocument?)?
    public var crossSourceTrackLookup: (@MainActor (Track) async -> Track?)?
    public var onAutoQueueNeeded: (@MainActor (Track) -> [Track])?

    public func refreshCurrentTrackPlaybackRate() {
        let previous = activeShowProfile
        activeShowProfile = currentTrack.map { showProfiles.profile(for: $0) }
        activeSmartSpeedRateOverride = nil
        if previous?.vocalBoostEnabled != activeShowProfile?.vocalBoostEnabled { applyShowEqualizer() }
        if previous?.smartSpeedEnabled != activeShowProfile?.smartSpeedEnabled || previous?.showKey != activeShowProfile?.showKey {
            refreshSmartSpeedAnalysis()
        } else if let analysis = activeSmartSpeedAnalysis {
            activeSmartSpeedRateOverride = Float(analysis.effectiveRate(at: currentTime, baseRate: Double(basePlaybackRate)))
        }
        applyEffectivePlaybackRate()
    }

    private func applyShowEqualizer() {
        var settings = equalizerSettings
        if activeShowProfile?.vocalBoostEnabled == true {
            settings.isEnabled = true
            settings.vocalBoostEnabled = true
        }
        backend.applyEqualizer(settings)
    }

    public func refreshSmartSpeedAnalysis() {
        activeSmartSpeedTask?.cancel()
        activeSmartSpeedTask = nil
        activeSmartSpeedAnalysis = nil
        smartSpeedError = nil
        if activeSmartSpeedRateOverride != nil {
            activeSmartSpeedRateOverride = nil
            applyEffectivePlaybackRate()
        }
        guard activeShowProfile?.smartSpeedEnabled == true else { return }
        guard let url = loadedSource?.url, url.isFileURL else {
            smartSpeedError = "智能加速需要本地、已下载或完整缓存的单集。"
            return
        }
        let generation = trackLoadGeneration
        activeSmartSpeedTask = Task { [weak self] in
            do {
                let result = try await SmartSpeedAnalyzer.analyzeAsync(fileURL: url)
                guard let self, !Task.isCancelled, self.trackLoadGeneration == generation else { return }
                self.activeSmartSpeedTask = nil
                self.activeSmartSpeedAnalysis = result
                self.activeSmartSpeedRateOverride = Float(result.effectiveRate(at: self.currentTime, baseRate: Double(self.basePlaybackRate)))
                self.applyEffectivePlaybackRate()
            } catch {
                guard let self, !Task.isCancelled, self.trackLoadGeneration == generation else { return }
                self.activeSmartSpeedTask = nil
                self.smartSpeedError = "静音分析失败：\(error.localizedDescription)"
            }
        }
    }

    private func applyEffectivePlaybackRate() {
        backend.setPlaybackRate(effectivePlaybackRate)
        syncNowPlaying()
    }

    public func currentSpectrumBands(count: Int = 24) -> [Float] {
        guard status == .playing, spectrumVisualizerEnabled else {
            return Array(repeating: 0, count: count)
        }
        let bands = backend.readSpectrumBands()
        if bands.count == count {
            return bands
        }
        return Array(repeating: 0, count: count)
    }

    public func currentVisualizerSnapshot() -> AudioVisualizerSnapshot {
        guard status == .playing, spectrumVisualizerEnabled else {
            return .silent()
        }
        return backend.readVisualizerSnapshot()
    }

    /// Updates metadata (title, artist, album, artwork) for matching tracks in the active queue without interrupting playback.
    public func updateTrackMetadata(_ updated: Track) {
        let key = trackKey(updated)
        var didChange = false
        var affectedCurrent = false
        for idx in queue.indices where trackKey(queue[idx]) == key {
            queue[idx] = updated
            didChange = true
            if idx == currentIndex {
                affectedCurrent = true
            }
        }
        guard didChange else { return }
        if affectedCurrent {
            syncNowPlaying()
        }
        persistSnapshot()
    }

    /// Replaces matching queue items `(oldTrack.sourceId, oldTrack.id)` with a migrated `newTrack`,
    /// deduplicating queue collisions and reloading the active track when currently playing/loading/failed.
    public func replaceTrack(_ oldTrack: Track, with newTrack: Track) {
        let oldKey = trackKey(oldTrack)
        let newKey = trackKey(newTrack)
        guard oldKey != newKey else {
            updateTrackMetadata(newTrack)
            return
        }
        guard queue.contains(where: { trackKey($0) == oldKey }) else { return }

        let oldCurrentIndex = currentIndex
        var affectedCurrent = false
        var newQueue: [Track] = []
        var newEntryIds: [UUID] = []
        var seenIndexByKey: [String: Int] = [:]
        var mappedCurrentIndex: Int?

        for idx in queue.indices {
            let isOld = trackKey(queue[idx]) == oldKey
            let candidate = isOld ? newTrack : queue[idx]
            let key = trackKey(candidate)
            let entryId = queueEntryIds.indices.contains(idx) ? queueEntryIds[idx] : UUID()

            if isOld && idx == oldCurrentIndex {
                affectedCurrent = true
            }

            if let existingIdx = seenIndexByKey[key] {
                if idx == oldCurrentIndex {
                    mappedCurrentIndex = existingIdx
                }
            } else {
                let targetIdx = newQueue.count
                seenIndexByKey[key] = targetIdx
                newQueue.append(candidate)
                newEntryIds.append(entryId)
                if idx == oldCurrentIndex {
                    mappedCurrentIndex = targetIdx
                }
            }
        }

        queue = newQueue
        queueEntryIds = newEntryIds
        currentIndex = mappedCurrentIndex
        invalidatePreload()

        if affectedCurrent, let idx = currentIndex, queue.indices.contains(idx) {
            let previousStatus = status
            flushPendingListenSeconds()
            activeLoadTask?.cancel()
            activeLyricTask?.cancel()
            activeReplayGainTask?.cancel()
            backend.setTrackReplayGainDB(0)
            silenceDetectedSince = nil
            trackLoadGeneration &+= 1
            playbackGeneration &+= 1
            lastLoadedTrackKey = nil

            switch previousStatus {
            case .playing, .loading:
                loadAndPlay(index: idx, seekTo: 0)
            case .failed:
                backend.pause()
                status = .paused
                currentTime = 0
                duration = newTrack.duration ?? 0
                syncNowPlaying()
                persistSnapshot()
            case .paused, .idle:
                duration = newTrack.duration ?? 0
                syncNowPlaying()
                persistSnapshot()
            }
        } else {
            persistSnapshot()
        }
    }

    public func refreshFavoriteCommandState() {
        if let track = currentTrack, status != .loading {
            backend.setLikeCommandState(isEnabled: true, isActive: isTrackFavoriteProvider?(track) ?? false)
        } else {
            backend.setLikeCommandState(isEnabled: false, isActive: false)
        }
    }

    public var currentTrack: Track? {
        guard let idx = currentIndex, queue.indices.contains(idx) else { return nil }
        return queue[idx]
    }

    public var preferExternalResolvers: Bool {
        get { playbackResolver.preferExternalResolvers }
        set {
            if playbackResolver.preferExternalResolvers != newValue {
                playbackResolver.preferExternalResolvers = newValue
                invalidatePreload()
            }
        }
    }

    public var preferredResolverId: String? = nil {
        didSet {
            if oldValue != preferredResolverId {
                invalidatePreload()
            }
        }
    }

    public var allowMixWithOtherApps: Bool = false {
        didSet {
            backend.setMixWithOtherApps(allowMixWithOtherApps)
        }
    }

    public var cacheWhilePlayingEnabled: Bool = true {
        didSet {
            backend.setCacheWhilePlayingEnabled(cacheWhilePlayingEnabled)
        }
    }

    private var lastTimeAnchorDate: Date = Date()

    /// High-resolution playback clock for lyrics & karaoke: compensates for audio output latency
    /// (e.g. Bluetooth A2DP) and interpolates smoothly between 50ms AVPlayer ticks while playing.
    public func lyricPlaybackTime(at now: Date = Date()) -> TimeInterval {
        let latency = backend.currentOutputLatency()
        if status == .playing {
            let elapsed = max(0, min(0.12, now.timeIntervalSince(lastTimeAnchorDate)))
            let extrapolated = currentTime + elapsed * Double(effectivePlaybackRate)
            return max(0, extrapolated - latency)
        }
        return max(0, currentTime - latency)
    }

    private let backend: any AudioPlayerBackend
    private var playbackResolver: PlaybackResolver
    private let originProviderLookup: @MainActor (String) -> (any MusicSourceProvider)?
    private let resolversProvider: @MainActor () -> [any MediaURLResolver]
    private let localMediaLookup: (@MainActor (Track, AudioQuality) throws -> ResolvedMediaSource?)?
    private let localTrackLookup: (@MainActor (Track) async throws -> ResolvedMediaSource)?
    private let cachedMediaLookup: (@MainActor (Track, AudioQuality) -> ResolvedMediaSource?)?
    private let localLyricsLookup: (@MainActor (Track, URL?) async -> LyricDocument?)?
    private let customLyricsLookup: (@MainActor (Track) -> LyricDocument?)?
    private let cacheKeyProvider: (@MainActor (Track, AudioQuality) -> String)?
    private let effectiveQualityProvider: (@MainActor (AudioQuality) -> AudioQuality)?
    private let onSnapshotChanged: (@MainActor (PlaybackSnapshot) -> Void)?
    private let onTrackStarted: (@MainActor (Track) -> Void)?
    private let onListenSecondsAccumulated: (@MainActor (Track, TimeInterval) -> Void)?

    private struct PreloadedNextTrack {
        let trackKey: String
        let requestedQuality: AudioQuality
        let preferExternalResolvers: Bool
        let source: ResolvedMediaSource
        let cacheKey: String?
        let preloadedAt: Date
    }

    private static let preloadValidityTTL: TimeInterval = 90.0
    private static let preloadLeadSeconds: TimeInterval = 20.0

    private var playbackGeneration: UInt64 = 0
    private var trackLoadGeneration: UInt64 = 0
    private var activeLoadTask: Task<Void, Never>?
    private var activeLyricTask: Task<Void, Never>?
    private var activeReplayGainTask: Task<Void, Never>?
    private var activeSilenceTrimTask: Task<Void, Never>?
    private var activeSilenceTrimResult: SilenceTrimResult?
    private var didTriggerSilenceTrailingAdvance: Bool = false
    private var activeBPMTask: Task<Void, Never>?
    private var activeSmartDJPlan: SmartDJCrossfadePlan?
    private var activeSmartSpeedTask: Task<Void, Never>?
    private let showProfiles: ShowPlaybackProfileStore
    public private(set) var activeSmartSpeedAnalysis: SmartSpeedAnalysis?
    public private(set) var smartSpeedError: String?
    public var isAnalyzingSmartSpeed: Bool { activeSmartSpeedTask != nil }
    private var activeShowProfile: ShowPlaybackProfile?
    private var activeSmartSpeedRateOverride: Float?
    private var didTriggerShowOutroAdvance: Bool = false
    private var activeQualityProbeTask: Task<Void, Never>?
    private var silenceDetectedSince: Date?
    private var lastSilenceCheckTime: TimeInterval?
    private var preloadTask: Task<Void, Never>?
    private var preloadInFlightKey: String?
    private var preloadedNextTrack: PreloadedNextTrack?
    private var pendingShuffleNextIndex: Int?
    private var sleepTimerTask: Task<Void, Never>?
    private var fadeTask: Task<Void, Never>?
    private var isFadingOut: Bool = false
    private var crossfadeVolumeFactor: Float = 1.0
    private var sleepTimerVolumeFactor: Float = 1.0
    /// Relative to the user's system volume, independent of crossfade and sleep fades.
    public private(set) var alarmVolumeFactor: Float = 1

    public func setAlarmVolumeFactor(_ value: Float) {
        alarmVolumeFactor = value.isFinite ? max(0, min(1, value)) : 1
        applyCombinedVolume()
    }

    private var trackCountdownVolumeFactor: Float = 1.0
    private var loadedSource: ResolvedMediaSource?
    public static let offlineMessage = "纯离线模式下只能播放本地、已下载或已完整缓存的音频。"
    public var offlineModeEnabled = false {
        didSet {
            guard oldValue != offlineModeEnabled else { return }
            backend.setOfflineMode(offlineModeEnabled)
            invalidatePreload()
            guard offlineModeEnabled else { return }
            activeLyricTask?.cancel()
            activeQualityProbeTask?.cancel()
            let preparingLocalFile = currentTrack?.sourceKind == .local && localTrackLookup != nil
            if (status == .loading && !preparingLocalFile) || loadedSource?.availableOffline == false {
                pause()
                backend.unload()
                lastLoadedTrackKey = nil
                loadedSource = nil
                if currentTrack != nil {
                    status = .failed(Self.offlineMessage)
                    syncNowPlaying()
                }
            }
        }
    }
    private var lastLoadedTrackKey: String?
    private var lastResolvedAt: Date?
    private var pausedAt: Date?
    private var didAttemptFailoverForCurrentGeneration = false
    private var didAttemptURLRenewalForCurrentGeneration = false
    private var lastNotifiedLyricLineId: Int?
    private var attemptedFallbackQualities: Set<AudioQuality> = []
    private var didApplyAutoResumeForCurrentGeneration = false
    private var pendingInitialSeekTarget: TimeInterval?
    private var pendingInitialSeekSetAt: Date = .distantPast
    private var lastPersistedProgressTime: TimeInterval = -10
    private var lastPresentationNotifyTime: TimeInterval = -20
    private var lastObservedTime: TimeInterval?
    private var pendingListenSeconds: TimeInterval = 0
    private var abLoopAwaitingReset: Bool = false
    private var abLoopSeekInitiatedAt: Date = .distantPast
    private var pausedByHeadphoneDisconnect: Bool = false
    private var suppressSnapshotPersistence = false

    public init(
        backend: any AudioPlayerBackend,
        playbackResolver: PlaybackResolver = PlaybackResolver(),
        showProfiles: ShowPlaybackProfileStore = .shared,
        originProviderLookup: @escaping @MainActor (String) -> (any MusicSourceProvider)?,
        resolversProvider: @escaping @MainActor () -> [any MediaURLResolver],
        localMediaLookup: (@MainActor (Track, AudioQuality) throws -> ResolvedMediaSource?)? = nil,
        localTrackLookup: (@MainActor (Track) async throws -> ResolvedMediaSource)? = nil,
        cachedMediaLookup: (@MainActor (Track, AudioQuality) -> ResolvedMediaSource?)? = nil,
        localLyricsLookup: (@MainActor (Track, URL?) async -> LyricDocument?)? = nil,
        customLyricsLookup: (@MainActor (Track) -> LyricDocument?)? = nil,
        cacheKeyProvider: (@MainActor (Track, AudioQuality) -> String)? = nil,
        effectiveQualityProvider: (@MainActor (AudioQuality) -> AudioQuality)? = nil,
        onSnapshotChanged: (@MainActor (PlaybackSnapshot) -> Void)? = nil,
        onTrackStarted: (@MainActor (Track) -> Void)? = nil,
        onListenSecondsAccumulated: (@MainActor (Track, TimeInterval) -> Void)? = nil
    ) {
        self.backend = backend
        self.showProfiles = showProfiles
        self.playbackResolver = playbackResolver
        self.originProviderLookup = originProviderLookup
        self.resolversProvider = resolversProvider
        self.localMediaLookup = localMediaLookup
        self.localTrackLookup = localTrackLookup
        self.cachedMediaLookup = cachedMediaLookup
        self.localLyricsLookup = localLyricsLookup
        self.customLyricsLookup = customLyricsLookup
        self.cacheKeyProvider = cacheKeyProvider
        self.effectiveQualityProvider = effectiveQualityProvider
        self.onSnapshotChanged = onSnapshotChanged
        self.onTrackStarted = onTrackStarted
        self.onListenSecondsAccumulated = onListenSecondsAccumulated
        wireBackendCallbacks()
    }

    public func play(tracks: [Track], startIndex: Int = 0) {
        guard !tracks.isEmpty else { return }
        finishCurrentTrackBeforeQueueMutation()
        invalidatePreload()
        let safeIndex = max(0, min(startIndex, tracks.count - 1))
        queue = tracks
        queueEntryIds = tracks.map { _ in UUID() }
        loadAndPlay(index: safeIndex, seekTo: 0)
    }

    public func playTrackAt(index: Int) {
        guard queue.indices.contains(index) else { return }
        loadAndPlay(index: index, seekTo: 0)
    }

    public func enqueueNext(_ track: Track) {
        enqueueNext([track])
    }

    public func enqueueNext(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        if queue.isEmpty {
            play(tracks: tracks, startIndex: 0)
            return
        }
        if queueEntryIds.count != queue.count {
            queueEntryIds = queue.map { _ in UUID() }
        }
        let insertIdx = min((currentIndex ?? 0) + 1, queue.count)
        queue.insert(contentsOf: tracks, at: insertIdx)
        queueEntryIds.insert(contentsOf: tracks.map { _ in UUID() }, at: insertIdx)
        invalidatePreload()
        persistSnapshot()
    }

    /// Removes duplicate tracks (both exact ID and cross-source same-song duplicates) from the playback queue,
    /// preferring higher-scoring copies (local/downloaded/artwork/metadata) while always preserving the active track.
    @discardableResult
    public func deduplicateQueue(qualityScoreProvider: (@MainActor (Track) -> Int)? = nil) -> Int {
        guard queue.count > 1 else { return 0 }
        if queueEntryIds.count != queue.count {
            queueEntryIds = queue.map { _ in UUID() }
        }
        let activeIdx = currentIndex

        func dedupeKey(for track: Track) -> String {
            let normTitle = LyricMatcher.normalizeTitle(track.title)
            let normArtist = LyricMatcher.primaryArtists(track.artist).first ?? ""
            if !normTitle.isEmpty && !normArtist.isEmpty {
                let versionTags = LyricMatcher.detectVersionTags("\(track.title) \(track.album ?? "")").sorted().joined(separator: ",")
                return "song::\(normTitle)::\(normArtist)::\(versionTags)"
            }
            return "id::\(track.sourceId)::\(track.id)"
        }

        func intrinsicScore(for track: Track) -> Int {
            var score = 0
            if track.sourceKind == .local { score += 40 }
            if track.artworkURL != nil { score += 15 }
            if let album = track.album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 8 }
            if let dur = track.duration, dur > 10 { score += 5 }
            if let extra = qualityScoreProvider?(track) { score += extra }
            return score
        }

        var bestIndexByKey: [String: (index: Int, score: Int)] = [:]
        for idx in queue.indices {
            let key = dedupeKey(for: queue[idx])
            let isActive = (idx == activeIdx)
            let score = isActive ? Int.max / 2 : intrinsicScore(for: queue[idx])
            if let existing = bestIndexByKey[key] {
                if score > existing.score {
                    bestIndexByKey[key] = (idx, score)
                }
            } else {
                bestIndexByKey[key] = (idx, score)
            }
        }

        let keptIndices = Set(bestIndexByKey.values.map(\.index))
        let removed = queue.count - keptIndices.count
        guard removed > 0 else { return 0 }

        var newQueue: [Track] = []
        var newIds: [UUID] = []
        var nextActiveIndex: Int?
        newQueue.reserveCapacity(keptIndices.count)
        newIds.reserveCapacity(keptIndices.count)

        for idx in queue.indices where keptIndices.contains(idx) {
            if idx == activeIdx {
                nextActiveIndex = newQueue.count
            }
            newQueue.append(queue[idx])
            newIds.append(queueEntryIds[idx])
        }

        queue = newQueue
        queueEntryIds = newIds
        currentIndex = nextActiveIndex ?? (newQueue.isEmpty ? nil : min(activeIdx ?? 0, newQueue.count - 1))
        invalidatePreload()
        persistSnapshot()
        return removed
    }

    /// Shuffles only the upcoming tracks after `currentIndex` without interrupting the active track.
    @discardableResult
    public func shuffleRemainingQueue() -> Int {
        let start = (currentIndex ?? -1) + 1
        guard start < queue.count - 1 else { return 0 }
        if queueEntryIds.count != queue.count {
            queueEntryIds = queue.map { _ in UUID() }
        }
        var tail = (start..<queue.count).map { (queue[$0], queueEntryIds[$0]) }
        tail.shuffle()
        for (offset, pair) in tail.enumerated() {
            queue[start + offset] = pair.0
            queueEntryIds[start + offset] = pair.1
        }
        invalidatePreload()
        persistSnapshot()
        return tail.count
    }

    public func removeFromQueue(at index: Int) {
        guard queue.indices.contains(index) else { return }
        let removedCurrent = currentIndex == index
        if removedCurrent {
            finishCurrentTrackBeforeQueueMutation()
        }
        queue.remove(at: index)
        if queueEntryIds.indices.contains(index) {
            queueEntryIds.remove(at: index)
        }
        if queue.isEmpty {
            clearQueue()
        } else if removedCurrent {
            let nextIdx = min(index, queue.count - 1)
            invalidatePreload()
            loadAndPlay(index: nextIdx, seekTo: 0)
            return
        } else if let cur = currentIndex {
            if index < cur {
                currentIndex = cur - 1
            }
        }
        invalidatePreload()
        persistSnapshot()
    }

    public func moveQueueItem(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard !queue.isEmpty, !source.isEmpty else { return }
        let activeOldIndex = currentIndex
        if queueEntryIds.count != queue.count {
            queueEntryIds = queue.map { _ in UUID() }
        }
        var tagged = queue.enumerated().map { (oldIndex: $0.offset, id: queueEntryIds[$0.offset], track: $0.element) }
        let moving = source.sorted().compactMap { tagged.indices.contains($0) ? tagged[$0] : nil }
        let adjustedDest = destination - source.filter { $0 < destination }.count
        for idx in source.sorted(by: >) where tagged.indices.contains(idx) {
            tagged.remove(at: idx)
        }
        let target = max(0, min(adjustedDest, tagged.count))
        tagged.insert(contentsOf: moving, at: target)
        queue = tagged.map(\.track)
        queueEntryIds = tagged.map(\.id)
        if let activeOldIndex {
            currentIndex = tagged.firstIndex { $0.oldIndex == activeOldIndex }
        }
        invalidatePreload()
        persistSnapshot()
    }

    public func clearQueue() {
        checkpointLongAudioProgress(forceFlush: true)
        flushPendingListenSeconds()
        cancelFadeAndRestoreVolume()
        invalidatePreload()
        activeLoadTask?.cancel()
        activeLyricTask?.cancel()
        activeReplayGainTask?.cancel()
        activeSilenceTrimTask?.cancel()
        activeSilenceTrimResult = nil
        didTriggerSilenceTrailingAdvance = false
        activeBPMTask?.cancel()
        activeSmartDJPlan = nil
        activeSmartSpeedTask?.cancel()
        activeSmartSpeedTask = nil
        smartSpeedError = nil
        activeSmartSpeedAnalysis = nil
        activeShowProfile = nil
        activeSmartSpeedRateOverride = nil
        didTriggerShowOutroAdvance = false
        activeQualityProbeTask?.cancel()
        qualityVerified = false
        qualityDetail = nil
        backend.setTrackReplayGainDB(0)
        silenceDetectedSince = nil
        lastSilenceCheckTime = nil
        trackLoadGeneration &+= 1
        playbackGeneration &+= 1
        queue = []
        queueEntryIds = []
        abLoopAwaitingReset = false
        abChorusEngine.resetForNewTrack()
        pausedByHeadphoneDisconnect = false
        currentIndex = nil
        currentTime = 0
        duration = 0
        lastObservedTime = nil
        status = .idle
        backend.unload()
        loadedSource = nil
        pendingInitialSeekTarget = nil
        applyShowEqualizer()
        lyrics = nil
        lastLoadedTrackKey = nil
        refreshFavoriteCommandState()
        persistSnapshot()
        onNowPlayingPresentationChanged?()
    }

    public func togglePlayPause() {
        switch status {
        case .playing:
            pause()
        case .paused:
            pausedByHeadphoneDisconnect = false
            let wasLongPause = pausedAt.map { Date().timeIntervalSince($0) >= 300.0 } ?? false
            let isLikelyExpiredURL: Bool = {
                guard let track = currentTrack, track.sourceKind != .local,
                      let resolvedAt = lastResolvedAt else { return false }
                return wasLongPause && Date().timeIntervalSince(resolvedAt) >= 720.0
            }()
            pausedAt = nil
            if let track = currentTrack, lastLoadedTrackKey != trackKey(track) || isLikelyExpiredURL {
                loadAndPlay(index: currentIndex ?? 0, seekTo: currentTime, autoResumeBookmark: false)
            } else {
                backend.play()
                status = .playing
                if lyrics == nil, let track = currentTrack {
                    loadLyrics(for: track, origin: offlineModeEnabled ? nil : originProviderLookup(track.sourceId), localFileURL: nil, generation: playbackGeneration)
                }
                syncNowPlaying()
            }
        case .idle, .failed:
            if let idx = currentIndex, queue.indices.contains(idx) {
                loadAndPlay(index: idx, seekTo: currentTime, autoResumeBookmark: false)
            }
        case .loading:
            break
        }
    }

    public func pause() {
        let wasLoading = status == .loading
        pausedAt = Date()
        pausedByHeadphoneDisconnect = false
        silenceDetectedSince = nil
        lastSilenceCheckTime = nil
        checkpointLongAudioProgress(forceFlush: true)
        flushPendingListenSeconds()
        activeLoadTask?.cancel()
        if wasLoading {
            lastLoadedTrackKey = nil
        }
        activeLyricTask?.cancel()
        playbackGeneration &+= 1
        pruneExpiredPreloadIfNeeded()
        // Pause AVPlayer BEFORE restoring volume to 1.0 to avoid an audible volume burst during sleep fade-out.
        backend.pause()
        cancelFadeAndRestoreVolume(restoreSleepFade: true)
        if status == .playing || status == .loading {
            status = .paused
            syncNowPlaying()
            persistSnapshot()
        }
    }

    public func next() {
        advance(manual: true)
    }

    public func previous() {
        guard !queue.isEmpty else { return }
        if currentTime > 5 {
            seek(to: 0)
            return
        }
        let cur = currentIndex ?? 0
        let prevIdx: Int
        if playMode == .shuffle && queue.count > 1 {
            prevIdx = randomIndex(excluding: cur)
        } else {
            prevIdx = cur > 0 ? cur - 1 : queue.count - 1
        }
        loadAndPlay(index: prevIdx, seekTo: 0, autoResumeBookmark: prevIdx != cur)
    }

    public func seek(to time: TimeInterval) {
        performSeek(to: time, isLoopJump: false)
    }

    private func performSeek(to time: TimeInterval, isLoopJump: Bool) {
        let clamped = max(0, duration > 0 ? min(time, duration) : time)
        cancelFadeAndRestoreVolume(restoreSleepFade: false)
        pruneExpiredPreloadIfNeeded()
        if !isLoopJump {
            didApplyAutoResumeForCurrentGeneration = true
            pendingInitialSeekTarget = nil
            silenceDetectedSince = nil
            lastSilenceCheckTime = nil
            abLoopAwaitingReset = false
            if let end = abLoop?.end, clamped >= end {
                clearABLoop()
            } else if abLoop != nil {
                abChorusEngine.confirmSeekCompleted()
            }
        } else {
            abLoopAwaitingReset = true
            abLoopSeekInitiatedAt = Date()
        }
        currentTime = clamped
        lastTimeAnchorDate = Date()
        lastObservedTime = clamped
        lastPersistedProgressTime = clamped
        lastPresentationNotifyTime = clamped
        if status == .loading {
            // The previous item can still be attached. Apply only the last request after load.
            pendingInitialSeekTarget = clamped
            pendingInitialSeekSetAt = Date()
        } else {
            backend.seek(to: clamped)
        }
        if !isLoopJump {
            checkpointLongAudioProgress(forceFlush: true)
        }
        syncNowPlaying()
        persistSnapshot()
    }

    public func cyclePlayMode() {
        let all = PlayMode.allCases
        if let idx = all.firstIndex(of: playMode) {
            playMode = all[(idx + 1) % all.count]
        }
    }

    public func reloadCurrentWithQuality(_ quality: AudioQuality) {
        guard currentTrack?.sourceKind != .local else { return }
        preferredQuality = quality
        guard let idx = currentIndex, queue.indices.contains(idx) else { return }
        loadAndPlay(index: idx, seekTo: currentTime, autoResumeBookmark: false)
    }

    /// Switches preferred playback resolver (nil = automatic) and reloads the current track at the same timestamp,
    /// bypassing transient stream cache so the newly selected source actually takes effect.
    public func reloadCurrentWithResolver(_ resolverId: String?) {
        preferredResolverId = resolverId
        if let resolverId, !resolverId.isEmpty {
            playbackResolver.healthTracker.reset(resolverId: resolverId)
        }
        invalidatePreload()
        guard let idx = currentIndex, queue.indices.contains(idx) else { return }
        loadAndPlay(index: idx, seekTo: currentTime, autoResumeBookmark: false, bypassStreamCache: true)
    }

    public func reloadCurrentLyrics() {
        guard let track = currentTrack else { return }
        activeLyricTask?.cancel()
        lyrics = nil
        // Pass nil fileURL so reloadCurrentLyrics never calls localMediaLookup/resolveLocalMediaSource
        // and never disturbs active security-scoped access during playback.
        loadLyrics(for: track, origin: offlineModeEnabled ? nil : originProviderLookup(track.sourceId), localFileURL: nil, generation: playbackGeneration)
    }

    /// Waits briefly until an in-flight track resolution finishes (used by AppIntents before reporting status).
    public func waitUntilLoadSettles(timeoutSeconds: TimeInterval = 6.0) async {
        let deadline = ContinuousClock.now + .seconds(max(0.2, timeoutSeconds))
        while status == .loading && !Task.isCancelled && .now < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    public var isPlayingAudio: Bool { status == .playing && backend.isPlayingAudio }

    public func setSleepTimer(_ mode: SleepTimerMode) {
        setSleepTimer(mode, now: { Date() })
    }

    func setSleepTimer(_ mode: SleepTimerMode, now: @escaping @MainActor () -> Date) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerVolumeFactor = 1.0
        applyCombinedVolume()

        switch mode {
        case .off:
            sleepTimerMode = .off
            sleepTimerRemaining = nil
        case .endOfTrack:
            sleepTimerMode = .endOfTrack
            sleepTimerRemaining = nil
            invalidatePreload()
        case .countdown(let seconds):
            guard seconds.isFinite, seconds > 0 else {
                sleepTimerMode = .off
                sleepTimerRemaining = nil
                return
            }
            sleepTimerMode = .countdown(seconds)
            let deadline = now().addingTimeInterval(seconds)
            sleepTimerRemaining = seconds
            sleepTimerTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    let remaining = deadline.timeIntervalSince(now())
                    if remaining <= 0 {
                        self.sleepTimerTask = nil
                        self.sleepTimerRemaining = nil
                        if self.sleepTimerFinishCurrentTrack && self.currentTrack != nil && (self.status == .playing || self.status == .loading) {
                            self.sleepTimerVolumeFactor = 1.0
                            self.applyCombinedVolume()
                            self.sleepTimerMode = .endOfTrack
                            self.invalidatePreload()
                            self.onNowPlayingPresentationChanged?()
                            return
                        }
                        self.sleepTimerMode = .off
                        self.pause()
                        self.sleepTimerVolumeFactor = 1.0
                        self.applyCombinedVolume()
                        self.onNowPlayingPresentationChanged?()
                        return
                    }
                    self.sleepTimerRemaining = remaining
                    let fadeWindow = self.sleepTimerFinishCurrentTrack
                        ? 0.0
                        : min(self.sleepTimerFadeOutSeconds, seconds)
                    if fadeWindow > 0 && remaining <= fadeWindow && self.status == .playing {
                        let linear = max(0.0, min(1.0, Float(remaining / fadeWindow)))
                        self.sleepTimerVolumeFactor = max(0.02, linear * linear)
                        self.applyCombinedVolume()
                        let step = min(0.15, max(0.03, remaining))
                        try? await Task.sleep(nanoseconds: UInt64(step * 1_000_000_000))
                    } else {
                        if self.sleepTimerVolumeFactor < 1.0 {
                            self.sleepTimerVolumeFactor = 1.0
                            self.applyCombinedVolume()
                        }
                        let untilFade = fadeWindow > 0 ? max(0.05, remaining - fadeWindow) : remaining
                        let step = min(1.0, max(0.05, min(remaining, untilFade)))
                        try? await Task.sleep(nanoseconds: UInt64(step * 1_000_000_000))
                    }
                }
            }
        }
    }

    public func extendSleepTimer(by extraSeconds: TimeInterval) {
        guard extraSeconds.isFinite, extraSeconds > 0 else { return }
        switch sleepTimerMode {
        case .countdown:
            let base = max(0, sleepTimerRemaining ?? 0)
            setSleepTimer(.countdown(base + extraSeconds))
        case .off, .endOfTrack:
            setSleepTimer(.countdown(extraSeconds))
        }
    }

    public func cancelSleepTimer() {
        setSleepTimer(.off)
    }

    public func cycleABLoop() {
        guard currentTrack != nil else { return clearABLoop() }
        abLoopAwaitingReset = false
        if case .looping(let start, _, _, _) = abChorusEngine.cycleAB(at: currentTime) {
            invalidatePreload()
            performSeek(to: start, isLoopJump: true)
        }
    }

    public func markABStart() {
        clearABLoop()
        guard currentTrack != nil else { return }
        abChorusEngine.markA(at: currentTime)
    }

    @discardableResult
    public func markABEnd(maxLoops: Int?) -> Bool {
        guard currentTrack != nil, let start = abLoop?.start,
              abChorusEngine.markB(at: currentTime, maxLoops: maxLoops) else { return false }
        invalidatePreload()
        performSeek(to: start, isLoopJump: true)
        return true
    }

    public func clearABLoop() {
        abLoopAwaitingReset = false
        abChorusEngine.clearAB()
    }

    @discardableResult
    public func setABLoopRange(start: TimeInterval, end: TimeInterval, maxLoops: Int? = nil) -> Bool {
        guard currentTrack != nil else { return false }
        let ok = abChorusEngine.setABRange(start: start, end: end, maxLoops: maxLoops)
        if ok {
            abLoopAwaitingReset = false
            invalidatePreload()
        }
        return ok
    }

    public func restore(snapshot: PlaybackSnapshot) {
        suppressSnapshotPersistence = true
        defer {
            suppressSnapshotPersistence = false
            persistSnapshot()
        }
        clearQueue()
        queue = snapshot.queue
        queueEntryIds = snapshot.queue.map { _ in UUID() }
        if let idx = snapshot.currentIndex, queue.indices.contains(idx) {
            currentIndex = idx
        } else {
            currentIndex = queue.isEmpty ? nil : 0
        }
        playMode = snapshot.playMode
        preferredQuality = snapshot.preferredQuality
        currentTime = max(0, snapshot.positionSeconds)
        duration = currentTrack?.duration ?? 0
        activeShowProfile = currentTrack.map { showProfiles.profile(for: $0) }
        applyShowEqualizer()
        status = currentTrack == nil ? .idle : .paused
        pausedByHeadphoneDisconnect = false
        lastLoadedTrackKey = nil
        refreshFavoriteCommandState()
        onNowPlayingPresentationChanged?()
    }

    public func makeSnapshot() -> PlaybackSnapshot {
        PlaybackSnapshot(
            queue: queue,
            currentIndex: currentIndex,
            playMode: playMode,
            positionSeconds: currentTime,
            preferredQuality: preferredQuality
        )
    }

    // MARK: - Private

    private func loadAndPlay(
        index: Int,
        seekTo startPosition: TimeInterval,
        autoResumeBookmark: Bool = true,
        overrideQuality: AudioQuality? = nil,
        bypassStreamCache: Bool = false
    ) {
        guard queue.indices.contains(index) else { return }

        if overrideQuality == nil {
            attemptedFallbackQualities = []
            didAttemptFailoverForCurrentGeneration = false
        }
        didAttemptURLRenewalForCurrentGeneration = false
        lastNotifiedLyricLineId = nil
        checkpointLongAudioProgress(forceFlush: true)
        flushPendingListenSeconds()
        cancelFadeAndRestoreVolume(restoreSleepFade: false)
        activeLoadTask?.cancel()
        activeLyricTask?.cancel()
        activeReplayGainTask?.cancel()
        activeSilenceTrimTask?.cancel()
        activeSilenceTrimResult = nil
        didTriggerSilenceTrailingAdvance = false
        activeBPMTask?.cancel()
        activeSmartDJPlan = nil
        activeSmartSpeedTask?.cancel()
        activeSmartSpeedTask = nil
        smartSpeedError = nil
        activeSmartSpeedAnalysis = nil
        activeShowProfile = nil
        activeSmartSpeedRateOverride = nil
        didTriggerShowOutroAdvance = false
        activeQualityProbeTask?.cancel()
        qualityVerified = false
        qualityDetail = nil
        backend.setTrackReplayGainDB(0)
        silenceDetectedSince = nil
        lastSilenceCheckTime = nil
        trackLoadGeneration &+= 1
        playbackGeneration &+= 1
        let generation = playbackGeneration

        let track = queue[index]
        let showProfile = showProfiles.profile(for: track)
        activeShowProfile = showProfile
        loadedSource = nil
        lastLoadedTrackKey = nil
        applyShowEqualizer()
        let effectiveStartPosition: TimeInterval
        if autoResumeBookmark, startPosition <= 0, let savedPos = longAudioBookmarkStore?.savedResumePosition(for: track) {
            effectiveStartPosition = savedPos
            didApplyAutoResumeForCurrentGeneration = true
        } else if startPosition <= 0, showProfile.skipIntroSeconds > 0 {
            effectiveStartPosition = showProfile.skipIntroSeconds
            didApplyAutoResumeForCurrentGeneration = true
        } else {
            effectiveStartPosition = startPosition
            didApplyAutoResumeForCurrentGeneration = !autoResumeBookmark || startPosition > 0
        }
        if effectiveStartPosition > 0 {
            pendingInitialSeekTarget = effectiveStartPosition
            pendingInitialSeekSetAt = Date()
        } else {
            pendingInitialSeekTarget = nil
        }
        let targetKey = trackKey(track)
        let quality = overrideQuality ?? (effectiveQualityProvider?(preferredQuality) ?? preferredQuality)
        let reusablePreload = (overrideQuality == nil && !bypassStreamCache)
            ? consumePreloadedIfValid(for: targetKey, requestedQuality: quality)
            : nil
        let canGaplessReuse = (reusablePreload != nil && effectiveStartPosition == 0 && crossfadeDuration <= 0)
        // Only pause prior playback when we are not promoting an already-queued gapless item.
        if !canGaplessReuse {
            backend.pause()
        }
        currentIndex = index
        invalidatePreload(clearBackend: reusablePreload == nil)

        currentTime = effectiveStartPosition
        lastTimeAnchorDate = Date()
        lastObservedTime = effectiveStartPosition
        lastPersistedProgressTime = effectiveStartPosition
        duration = track.duration ?? 0
        activeQuality = nil
        resolvedLocalExtension = nil
        activeResolverId = nil
        abLoopAwaitingReset = false
        abChorusEngine.resetForNewTrack()
        pausedByHeadphoneDisconnect = false
        lastPresentationNotifyTime = effectiveStartPosition
        lyrics = nil
        status = .loading
        refreshFavoriteCommandState()
        persistSnapshot()

        let resolvers = offlineModeEnabled ? [] : resolversProvider()
        let preferredResolver = preferredResolverId
        let origin = offlineModeEnabled ? nil : originProviderLookup(track.sourceId)
        let resolverEngine = playbackResolver
        let cachedOrOffline: ResolvedMediaSource?
        do {
            let local = try localMediaLookup?(track, quality)
            if bypassStreamCache, local?.resolverId == "cache" {
                cachedOrOffline = nil
            } else {
                cachedOrOffline = local
            }
        } catch {
            status = .failed(LogRedactor.redact(error.localizedDescription))
            onNowPlayingPresentationChanged?()
            return
        }
        let cacheKey = cacheKeyProvider?(track, quality)

        let immediate = cachedOrOffline ?? reusablePreload?.source
        if let immediate {
            let key = (cachedOrOffline != nil) ? cacheKey : (reusablePreload?.cacheKey ?? cacheKey)
            playPreparedSource(immediate, track: track, cacheKey: key, origin: origin, gapless: canGaplessReuse)
            return
        }
        if track.sourceKind == .local, let localTrackLookup {
            activeLoadTask = Task { [weak self] in
                do {
                    try Task.checkCancellation()
                    let source = try await localTrackLookup(track)
                    guard let self, !Task.isCancelled, self.playbackGeneration == generation else { return }
                    self.playPreparedSource(source, track: track, cacheKey: cacheKey, origin: nil, gapless: false)
                } catch {
                    guard let self, !Task.isCancelled, self.playbackGeneration == generation else { return }
                    self.status = .failed(LogRedactor.redact(error.localizedDescription))
                    self.syncNowPlaying()
                }
            }
            return
        }
        guard !offlineModeEnabled else {
            status = .failed(Self.offlineMessage)
            syncNowPlaying()
            return
        }
        let failoverLookup = self.crossSourceTrackLookup
        let providerLookup = self.originProviderLookup
        activeLoadTask = Task { [weak self] in
            do {
                let resolved: ResolvedMediaSource
                var failoverTrack: Track?
                var failoverOrigin: (any MusicSourceProvider)?
                do {
                    resolved = try await resolverEngine.resolve(
                        track: track,
                        preferredQuality: quality,
                        resolvers: resolvers,
                        originProvider: origin,
                        preferredResolverId: preferredResolver
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch let primaryError {
                    if !Task.isCancelled, self?.offlineModeEnabled == false, track.sourceKind != .local,
                       let failoverLookup,
                       let alternate = await failoverLookup(track),
                       !Task.isCancelled {
                        let altOrigin = await MainActor.run { providerLookup(alternate.sourceId) }
                        resolved = try await resolverEngine.resolve(
                            track: alternate,
                            preferredQuality: quality,
                            resolvers: resolvers,
                            originProvider: altOrigin,
                            preferredResolverId: preferredResolver
                        )
                        failoverTrack = alternate
                        failoverOrigin = altOrigin
                    } else {
                        throw primaryError
                    }
                }
                guard !Task.isCancelled else { return }
                let matchedFailoverTrack = failoverTrack
                let matchedFailoverOrigin = failoverOrigin
                await MainActor.run { [weak self] in
                    guard let self, self.playbackGeneration == generation else { return }
                    guard !self.offlineModeEnabled || resolved.availableOffline else { return }
                    self.loadedSource = resolved
                    self.activeQuality = resolved.quality
                    self.resolvedLocalExtension = resolved.url.isFileURL ? resolved.url.pathExtension : nil
                    self.activeResolverId = resolved.resolverId
                    self.lastLoadedTrackKey = self.trackKey(track)
                    self.lastResolvedAt = Date()
                    let resolvedCacheKey = self.cacheKeyProvider?(track, resolved.quality) ?? cacheKey
                    self.backend.load(source: resolved, cacheKey: resolvedCacheKey)
                    let initialPosition = self.pendingInitialSeekTarget ?? effectiveStartPosition
                    if initialPosition > 0 {
                        self.pendingInitialSeekSetAt = Date()
                        self.backend.seek(to: initialPosition)
                    }
                    if self.activeShowProfile?.smartSpeedEnabled == true { self.refreshSmartSpeedAnalysis() }
                    self.backend.setPlaybackRate(self.effectivePlaybackRate)
                    self.beginFadeInIfEnabled(startPosition: initialPosition)
                    self.backend.play()
                    self.status = .playing
                    self.lastTimeAnchorDate = Date()
                    self.onTrackStarted?(track)
                    self.syncNowPlaying()
                    self.persistSnapshot()
                    self.startQualityHeaderProbe(for: resolved, generation: generation)
                    if let matchedFailoverTrack {
                        self.loadLyrics(
                            for: matchedFailoverTrack,
                            origin: matchedFailoverOrigin,
                            localFileURL: nil,
                            generation: generation
                        )
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.playbackGeneration == generation else { return }
                    self.status = .failed(LogRedactor.redact(error.localizedDescription))
                    self.onNowPlayingPresentationChanged?()
                }
            }
        }
        loadLyrics(for: track, origin: origin, localFileURL: nil, generation: generation)
    }

    private func playPreparedSource(
        _ source: ResolvedMediaSource, track: Track, cacheKey: String?, origin: (any MusicSourceProvider)?, gapless: Bool
    ) {
        guard !offlineModeEnabled || source.availableOffline else {
            status = .failed(Self.offlineMessage)
            syncNowPlaying()
            return
        }
        guard let index = currentIndex else { return }
        let trackGen = trackLoadGeneration
        let targetKey = trackKey(track)
        let effectiveStartPosition = pendingInitialSeekTarget ?? 0
        loadedSource = source
        activeQuality = source.quality
        resolvedLocalExtension = source.url.isFileURL ? source.url.pathExtension : nil
        activeResolverId = source.resolverId
        lastLoadedTrackKey = targetKey
        backend.load(source: source, cacheKey: cacheKey)
        if effectiveStartPosition > 0 {
            pendingInitialSeekSetAt = Date()
            backend.seek(to: effectiveStartPosition)
        }
        backend.setPlaybackRate(effectivePlaybackRate)
        if !gapless { beginFadeInIfEnabled(startPosition: effectiveStartPosition) }
        backend.play()
        status = .playing
        lastTimeAnchorDate = Date()
        onTrackStarted?(track)
        syncNowPlaying()
        persistSnapshot()
        let localFileURL = source.isLocalFile ? source.url : nil
        loadLyrics(for: track, origin: origin, localFileURL: localFileURL, generation: playbackGeneration)
        if let localFileURL, equalizerSettings.isEnabled && equalizerSettings.replayGainEnabled && equalizerSettings.replayGainMode != .off {
            let rgMode = equalizerSettings.replayGainMode
            let targetLUFS = equalizerSettings.targetLUFS
            let rgCacheKey = targetKey
            let albumKey = track.album.map { BatchLoudnessScanner.canonicalAlbumKey(albumName: $0) }
            activeReplayGainTask = Task { [weak self] in
                let rg = await ReplayGainReader.resolveGainInfo(
                    for: localFileURL,
                    cacheKey: rgCacheKey,
                    albumKey: albumKey,
                    targetLUFS: targetLUFS
                )
                guard !Task.isCancelled else { return }
                let gainDB = rg?.effectiveSafeGainDB(mode: rgMode, targetLUFS: targetLUFS) ?? 0
                await MainActor.run { [weak self] in
                    guard let self, self.trackLoadGeneration == trackGen else { return }
                    self.backend.setTrackReplayGainDB(gainDB)
                }
            }
        }
        if let localFileURL, equalizerSettings.smartDJCrossfadeEnabled && crossfadeDuration > 0 {
            let bpmKey = targetKey
            let nextLocalLookup = self.sandboxLocalPreloadLookup
            let nextTrackCandidate: Track? = (index + 1 < queue.count) ? queue[index + 1] : nil
            let baseCrossfade = crossfadeDuration
            activeBPMTask = Task { [weak self] in
                let outgoingBPM = try? await BPMAndBeatMixAnalyzer.shared.analyzeAndCache(
                    fileURL: localFileURL,
                    cacheKey: bpmKey
                )
                guard !Task.isCancelled else { return }
                var incomingBPM: TrackBPMAnalysis? = nil
                if let nextTrack = nextTrackCandidate {
                    let nextKey = "\(nextTrack.sourceId)::\(nextTrack.id)"
                    if let cached = BPMAndBeatMixAnalyzer.shared.cache.analysis(forKey: nextKey) {
                        incomingBPM = cached
                    } else if let nextSource = await MainActor.run(body: { nextLocalLookup?(nextTrack) }),
                              nextSource.isLocalFile {
                        incomingBPM = try? await BPMAndBeatMixAnalyzer.shared.analyzeAndCache(
                            fileURL: nextSource.url,
                            cacheKey: nextKey
                        )
                    }
                }
                guard !Task.isCancelled else { return }
                let plan = SmartDJCrossfadePlanner.plan(
                    outgoing: outgoingBPM,
                    incoming: incomingBPM,
                    defaultCrossfadeSeconds: baseCrossfade,
                    enabled: true
                )
                await MainActor.run { [weak self] in
                    guard let self, self.trackLoadGeneration == trackGen else { return }
                    self.activeSmartDJPlan = plan
                }
            }
        }
        if activeShowProfile?.smartSpeedEnabled == true { refreshSmartSpeedAnalysis() }
        if let localFileURL, equalizerSettings.silenceSkipEnabled {
            let trimCacheKey = targetKey
            let shouldSeekLeadIn = (effectiveStartPosition <= 0)
            activeSilenceTrimTask = Task { [weak self] in
                guard let result = try? await SilenceTrimAnalyzer.shared.analyzeAndCache(
                    fileURL: localFileURL,
                    cacheKey: trimCacheKey
                ), !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.trackLoadGeneration == trackGen else { return }
                    self.activeSilenceTrimResult = result
                    if shouldSeekLeadIn,
                       result.hasSignificantLeadingTrim(),
                       self.status == .playing,
                       self.currentTime < result.leadInSeconds {
                        self.performSeek(to: result.leadInSeconds, isLoopJump: false)
                    }
                }
            }
        }
    }

    private func startQualityHeaderProbe(for source: ResolvedMediaSource, generation: UInt64) {
        activeQualityProbeTask?.cancel()
        guard !offlineModeEnabled, !source.isLocalFile else { return }
        activeQualityProbeTask = Task { [weak self] in
            let probe = await AudioQualityProbe.probeRemoteURL(
                source.url,
                headers: source.headers,
                claimedQuality: source.quality
            )
            guard !Task.isCancelled, let probe else { return }
            await MainActor.run { [weak self] in
                guard let self, self.playbackGeneration == generation else { return }
                self.activeQuality = probe.detectedQuality
                self.qualityVerified = true
                self.qualityDetail = probe.formattedDetail
            }
        }
    }

    private func loadLyrics(
        for track: Track,
        origin: (any MusicSourceProvider)?,
        localFileURL: URL?,
        generation: UInt64
    ) {
        if let customDoc = customLyricsLookup?(track), !customDoc.lines.isEmpty {
            self.lyrics = customDoc
            return
        }
        let cacheStore = self.lyricCacheStore
        let localLookup = self.localLyricsLookup
        let crossSourceLookup = offlineModeEnabled ? nil : self.crossSourceLyricLookup
        activeLyricTask = Task { [weak self] in
            var bestScore = 0

            if let cachedDoc = await Task.detached(priority: .utility, operation: {
                cacheStore?.loadDocument(for: track)
            }).value, !cachedDoc.lines.isEmpty, !Task.isCancelled {
                bestScore = LyricMatcher.scoreLyricDocument(cachedDoc)
                await MainActor.run { [weak self] in
                    guard let self, self.playbackGeneration == generation, self.lyrics == nil else { return }
                    self.lyrics = cachedDoc
                }
            }

            guard !Task.isCancelled else { return }
            if self?.offlineModeEnabled == false, let origin, origin.capabilities.contains(.lyric) {
                if let payload = try? await origin.fetchLyric(track: track),
                   !Task.isCancelled {
                    let doc = LRCParser.parse(lyric: payload.rawLyric, translation: payload.translation)
                    let docScore = LyricMatcher.scoreLyricDocument(doc)
                    if docScore > bestScore {
                        bestScore = docScore
                        cacheStore?.save(payload: payload, for: track)
                        await MainActor.run { [weak self] in
                            guard let self, self.playbackGeneration == generation else { return }
                            self.lyrics = doc
                        }
                    }
                }
            }

            if !Task.isCancelled, bestScore < 80,
               let fallback = await localLookup?(track, localFileURL),
               !Task.isCancelled {
                let fallbackScore = LyricMatcher.scoreLyricDocument(fallback)
                if fallbackScore > bestScore {
                    bestScore = fallbackScore
                    await MainActor.run { [weak self] in
                        guard let self, self.playbackGeneration == generation else { return }
                        self.lyrics = fallback
                    }
                }
            }

            if !Task.isCancelled, bestScore < 80,
               let rescued = await crossSourceLookup?(track, bestScore),
               !Task.isCancelled {
                let rescuedScore = LyricMatcher.scoreLyricDocument(rescued)
                if rescuedScore > bestScore {
                    await MainActor.run { [weak self] in
                        guard let self, self.playbackGeneration == generation else { return }
                        self.lyrics = rescued
                    }
                }
            }
        }
    }

    private func advance(manual: Bool) {
        guard !queue.isEmpty else { return }
        if !manual && sleepTimerMode == .endOfTrack {
            flushPendingListenSeconds()
            // Pause AVPlayer BEFORE resetting volume so end-of-track fade-out never pops back to 100%.
            backend.pause()
            cancelFadeAndRestoreVolume(restoreSleepFade: true)
            cancelSleepTimer()
            backend.seek(to: 0)
            currentTime = 0
            lastObservedTime = 0
            lastPersistedProgressTime = 0
            lastLoadedTrackKey = nil
            status = .paused
            syncNowPlaying()
            persistSnapshot()
            return
        }
        let cur = currentIndex ?? 0
        switch playMode {
        case .loopOne:
            if manual {
                loadAndPlay(index: (cur + 1) % queue.count, seekTo: 0)
            } else {
                loadAndPlay(index: cur, seekTo: 0)
            }
        case .sequential:
            if cur + 1 < queue.count {
                loadAndPlay(index: cur + 1, seekTo: 0)
            } else if manual {
                loadAndPlay(index: 0, seekTo: 0)
            } else {
                flushPendingListenSeconds()
                cancelFadeAndRestoreVolume()
                backend.pause()
                backend.seek(to: 0)
                currentTime = 0
                lastObservedTime = 0
                lastPersistedProgressTime = 0
                lastLoadedTrackKey = nil
                status = .paused
                syncNowPlaying()
                persistSnapshot()
            }
        case .loopAll:
            loadAndPlay(index: (cur + 1) % queue.count, seekTo: 0)
        case .shuffle:
            let nextIdx: Int
            if let planned = pendingShuffleNextIndex,
               queue.indices.contains(planned),
               planned != cur,
               !(shuffleExcludePredicate?(queue[planned]) ?? false) {
                nextIdx = planned
            } else {
                nextIdx = queue.count > 1 ? randomIndex(excluding: cur) : cur
            }
            pendingShuffleNextIndex = nil
            loadAndPlay(index: nextIdx, seekTo: 0)
        }
    }

    private func upcomingAutomaticTrackIndex() -> Int? {
        guard !queue.isEmpty, let cur = currentIndex, queue.indices.contains(cur) else { return nil }
        guard sleepTimerMode != .endOfTrack else { return nil }
        if SleepEnhancementController.shared.isTrackCountdownActive && SleepEnhancementController.shared.remainingTracksCount <= 1 {
            return nil
        }
        switch playMode {
        case .loopOne:
            return nil
        case .sequential:
            return cur + 1 < queue.count ? cur + 1 : nil
        case .loopAll:
            return queue.count > 1 ? (cur + 1) % queue.count : nil
        case .shuffle:
            guard queue.count > 1 else { return nil }
            if let existing = pendingShuffleNextIndex,
               queue.indices.contains(existing),
               existing != cur,
               !(shuffleExcludePredicate?(queue[existing]) ?? false) {
                return existing
            }
            let picked = randomIndex(excluding: cur)
            pendingShuffleNextIndex = picked
            return picked
        }
    }

    public func applyTranslatedLyrics(_ document: LyricDocument, for track: Track) {
        guard let cur = currentTrack, trackKey(cur) == trackKey(track) else { return }
        self.lyrics = document
        let payload = LyricTimelineEditorCodec.serializePayload(
            LyricTimelineEditorCodec.editableLines(from: document), preserving: document
        )
        lyricCacheStore?.save(payload: payload, for: track)
        onNowPlayingPresentationChanged?()
    }

    private func preloadNextTrackIfNeeded(currentSeconds: TimeInterval) {
        guard nextTrackPreloadEnabled,
              status == .playing,
              abLoop?.isComplete != true,
              duration > 3.0 else {
            return
        }
        let remaining = duration - currentSeconds
        let lead = gaplessPlaybackEnabled ? max(Self.preloadLeadSeconds, 25.0) : Self.preloadLeadSeconds
        let withinWindow = remaining <= lead || (currentSeconds / duration) >= 0.70
        guard withinWindow else { return }

        guard let nextIdx = upcomingAutomaticTrackIndex(), queue.indices.contains(nextIdx) else { return }
        let candidate = queue[nextIdx]
        let candidateKey = trackKey(candidate)
        let quality = effectiveQualityProvider?(preferredQuality) ?? preferredQuality
        let preferExternal = playbackResolver.preferExternalResolvers

        if let existing = preloadedNextTrack,
           existing.trackKey == candidateKey,
           existing.requestedQuality == quality,
           existing.preferExternalResolvers == preferExternal,
           Date().timeIntervalSince(existing.preloadedAt) <= Self.preloadValidityTTL {
            return
        }
        if preloadInFlightKey == candidateKey {
            return
        }

        let allowGaplessQueueEnqueue = gaplessPlaybackEnabled
            && (crossfadeDuration <= 0)
            && (longAudioBookmarkStore?.savedResumePosition(for: candidate) == nil)

        if candidate.sourceKind == .local {
            // Only preload sandbox-stored local files so external security-scoped access is never revoked.
            guard let localSource = sandboxLocalPreloadLookup?(candidate), localSource.availableOffline else { return }
            preloadTask?.cancel()
            preloadedNextTrack = PreloadedNextTrack(
                trackKey: candidateKey,
                requestedQuality: quality,
                preferExternalResolvers: preferExternal,
                source: localSource,
                cacheKey: nil,
                preloadedAt: Date()
            )
            preloadInFlightKey = nil
            backend.preload(source: localSource, cacheKey: nil, enqueueInQueue: allowGaplessQueueEnqueue)
            return
        }

        preloadTask?.cancel()
        preloadInFlightKey = candidateKey
        let generation = playbackGeneration
        let cacheKey = cacheKeyProvider?(candidate, quality)

        if let cachedOrOffline = cachedMediaLookup?(candidate, quality), cachedOrOffline.availableOffline {
            preloadedNextTrack = PreloadedNextTrack(
                trackKey: candidateKey,
                requestedQuality: quality,
                preferExternalResolvers: preferExternal,
                source: cachedOrOffline,
                cacheKey: cacheKey,
                preloadedAt: Date()
            )
            preloadInFlightKey = nil
            backend.preload(source: cachedOrOffline, cacheKey: cacheKey, enqueueInQueue: allowGaplessQueueEnqueue)
            return
        }

        guard !offlineModeEnabled else {
            preloadInFlightKey = nil
            return
        }
        let resolvers = resolversProvider()
        let preferredResolver = preferredResolverId
        let origin = originProviderLookup(candidate.sourceId)
        let resolverEngine = playbackResolver

        preloadTask = Task(priority: .utility) { [weak self] in
            do {
                let resolved = try await resolverEngine.resolve(
                    track: candidate,
                    preferredQuality: quality,
                    resolvers: resolvers,
                    originProvider: origin,
                    preferredResolverId: preferredResolver
                )
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.playbackGeneration == generation, self.preloadInFlightKey == candidateKey else {
                        return
                    }
                    let resolvedCacheKey = self.cacheKeyProvider?(candidate, resolved.quality) ?? cacheKey
                    self.preloadedNextTrack = PreloadedNextTrack(
                        trackKey: candidateKey,
                        requestedQuality: quality,
                        preferExternalResolvers: preferExternal,
                        source: resolved,
                        cacheKey: resolvedCacheKey,
                        preloadedAt: Date()
                    )
                    self.preloadInFlightKey = nil
                    let canEnqueue = self.gaplessPlaybackEnabled
                        && (self.crossfadeDuration <= 0)
                        && (self.longAudioBookmarkStore?.savedResumePosition(for: candidate) == nil)
                    self.backend.preload(source: resolved, cacheKey: resolvedCacheKey, enqueueInQueue: canEnqueue)
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.playbackGeneration == generation, self.preloadInFlightKey == candidateKey else {
                        return
                    }
                    self.preloadInFlightKey = nil
                }
            }
        }
    }

    private func consumePreloadedIfValid(for targetKey: String, requestedQuality: AudioQuality) -> PreloadedNextTrack? {
        guard let existing = preloadedNextTrack,
              existing.trackKey == targetKey,
              existing.requestedQuality == requestedQuality,
              existing.preferExternalResolvers == playbackResolver.preferExternalResolvers,
              Date().timeIntervalSince(existing.preloadedAt) <= Self.preloadValidityTTL else {
            return nil
        }
        preloadedNextTrack = nil
        return existing
    }

    private func pruneExpiredPreloadIfNeeded() {
        if let existing = preloadedNextTrack,
           Date().timeIntervalSince(existing.preloadedAt) > Self.preloadValidityTTL {
            invalidatePreload(clearBackend: true)
        }
    }

    public func invalidatePreload(clearBackend: Bool = true) {
        preloadTask?.cancel()
        preloadTask = nil
        preloadInFlightKey = nil
        preloadedNextTrack = nil
        pendingShuffleNextIndex = nil
        if clearBackend {
            backend.clearPreload()
        }
    }

    private func randomIndex(excluding current: Int) -> Int {
        guard queue.count > 1 else { return current }
        if let exclude = shuffleExcludePredicate {
            let eligible = queue.indices.filter { idx in
                idx != current && !exclude(queue[idx])
            }
            if let chosen = eligible.randomElement() {
                return chosen
            }
        }
        var candidate = Int.random(in: 0..<queue.count)
        if candidate == current {
            candidate = (current + 1) % queue.count
        }
        return candidate
    }

    private func wireBackendCallbacks() {
        backend.onTimeUpdate = { [weak self] seconds in
            guard let self, self.status == .playing || self.status == .paused else { return }
            if let seekTarget = self.pendingInitialSeekTarget {
                if abs(seconds - seekTarget) <= 5.0 || Date().timeIntervalSince(self.pendingInitialSeekSetAt) >= 3.0 {
                    self.pendingInitialSeekTarget = nil
                } else {
                    // Ignore pre-seek 0.0 buffering callbacks so long-audio bookmarks are never overwritten.
                    return
                }
            }
            if let loop = self.abLoop, let end = loop.end, self.abLoopAwaitingReset {
                if seconds < end - 0.1 || Date().timeIntervalSince(self.abLoopSeekInitiatedAt) >= 1.0 {
                    self.abLoopAwaitingReset = false
                    self.abChorusEngine.confirmSeekCompleted()
                } else {
                    self.lastObservedTime = seconds
                    return
                }
            }
            if self.status == .playing, let prev = self.lastObservedTime {
                let delta = seconds - prev
                if delta > 0 && delta <= 5.0 {
                    let wallDelta = delta / Double(max(0.5, self.effectivePlaybackRate))
                    self.pendingListenSeconds += wallDelta
                    if self.pendingListenSeconds >= 5.0 {
                        self.flushPendingListenSeconds()
                    }
                }
            }
            self.lastObservedTime = seconds
            self.currentTime = seconds
            self.lastTimeAnchorDate = Date()
            if self.status == .playing, self.abChorusEngine.abState.isLooping,
               case .seekTo(let target) = self.abChorusEngine.onPlaybackTick(seconds) {
                self.performSeek(to: target, isLoopJump: true)
                return
            }
            let isABLooping = self.abChorusEngine.abState.isLooping
            if !isABLooping && self.status == .playing {
                let countdownFade = SleepEnhancementController.shared.trackCountdownFadeVolumeFactor(
                    currentTrackTime: seconds,
                    currentTrackDuration: self.duration,
                    fadeOutSeconds: self.sleepTimerFadeOutSeconds
                )
                if abs(countdownFade - self.trackCountdownVolumeFactor) > 0.005 {
                    self.trackCountdownVolumeFactor = countdownFade
                    self.applyCombinedVolume()
                }
            } else if self.trackCountdownVolumeFactor < 1.0 {
                self.trackCountdownVolumeFactor = 1.0
                self.applyCombinedVolume()
            }
            if !isABLooping,
               self.status == .playing,
               self.equalizerSettings.silenceSkipEnabled,
               !self.didTriggerSilenceTrailingAdvance,
               let trim = self.activeSilenceTrimResult,
               trim.hasSignificantTrailingTrim(),
               seconds >= trim.trimEndSeconds {
                self.didTriggerSilenceTrailingAdvance = true
                if SleepEnhancementController.shared.handleTrackDidFinish() == .stopNow {
                    self.pause()
                    return
                }
                if let finished = self.currentTrack {
                    self.longAudioBookmarkStore?.markCompleted(for: finished)
                }
                self.advance(manual: false)
                return
            }
            if self.status == .playing,
               let showProfile = self.activeShowProfile {
                if showProfile.smartSpeedEnabled, let analysis = self.activeSmartSpeedAnalysis {
                    let baseRate = Double(self.basePlaybackRate)
                    let desired = Float(min(3.0, max(0.5, analysis.effectiveRate(at: seconds, baseRate: baseRate))))
                    if self.activeSmartSpeedRateOverride == nil || abs((self.activeSmartSpeedRateOverride ?? desired) - desired) >= 0.05 {
                        self.activeSmartSpeedRateOverride = desired
                        self.applyEffectivePlaybackRate()
                    }
                } else if self.activeSmartSpeedRateOverride != nil {
                    self.activeSmartSpeedRateOverride = nil
                    self.applyEffectivePlaybackRate()
                }
                if !isABLooping,
                   !self.didTriggerShowOutroAdvance,
                   showProfile.skipOutroSeconds > 0,
                   self.duration > showProfile.skipOutroSeconds + 5.0,
                   self.duration - seconds <= showProfile.skipOutroSeconds {
                    self.didTriggerShowOutroAdvance = true
                    if let finished = self.currentTrack {
                        self.longAudioBookmarkStore?.markCompleted(for: finished)
                    }
                    self.advance(manual: false)
                    return
                }
            }
            let effectiveCrossfade = (self.equalizerSettings.smartDJCrossfadeEnabled && self.activeSmartDJPlan?.enabled == true)
                ? max(1.0, min(8.0, self.activeSmartDJPlan?.overlapSeconds ?? self.crossfadeDuration))
                : self.crossfadeDuration
            if !isABLooping && self.status == .playing && effectiveCrossfade > 0 && self.duration > effectiveCrossfade * 2 {
                let remaining = self.duration - seconds
                if remaining >= 0 && remaining <= effectiveCrossfade {
                    self.fadeTask?.cancel()
                    self.fadeTask = nil
                    self.isFadingOut = true
                    let ratio = max(0.05, min(1.0, Float(remaining / effectiveCrossfade)))
                    self.crossfadeVolumeFactor = ratio
                    self.applyCombinedVolume()
                } else if self.isFadingOut {
                    self.isFadingOut = false
                    self.crossfadeVolumeFactor = 1.0
                    self.applyCombinedVolume()
                }
            } else if self.isFadingOut {
                self.isFadingOut = false
                self.crossfadeVolumeFactor = 1.0
                self.applyCombinedVolume()
            }
            // End-of-track sleep timer smooth fade-out near track finish.
            if !isABLooping && self.status == .playing && self.sleepTimerMode == .endOfTrack && self.sleepTimerFadeOutSeconds > 0 && self.duration > 4.0 {
                let endFadeWindow = min(self.sleepTimerFadeOutSeconds, self.duration * 0.25)
                let remaining = self.duration - seconds
                if remaining >= 0 && remaining <= endFadeWindow {
                    let linear = max(0.0, min(1.0, Float(remaining / endFadeWindow)))
                    self.sleepTimerVolumeFactor = max(0.02, linear * linear)
                    self.applyCombinedVolume()
                } else if self.sleepTimerVolumeFactor < 1.0 {
                    self.sleepTimerVolumeFactor = 1.0
                    self.applyCombinedVolume()
                }
            }
            if abs(seconds - self.lastPersistedProgressTime) >= 5.0 {
                self.lastPersistedProgressTime = seconds
                self.checkpointLongAudioProgress()
                self.persistSnapshot()
            }
            let activeLyricId: Int? = {
                guard let doc = self.lyrics, doc.isSynced,
                      let idx = doc.activeLineIndex(at: seconds) else { return nil }
                return doc.lines[idx].id
            }()
            let lyricChanged = activeLyricId != nil && activeLyricId != self.lastNotifiedLyricLineId
            if abs(seconds - self.lastPresentationNotifyTime) >= 15.0
                || (lyricChanged && abs(seconds - self.lastPresentationNotifyTime) >= 2.5) {
                self.lastPresentationNotifyTime = seconds
                self.lastNotifiedLyricLineId = activeLyricId
                self.onNowPlayingPresentationChanged?()
            }
            self.evaluateSilenceSkipIfNeeded(currentSeconds: seconds)
            self.preloadNextTrackIfNeeded(currentSeconds: seconds)
        }
        backend.onDurationUpdate = { [weak self] secs in
            guard let self, self.status == .playing || self.status == .paused || self.status == .loading else { return }
            self.duration = secs
            if !self.didApplyAutoResumeForCurrentGeneration,
               self.currentTime < 3.0,
               let track = self.currentTrack,
               let savedPos = self.longAudioBookmarkStore?.savedResumePosition(for: track, knownDuration: secs) {
                self.didApplyAutoResumeForCurrentGeneration = true
                self.performSeek(to: savedPos, isLoopJump: false)
                return
            }
            self.syncNowPlaying()
        }
        backend.onDidPlayToEnd = { [weak self] in
            guard let self, self.status == .playing else { return }
            if let end = self.abLoop?.end, self.sleepTimerMode != .endOfTrack {
                // A periodic tick at B and EOF can describe the same pass. Count it only once.
                if self.abLoopAwaitingReset && Date().timeIntervalSince(self.abLoopSeekInitiatedAt) < 1 { return }
                self.abChorusEngine.confirmSeekCompleted()
                if case .seekTo(let target) = self.abChorusEngine.onPlaybackTick(end) {
                    self.performSeek(to: target, isLoopJump: true)
                    self.backend.play()
                    return
                }
            }
            if SleepEnhancementController.shared.handleTrackDidFinish() == .stopNow {
                self.pause()
                return
            }
            if let finished = self.currentTrack {
                self.longAudioBookmarkStore?.markCompleted(for: finished)
                if self.playMode == .sequential,
                   let idx = self.currentIndex,
                   idx >= self.queue.count - 1,
                   AutoQueueRadioStore.shared.isEnabled,
                   let extraTracks = self.onAutoQueueNeeded?(finished),
                   !extraTracks.isEmpty {
                    self.enqueueNext(extraTracks)
                }
            }
            self.advance(manual: false)
        }
        backend.onPlaybackFailed = { [weak self] message in
            guard let self, self.status != .loading, self.status != .idle else { return }
            if !self.offlineModeEnabled, let idx = self.currentIndex,
               self.queue.indices.contains(idx),
               self.queue[idx].sourceKind != .local {
                if self.currentTime < 2.0 {
                    let failedQuality = self.activeQuality ?? (self.effectiveQualityProvider?(self.preferredQuality) ?? self.preferredQuality)
                    self.attemptedFallbackQualities.insert(failedQuality)
                    if let nextQuality = failedQuality.fallbackChain().first(where: { !self.attemptedFallbackQualities.contains($0) }) {
                        self.loadAndPlay(index: idx, seekTo: self.currentTime, autoResumeBookmark: false, overrideQuality: nextQuality)
                        return
                    }
                } else if !self.didAttemptURLRenewalForCurrentGeneration {
                    let resumeAt = self.currentTime
                    let keepQuality = self.activeQuality ?? (self.effectiveQualityProvider?(self.preferredQuality) ?? self.preferredQuality)
                    self.loadAndPlay(index: idx, seekTo: resumeAt, autoResumeBookmark: false, overrideQuality: keepQuality)
                    self.didAttemptURLRenewalForCurrentGeneration = true
                    return
                }
            }
            self.flushPendingListenSeconds()
            self.cancelFadeAndRestoreVolume()
            self.invalidatePreload(clearBackend: true)
            self.backend.pause()
            self.status = .failed(message)
            self.onNowPlayingPresentationChanged?()
        }
        backend.onRemoteCommand = { [weak self] cmd in
            guard let self else { return }
            switch cmd {
            case .play:
                if self.status != .playing { self.togglePlayPause() }
            case .pause:
                self.pause()
            case .togglePlayPause:
                self.togglePlayPause()
            case .headphoneDisconnected:
                if self.status == .playing || self.status == .loading {
                    self.pause()
                    self.pausedByHeadphoneDisconnect = true
                }
            case .resumeIfPaused:
                if self.pausedByHeadphoneDisconnect && self.status == .paused && self.currentTrack != nil {
                    self.pausedByHeadphoneDisconnect = false
                    self.togglePlayPause()
                }
            case .next:
                self.next()
            case .previous:
                self.previous()
            case .seek(let time):
                self.seek(to: time)
            case .toggleLike:
                if let track = self.currentTrack, self.status != .loading {
                    self.onToggleTrackFavorite?(track)
                    self.refreshFavoriteCommandState()
                }
            }
        }
    }

    private func syncNowPlaying() {
        if let track = currentTrack {
            backend.updateNowPlaying(
                track: track,
                elapsed: currentTime,
                duration: duration,
                rate: status == .playing ? effectivePlaybackRate : 0.0
            )
            backend.setLikeCommandState(isEnabled: status != .loading, isActive: isTrackFavoriteProvider?(track) ?? false)
        } else {
            backend.setLikeCommandState(isEnabled: false, isActive: false)
        }
        onNowPlayingPresentationChanged?()
    }

    private func checkpointLongAudioProgress(forceFlush: Bool = false) {
        guard let track = currentTrack, duration > 0 else { return }
        guard pendingInitialSeekTarget == nil else { return }
        longAudioBookmarkStore?.recordProgress(currentTime, duration: duration, for: track, forceFlush: forceFlush)
    }

    private func evaluateSilenceSkipIfNeeded(currentSeconds: TimeInterval) {
        guard equalizerSettings.isEnabled,
              equalizerSettings.silenceSkipEnabled,
              status == .playing,
              abLoop == nil,
              duration > 15.0,
              currentSeconds > 1.0,
              currentSeconds < duration - 1.5 else {
            silenceDetectedSince = nil
            lastSilenceCheckTime = nil
            return
        }
        // Only evaluate silence while audio is actually advancing (ignores buffering stalls).
        if let prev = lastSilenceCheckTime, currentSeconds <= prev + 0.01 {
            silenceDetectedSince = nil
            return
        }
        lastSilenceCheckTime = currentSeconds

        let snap = backend.readVisualizerSnapshot()
        // Never skip unless the real-time audio tap has written a fresh frame (prevents AirPlay / non-Float32 false skips).
        guard snap.hasFreshSignal else {
            silenceDetectedSince = nil
            return
        }
        let now = Date()
        if snap.isSilent {
            if let since = silenceDetectedSince {
                if now.timeIntervalSince(since) >= 1.6 {
                    silenceDetectedSince = nil
                    lastSilenceCheckTime = nil
                    let nextPos = min(duration - 0.5, currentSeconds + 1.2)
                    if nextPos > currentSeconds + 0.2 {
                        performSeek(to: nextPos, isLoopJump: false)
                    }
                }
            } else {
                silenceDetectedSince = now
            }
        } else {
            silenceDetectedSince = nil
        }
    }

    private func beginFadeInIfEnabled(startPosition: TimeInterval) {
        fadeTask?.cancel()
        fadeTask = nil
        guard crossfadeDuration > 0 && startPosition == 0 else {
            crossfadeVolumeFactor = 1.0
            applyCombinedVolume()
            return
        }
        let fadeSeconds = min(crossfadeDuration, 2.5)
        let steps = 18
        let stepNs = UInt64((fadeSeconds / Double(steps)) * 1_000_000_000)
        crossfadeVolumeFactor = 0.05
        applyCombinedVolume()
        fadeTask = Task { [weak self] in
            for step in 1...steps {
                try? await Task.sleep(nanoseconds: stepNs)
                guard !Task.isCancelled, let self else { return }
                self.crossfadeVolumeFactor = 0.05 + 0.95 * (Float(step) / Float(steps))
                self.applyCombinedVolume()
            }
            await MainActor.run { [weak self] in
                self?.fadeTask = nil
            }
        }
    }

    private func cancelFadeAndRestoreVolume(restoreSleepFade: Bool = true) {
        fadeTask?.cancel()
        fadeTask = nil
        isFadingOut = false
        crossfadeVolumeFactor = 1.0
        if restoreSleepFade {
            sleepTimerVolumeFactor = 1.0
            trackCountdownVolumeFactor = 1.0
        }
        applyCombinedVolume()
    }

    private func applyCombinedVolume() {
        let effective = max(0.0, min(1.0, min(crossfadeVolumeFactor, min(sleepTimerVolumeFactor, trackCountdownVolumeFactor))))
        backend.setVolume(effective * alarmVolumeFactor)
    }

    private func flushPendingListenSeconds() {
        guard pendingListenSeconds >= 1.0, let track = currentTrack else {
            pendingListenSeconds = 0
            return
        }
        let seconds = pendingListenSeconds
        pendingListenSeconds = 0
        onListenSecondsAccumulated?(track, seconds)
    }

    private func finishCurrentTrackBeforeQueueMutation() {
        guard currentTrack != nil else { return }
        checkpointLongAudioProgress(forceFlush: true)
        flushPendingListenSeconds()
        currentIndex = nil
    }

    private func persistSnapshot() {
        guard !suppressSnapshotPersistence else { return }
        onSnapshotChanged?(makeSnapshot())
    }

    private func trackKey(_ track: Track) -> String {
        let eff = effectiveQualityProvider?(preferredQuality) ?? preferredQuality
        return "\(track.sourceId)::\(track.id)::\(eff.rawValue)"
    }
}
