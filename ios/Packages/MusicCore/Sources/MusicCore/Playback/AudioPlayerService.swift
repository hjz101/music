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
    public private(set) var currentIndex: Int?
    public private(set) var status: PlaybackStatus = .idle
    public private(set) var currentTime: TimeInterval = 0
    public private(set) var duration: TimeInterval = 0
    public var playMode: PlayMode = .loopAll {
        didSet { persistSnapshot() }
    }
    public var preferredQuality: AudioQuality = .flac {
        didSet { persistSnapshot() }
    }
    public var equalizerSettings: EqualizerSettings = EqualizerSettings() {
        didSet { backend.applyEqualizer(equalizerSettings) }
    }
    public private(set) var activeQuality: AudioQuality?
    public private(set) var activeResolverId: String?
    public private(set) var lyrics: LyricDocument?
    public private(set) var sleepTimerMode: SleepTimerMode = .off
    public private(set) var sleepTimerRemaining: TimeInterval?

    public var currentTrack: Track? {
        guard let idx = currentIndex, queue.indices.contains(idx) else { return nil }
        return queue[idx]
    }

    public var preferExternalResolvers: Bool {
        get { playbackResolver.preferExternalResolvers }
        set { playbackResolver.preferExternalResolvers = newValue }
    }

    private let backend: any AudioPlayerBackend
    private var playbackResolver: PlaybackResolver
    private let originProviderLookup: @MainActor (String) -> (any MusicSourceProvider)?
    private let resolversProvider: @MainActor () -> [any MediaURLResolver]
    private let localMediaLookup: (@MainActor (Track, AudioQuality) throws -> ResolvedMediaSource?)?
    private let localLyricsLookup: (@MainActor (Track, URL?) async -> LyricDocument?)?
    private let cacheKeyProvider: (@MainActor (Track, AudioQuality) -> String)?
    private let onSnapshotChanged: (@MainActor (PlaybackSnapshot) -> Void)?
    private let onTrackStarted: (@MainActor (Track) -> Void)?

    private var playbackGeneration: UInt64 = 0
    private var activeLoadTask: Task<Void, Never>?
    private var activeLyricTask: Task<Void, Never>?
    private var sleepTimerTask: Task<Void, Never>?
    private var sleepTimerDeadline: Date?
    private var lastLoadedTrackKey: String?
    private var lastPersistedProgressTime: TimeInterval = -10

    public init(
        backend: any AudioPlayerBackend,
        playbackResolver: PlaybackResolver = PlaybackResolver(),
        originProviderLookup: @escaping @MainActor (String) -> (any MusicSourceProvider)?,
        resolversProvider: @escaping @MainActor () -> [any MediaURLResolver],
        localMediaLookup: (@MainActor (Track, AudioQuality) throws -> ResolvedMediaSource?)? = nil,
        localLyricsLookup: (@MainActor (Track, URL?) async -> LyricDocument?)? = nil,
        cacheKeyProvider: (@MainActor (Track, AudioQuality) -> String)? = nil,
        onSnapshotChanged: (@MainActor (PlaybackSnapshot) -> Void)? = nil,
        onTrackStarted: (@MainActor (Track) -> Void)? = nil
    ) {
        self.backend = backend
        self.playbackResolver = playbackResolver
        self.originProviderLookup = originProviderLookup
        self.resolversProvider = resolversProvider
        self.localMediaLookup = localMediaLookup
        self.localLyricsLookup = localLyricsLookup
        self.cacheKeyProvider = cacheKeyProvider
        self.onSnapshotChanged = onSnapshotChanged
        self.onTrackStarted = onTrackStarted
        wireBackendCallbacks()
    }

    public func play(tracks: [Track], startIndex: Int = 0) {
        guard !tracks.isEmpty else { return }
        let safeIndex = max(0, min(startIndex, tracks.count - 1))
        queue = tracks
        loadAndPlay(index: safeIndex, seekTo: 0)
    }

    public func playTrackAt(index: Int) {
        guard queue.indices.contains(index) else { return }
        loadAndPlay(index: index, seekTo: 0)
    }

    public func enqueueNext(_ track: Track) {
        if queue.isEmpty {
            play(tracks: [track], startIndex: 0)
            return
        }
        let insertIdx = min((currentIndex ?? 0) + 1, queue.count)
        queue.insert(track, at: insertIdx)
        persistSnapshot()
    }

    public func removeFromQueue(at index: Int) {
        guard queue.indices.contains(index) else { return }
        queue.remove(at: index)
        if queue.isEmpty {
            activeLoadTask?.cancel()
            activeLyricTask?.cancel()
            playbackGeneration &+= 1
            currentIndex = nil
            status = .idle
            backend.pause()
            lyrics = nil
            lastLoadedTrackKey = nil
        } else if let cur = currentIndex {
            if index < cur {
                currentIndex = cur - 1
            } else if index == cur {
                let nextIdx = min(cur, queue.count - 1)
                loadAndPlay(index: nextIdx, seekTo: 0)
                return
            }
        }
        persistSnapshot()
    }

    public func togglePlayPause() {
        switch status {
        case .playing:
            pause()
        case .paused:
            if let track = currentTrack, lastLoadedTrackKey != trackKey(track) {
                loadAndPlay(index: currentIndex ?? 0, seekTo: currentTime)
            } else {
                backend.play()
                status = .playing
                syncNowPlaying()
            }
        case .idle, .failed:
            if let idx = currentIndex, queue.indices.contains(idx) {
                loadAndPlay(index: idx, seekTo: currentTime)
            }
        case .loading:
            break
        }
    }

    public func pause() {
        activeLoadTask?.cancel()
        activeLyricTask?.cancel()
        playbackGeneration &+= 1
        backend.pause()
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
        loadAndPlay(index: prevIdx, seekTo: 0)
    }

    public func seek(to time: TimeInterval) {
        let clamped = max(0, duration > 0 ? min(time, duration) : time)
        currentTime = clamped
        lastPersistedProgressTime = clamped
        backend.seek(to: clamped)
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
        preferredQuality = quality
        guard let idx = currentIndex, queue.indices.contains(idx) else { return }
        loadAndPlay(index: idx, seekTo: currentTime)
    }

    public func setSleepTimer(_ mode: SleepTimerMode) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerDeadline = nil

        switch mode {
        case .off:
            sleepTimerMode = .off
            sleepTimerRemaining = nil
        case .endOfTrack:
            sleepTimerMode = .endOfTrack
            sleepTimerRemaining = nil
        case .countdown(let seconds):
            guard seconds.isFinite, seconds > 0 else {
                sleepTimerMode = .off
                sleepTimerRemaining = nil
                return
            }
            sleepTimerMode = .countdown(seconds)
            let deadline = Date().addingTimeInterval(seconds)
            sleepTimerDeadline = deadline
            sleepTimerRemaining = seconds
            sleepTimerTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    let remaining = deadline.timeIntervalSinceNow
                    if remaining <= 0 {
                        self.sleepTimerTask = nil
                        self.sleepTimerDeadline = nil
                        self.sleepTimerMode = .off
                        self.sleepTimerRemaining = nil
                        self.pause()
                        return
                    }
                    self.sleepTimerRemaining = remaining
                    let step = min(1.0, max(0.05, remaining))
                    try? await Task.sleep(nanoseconds: UInt64(step * 1_000_000_000))
                }
            }
        }
    }

    public func cancelSleepTimer() {
        setSleepTimer(.off)
    }

    public func restore(snapshot: PlaybackSnapshot) {
        queue = snapshot.queue
        if let idx = snapshot.currentIndex, queue.indices.contains(idx) {
            currentIndex = idx
        } else {
            currentIndex = queue.isEmpty ? nil : 0
        }
        playMode = snapshot.playMode
        preferredQuality = snapshot.preferredQuality
        currentTime = max(0, snapshot.positionSeconds)
        duration = currentTrack?.duration ?? 0
        status = currentTrack == nil ? .idle : .paused
        lastLoadedTrackKey = nil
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

    private func loadAndPlay(index: Int, seekTo startPosition: TimeInterval) {
        guard queue.indices.contains(index) else { return }

        activeLoadTask?.cancel()
        activeLyricTask?.cancel()
        playbackGeneration &+= 1
        let generation = playbackGeneration

        // Immediately stop prior track playback while resolving next track
        backend.pause()
        currentIndex = index
        let track = queue[index]
        currentTime = startPosition
        lastPersistedProgressTime = startPosition
        duration = track.duration ?? 0
        activeQuality = nil
        activeResolverId = nil
        lyrics = nil
        status = .loading
        persistSnapshot()

        let resolvers = resolversProvider()
        let origin = originProviderLookup(track.sourceId)
        let quality = preferredQuality
        let resolverEngine = playbackResolver
        let cachedOrOffline: ResolvedMediaSource?
        do {
            cachedOrOffline = try localMediaLookup?(track, quality)
        } catch {
            status = .failed(LogRedactor.redact(error.localizedDescription))
            return
        }
        let cacheKey = cacheKeyProvider?(track, quality)

        if let localSource = cachedOrOffline {
            activeQuality = localSource.quality
            activeResolverId = localSource.resolverId
            lastLoadedTrackKey = trackKey(track)
            backend.load(source: localSource, cacheKey: cacheKey)
            if startPosition > 0 {
                backend.seek(to: startPosition)
            }
            backend.play()
            status = .playing
            onTrackStarted?(track)
            syncNowPlaying()
            persistSnapshot()
        } else {
            activeLoadTask = Task { [weak self] in
                do {
                    let resolved = try await resolverEngine.resolve(
                        track: track,
                        preferredQuality: quality,
                        resolvers: resolvers,
                        originProvider: origin
                    )
                    guard !Task.isCancelled else { return }
                    await MainActor.run { [weak self] in
                        guard let self, self.playbackGeneration == generation else { return }
                        self.activeQuality = resolved.quality
                        self.activeResolverId = resolved.resolverId
                        self.lastLoadedTrackKey = self.trackKey(track)
                        let resolvedCacheKey = self.cacheKeyProvider?(track, resolved.quality) ?? cacheKey
                        self.backend.load(source: resolved, cacheKey: resolvedCacheKey)
                        if startPosition > 0 {
                            self.backend.seek(to: startPosition)
                        }
                        self.backend.play()
                        self.status = .playing
                        self.onTrackStarted?(track)
                        self.syncNowPlaying()
                        self.persistSnapshot()
                    }
                } catch is CancellationError {
                    return
                } catch {
                    await MainActor.run { [weak self] in
                        guard let self, self.playbackGeneration == generation else { return }
                        self.status = .failed(LogRedactor.redact(error.localizedDescription))
                    }
                }
            }
        }

        let localFileURL = cachedOrOffline?.isLocalFile == true ? cachedOrOffline?.url : nil
        if let origin, origin.capabilities.contains(.lyric) {
            activeLyricTask = Task { [weak self] in
                if let payload = try? await origin.fetchLyric(track: track),
                   !Task.isCancelled {
                    let doc = LRCParser.parse(lyric: payload.rawLyric, translation: payload.translation)
                    if !doc.lines.isEmpty {
                        await MainActor.run { [weak self] in
                            guard let self, self.playbackGeneration == generation else { return }
                            self.lyrics = doc
                        }
                        return
                    }
                }
                if let localURL = localFileURL,
                   let fallback = await self?.localLyricsLookup?(track, localURL),
                   !Task.isCancelled {
                    await MainActor.run { [weak self] in
                        guard let self, self.playbackGeneration == generation else { return }
                        self.lyrics = fallback
                    }
                }
            }
        } else if let localURL = localFileURL, let lookup = localLyricsLookup {
            activeLyricTask = Task { [weak self] in
                guard let doc = await lookup(track, localURL), !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.playbackGeneration == generation else { return }
                    self.lyrics = doc
                }
            }
        }
    }

    private func advance(manual: Bool) {
        guard !queue.isEmpty else { return }
        if !manual && sleepTimerMode == .endOfTrack {
            cancelSleepTimer()
            backend.pause()
            status = .paused
            syncNowPlaying()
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
                backend.pause()
                status = .paused
                syncNowPlaying()
            }
        case .loopAll:
            loadAndPlay(index: (cur + 1) % queue.count, seekTo: 0)
        case .shuffle:
            let nextIdx = queue.count > 1 ? randomIndex(excluding: cur) : cur
            loadAndPlay(index: nextIdx, seekTo: 0)
        }
    }

    private func randomIndex(excluding current: Int) -> Int {
        var candidate = Int.random(in: 0..<queue.count)
        if candidate == current {
            candidate = (current + 1) % queue.count
        }
        return candidate
    }

    private func wireBackendCallbacks() {
        backend.onTimeUpdate = { [weak self] seconds in
            guard let self, self.status == .playing || self.status == .paused else { return }
            self.currentTime = seconds
            if abs(seconds - self.lastPersistedProgressTime) >= 5.0 {
                self.lastPersistedProgressTime = seconds
                self.persistSnapshot()
            }
        }
        backend.onDurationUpdate = { [weak self] secs in
            guard let self, self.status == .playing || self.status == .paused else { return }
            self.duration = secs
            self.syncNowPlaying()
        }
        backend.onDidPlayToEnd = { [weak self] in
            guard let self, self.status == .playing else { return }
            self.advance(manual: false)
        }
        backend.onPlaybackFailed = { [weak self] message in
            guard let self, self.status != .loading, self.status != .idle else { return }
            self.status = .failed(message)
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
            case .next:
                self.next()
            case .previous:
                self.previous()
            case .seek(let time):
                self.seek(to: time)
            }
        }
    }

    private func syncNowPlaying() {
        guard let track = currentTrack else { return }
        backend.updateNowPlaying(
            track: track,
            elapsed: currentTime,
            duration: duration,
            rate: status == .playing ? 1.0 : 0.0
        )
    }

    private func persistSnapshot() {
        onSnapshotChanged?(makeSnapshot())
    }

    private func trackKey(_ track: Track) -> String {
        "\(track.sourceId)::\(track.id)::\(preferredQuality.rawValue)"
    }
}
