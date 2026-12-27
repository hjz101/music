@preconcurrency import AVFoundation
import Foundation
import MediaPlayer
#if os(iOS)
import UIKit
#endif

public struct AudioRoutePolicy: Codable, Equatable, Sendable {
    public var pauseOnHeadphonesDisconnect: Bool
    public var resumeOnHeadphonesConnect: Bool

    public init(
        pauseOnHeadphonesDisconnect: Bool = true,
        resumeOnHeadphonesConnect: Bool = false
    ) {
        self.pauseOnHeadphonesDisconnect = pauseOnHeadphonesDisconnect
        self.resumeOnHeadphonesConnect = resumeOnHeadphonesConnect
    }
}

public enum RemotePlaybackCommand: Sendable {
    case play
    case pause
    case togglePlayPause
    case headphoneDisconnected
    case resumeIfPaused
    case next
    case previous
    case seek(TimeInterval)
    case toggleLike
}

@MainActor
public protocol AudioPlayerBackend: AnyObject {
    var onTimeUpdate: (@MainActor (TimeInterval) -> Void)? { get set }
    var onDurationUpdate: (@MainActor (TimeInterval) -> Void)? { get set }
    var onDidPlayToEnd: (@MainActor () -> Void)? { get set }
    var onPlaybackFailed: (@MainActor (String) -> Void)? { get set }
    var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)? { get set }

    func load(source: ResolvedMediaSource)
    func load(source: ResolvedMediaSource, cacheKey: String?)
    func preload(source: ResolvedMediaSource, cacheKey: String?)
    func preload(source: ResolvedMediaSource, cacheKey: String?, enqueueInQueue: Bool)
    func clearPreload()
    func unload()
    func setOfflineMode(_ enabled: Bool)
    var isPlayingAudio: Bool { get }
    func play()
    func pause()
    func seek(to time: TimeInterval)
    func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float)
    func applyEqualizer(_ settings: EqualizerSettings)
    func setTrackReplayGainDB(_ db: Double)
    func setSpectrumEnabled(_ enabled: Bool)
    func readSpectrumBands() -> [Float]
    func readVisualizerSnapshot() -> AudioVisualizerSnapshot
    func setPlaybackRate(_ rate: Float)
    func setPitchShift(_ settings: PitchShiftSettings)
    func currentPitchShift() -> PitchShiftSettings
    func setVolume(_ volume: Float)
    func setLikeCommandState(isEnabled: Bool, isActive: Bool)
    func setRoutePolicy(_ policy: AudioRoutePolicy)
    func setMixWithOtherApps(_ enabled: Bool)
    func setCacheWhilePlayingEnabled(_ enabled: Bool)
    func currentOutputLatency() -> TimeInterval
}

public extension AudioPlayerBackend {
    func load(source: ResolvedMediaSource, cacheKey: String?) {
        load(source: source)
    }

    func preload(source: ResolvedMediaSource, cacheKey: String?) {}
    func preload(source: ResolvedMediaSource, cacheKey: String?, enqueueInQueue: Bool) {
        preload(source: source, cacheKey: cacheKey)
    }
    var isPlayingAudio: Bool { false }
    func clearPreload() {}
    func unload() { pause(); clearPreload() }
    func setOfflineMode(_ enabled: Bool) {}
    func applyEqualizer(_ settings: EqualizerSettings) {}
    func setTrackReplayGainDB(_ db: Double) {}
    func setSpectrumEnabled(_ enabled: Bool) {}
    func readSpectrumBands() -> [Float] { [] }
    func readVisualizerSnapshot() -> AudioVisualizerSnapshot { .silent() }
    func setPlaybackRate(_ rate: Float) {}
    func setPitchShift(_ settings: PitchShiftSettings) {}
    func currentPitchShift() -> PitchShiftSettings { .neutral }
    func setVolume(_ volume: Float) {}
    func setLikeCommandState(isEnabled: Bool, isActive: Bool) {}
    func setRoutePolicy(_ policy: AudioRoutePolicy) {}
    func setMixWithOtherApps(_ enabled: Bool) {}
    func setCacheWhilePlayingEnabled(_ enabled: Bool) {}
    func currentOutputLatency() -> TimeInterval { 0 }
}

@MainActor
public final class AVAudioPlayerBackend: AudioPlayerBackend {
    public var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
    public var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
    public var onDidPlayToEnd: (@MainActor () -> Void)?
    public var onPlaybackFailed: (@MainActor (String) -> Void)?
    public var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

    private let player = AVQueuePlayer()
    private weak var activeItem: AVPlayerItem?
    private let streamCacheManager: StreamCacheManager?
    private var mixWithOtherApps: Bool = false
    private var cacheWhilePlayingEnabled: Bool = true
    private var cachedOutputLatency: TimeInterval = 0
    private let equalizerController = EqualizerTapController()
    private var equalizerAttachTask: Task<Void, Never>?
    private weak var equalizerAttachingItem: AVPlayerItem?
    private let resourceLoaderQueue = DispatchQueue(label: "com.hjz101.music.streamcache.loader")
    private var activeLoaderDelegate: CachingResourceLoaderDelegate?
    private var offlineMode = false
    private var activeSource: ResolvedMediaSource?
    private var activeCacheKey: String?
    private var didFallbackToDirectStream = false

    private struct PreloadedItemEntry {
        let url: URL
        let headers: [String: String]
        let cacheKey: String?
        let item: AVPlayerItem
        let loaderDelegate: CachingResourceLoaderDelegate?
        let warmupTask: Task<Void, Never>?
    }
    private var preloadedEntry: PreloadedItemEntry?
    public var isNextItemEnqueuedForGapless: Bool {
        guard let item = preloadedEntry?.item else { return false }
        return player.items().contains { $0 === item }
    }
    private nonisolated(unsafe) var timeObserver: Any?
    private var itemStatusObservation: NSKeyValueObservation?
    private nonisolated(unsafe) var endObserver: NSObjectProtocol?
    private nonisolated(unsafe) var failObserver: NSObjectProtocol?
    private nonisolated(unsafe) var interruptionObserver: NSObjectProtocol?
    private nonisolated(unsafe) var routeObserver: NSObjectProtocol?
    #if os(iOS)
    private nonisolated(unsafe) var remoteCommandTargets: [(MPRemoteCommand, Any)] = []
    #endif
    private var artworkTask: Task<Void, Never>?
    private var cachedArtworkURL: URL?
    private var pendingSeekTime: TimeInterval?
    private var isCurrentItemReady = false
    private var desiredPlaybackRate: Float = 1.0
    private var desiredPitchShift: PitchShiftSettings = .neutral
    private var lastAppliedEQPitchShift: PitchShiftSettings = .neutral
    /// Dedicated `AVAudioUnitTimePitch` node kept in sync with independent pitch (cents) & decoupled playback rate.
    public let timePitchUnit = AVAudioUnitTimePitch()
    private var routePolicy: AudioRoutePolicy = AudioRoutePolicy()
    #if os(iOS)
    private var cachedArtwork: MPMediaItemArtwork?
    #endif

    public init(streamCacheManager: StreamCacheManager? = nil) {
        self.streamCacheManager = streamCacheManager
        player.actionAtItemEnd = .advance
        configureAudioSession()
        configureRemoteCommands()
        installTimeObserver()
    }

    deinit {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        activeLoaderDelegate?.invalidate()
        preloadedEntry?.warmupTask?.cancel()
        preloadedEntry?.loaderDelegate?.invalidate()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        #if os(iOS)
        for (command, target) in remoteCommandTargets {
            command.removeTarget(target)
        }
        #endif
    }

    public func load(source: ResolvedMediaSource) {
        load(source: source, cacheKey: nil)
    }

    public func preload(source: ResolvedMediaSource, cacheKey: String?) {
        preload(source: source, cacheKey: cacheKey, enqueueInQueue: true)
    }

    public func preload(source: ResolvedMediaSource, cacheKey: String?, enqueueInQueue: Bool) {
        guard !offlineMode || source.availableOffline else { return }
        if let existing = preloadedEntry,
           existing.url == source.url,
           existing.headers == source.headers,
           existing.cacheKey == cacheKey,
           existing.item.status != .failed {
            if enqueueInQueue,
               let current = activeItem,
               !player.items().contains(where: { $0 === existing.item }),
               player.canInsert(existing.item, after: current) {
                player.insert(existing.item, after: current)
            } else if !enqueueInQueue,
                      existing.item !== activeItem,
                      player.items().contains(where: { $0 === existing.item }) {
                player.remove(existing.item)
            }
            return
        }
        clearPreload()
        let built = buildPlayerItem(source: source, cacheKey: cacheKey, markActiveCacheKey: false)
        built.item.preferredForwardBufferDuration = 10
        if enqueueInQueue, let current = activeItem, player.canInsert(built.item, after: current) {
            player.insert(built.item, after: current)
        }
        let asset = built.item.asset
        let eqController = equalizerController
        let preloadedItem = built.item
        // Pre-warm asset container metadata, tracks, and DSP audioMix so AVQueuePlayer transitions sample-accurately.
        let warmupTask = Task(priority: .utility) { [weak self, weak preloadedItem] in
            _ = try? await asset.load(.isPlayable, .duration, .tracks)
            guard !Task.isCancelled, eqController.needsAudioTap else { return }
            let mix = await eqController.makeAudioMix(for: asset)
            await MainActor.run { [weak self, weak preloadedItem] in
                guard !Task.isCancelled,
                      let self,
                      let preloadedItem,
                      self.preloadedEntry?.item === preloadedItem,
                      self.equalizerController.needsAudioTap else { return }
                preloadedItem.audioMix = mix
            }
        }
        preloadedEntry = PreloadedItemEntry(
            url: source.url,
            headers: source.headers,
            cacheKey: cacheKey,
            item: built.item,
            loaderDelegate: built.loaderDelegate,
            warmupTask: warmupTask
        )
    }

    public func clearPreload() {
        if let entry = preloadedEntry {
            entry.warmupTask?.cancel()
            entry.loaderDelegate?.invalidate()
            if entry.item !== activeItem, player.items().contains(where: { $0 === entry.item }) {
                player.remove(entry.item)
            }
        }
        preloadedEntry = nil
    }

    public func setOfflineMode(_ enabled: Bool) {
        offlineMode = enabled
        if enabled { artworkTask?.cancel() }
    }

    public func unload() {
        pause()
        clearPreload()
        cleanupItemObservers()
        equalizerAttachTask?.cancel()
        activeLoaderDelegate?.invalidate()
        activeLoaderDelegate = nil
        activeItem = nil
        activeSource = nil
        pendingSeekTime = nil
        isCurrentItemReady = false
        player.removeAllItems()
    }

    public func load(source: ResolvedMediaSource, cacheKey: String?) {
        guard !offlineMode || source.availableOffline else { unload(); return }
        cleanupItemObservers()
        equalizerAttachTask?.cancel()
        equalizerAttachTask = nil
        equalizerAttachingItem = nil
        activeLoaderDelegate?.invalidate()
        activeLoaderDelegate = nil
        activeSource = source
        activeCacheKey = cacheKey
        didFallbackToDirectStream = false
        isCurrentItemReady = false
        pendingSeekTime = nil

        let item: AVPlayerItem
        var promotedGaplessly = false
        if let preloaded = preloadedEntry,
           preloaded.url == source.url,
           preloaded.headers == source.headers,
           preloaded.cacheKey == cacheKey,
           preloaded.item.status != .failed {
            preloaded.warmupTask?.cancel()
            preloadedEntry = nil
            streamCacheManager?.activeKey = cacheKey
            activeLoaderDelegate = preloaded.loaderDelegate
            item = preloaded.item
            item.preferredForwardBufferDuration = 0
            promotedGaplessly = (player.currentItem === item)
        } else {
            clearPreload()
            let built = buildPlayerItem(source: source, cacheKey: cacheKey, markActiveCacheKey: true, allowCachingProxy: true)
            activeLoaderDelegate = built.loaderDelegate
            item = built.item
        }

        activeItem = item

        let itemObservers = Self.makeItemObservers(for: item, owner: self)
        itemStatusObservation = itemObservers.statusObservation
        endObserver = itemObservers.endObserver
        failObserver = itemObservers.failObserver

        if promotedGaplessly {
            // AVQueuePlayer already advanced sample-accurately to `item`; keep it playing without resetting!
            for queued in player.items() where queued !== item {
                player.remove(queued)
            }
        } else if player.items().count >= 2, player.items()[1] === item {
            // Preloaded item is already buffered right after the current item; advance directly without rebuilding.
            player.advanceToNextItem()
            for queued in player.items() where queued !== item {
                player.remove(queued)
            }
        } else {
            player.removeAllItems()
            player.insert(item, after: nil)
        }

        if item.status == .readyToPlay || item.status == .failed {
            handleObservedStatus(for: item)
        }
    }

    private func handleObservedStatus(for observedItem: AVPlayerItem) {
        switch observedItem.status {
        case .readyToPlay:
            self.isCurrentItemReady = true
            let seconds = observedItem.duration.seconds
            if seconds.isFinite && seconds > 0 {
                self.onDurationUpdate?(seconds)
            }
            if let target = self.pendingSeekTime {
                self.pendingSeekTime = nil
                let cmTime = CMTime(seconds: max(0, target), preferredTimescale: 600)
                self.player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
            }
            self.syncEqualizerMixIfNeeded(for: observedItem)
        case .failed:
            // If a caching-proxy item fails (e.g. quirky CDN Range/MIME/container behavior under
            // AVAssetResourceLoaderDelegate), transparently retry once with direct AVURLAsset streaming.
            if activeLoaderDelegate != nil,
               !didFallbackToDirectStream,
               let source = activeSource,
               !source.isLocalFile {
                retryActiveSourceDirectly(source: source, cacheKey: activeCacheKey)
                return
            }
            let msg = Self.describePlaybackError(observedItem.error)
            self.onPlaybackFailed?(LogRedactor.redact(msg))
        default:
            break
        }
    }

    private func retryActiveSourceDirectly(source: ResolvedMediaSource, cacheKey: String?) {
        didFallbackToDirectStream = true
        let preservedSeek = pendingSeekTime
        cleanupItemObservers()
        equalizerAttachTask?.cancel()
        equalizerAttachTask = nil
        equalizerAttachingItem = nil
        activeLoaderDelegate?.invalidate()
        activeLoaderDelegate = nil
        isCurrentItemReady = false
        pendingSeekTime = preservedSeek

        let built = buildPlayerItem(source: source, cacheKey: cacheKey, markActiveCacheKey: false, allowCachingProxy: false)
        let item = built.item
        activeItem = item

        let itemObservers = Self.makeItemObservers(for: item, owner: self)
        itemStatusObservation = itemObservers.statusObservation
        endObserver = itemObservers.endObserver
        failObserver = itemObservers.failObserver

        player.removeAllItems()
        player.insert(item, after: nil)
        play()

        if item.status == .readyToPlay || item.status == .failed {
            handleObservedStatus(for: item)
        }
    }

    private static func describePlaybackError(_ error: Error?) -> String {
        guard let error else { return "音频加载失败" }
        let nsError = error as NSError
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            let underDesc = underlying.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            if !underDesc.isEmpty && underDesc != nsError.localizedDescription {
                return "\(underDesc) (\(underlying.code))"
            }
            return "\(nsError.localizedDescription) (\(underlying.domain):\(underlying.code))"
        }
        if nsError.domain == AVFoundationErrorDomain && nsError.code == -11800 {
            return "音频流无法解析或链接已失效，请切换音质或音源"
        }
        return nsError.localizedDescription
    }

    private func buildPlayerItem(
        source: ResolvedMediaSource,
        cacheKey: String?,
        markActiveCacheKey: Bool,
        allowCachingProxy: Bool = true
    ) -> (item: AVPlayerItem, loaderDelegate: CachingResourceLoaderDelegate?) {
        let asset: AVURLAsset
        var loaderDelegate: CachingResourceLoaderDelegate?
        if allowCachingProxy,
           cacheWhilePlayingEnabled,
           !source.isLocalFile,
           let cacheManager = streamCacheManager,
           let cacheKey,
           cacheManager.isCacheable(source: source),
           let cachingURL = cacheManager.makeCachingURL(from: source.url) {
            if markActiveCacheKey {
                cacheManager.activeKey = cacheKey
            }
            let delegate = CachingResourceLoaderDelegate(
                originalURL: source.url,
                headers: source.headers,
                cacheKey: cacheKey,
                quality: source.quality,
                resolverId: source.resolverId,
                cacheManager: cacheManager
            )
            loaderDelegate = delegate
            asset = AVURLAsset(url: cachingURL)
            asset.resourceLoader.setDelegate(delegate, queue: resourceLoaderQueue)
        } else {
            if markActiveCacheKey {
                streamCacheManager?.activeKey = cacheKey
            }
            let options: [String: Any]
            if !source.isLocalFile && !source.headers.isEmpty {
                options = ["AVURLAssetHTTPHeaderFieldsKey": source.headers]
            } else {
                options = [:]
            }
            asset = AVURLAsset(url: source.url, options: options)
        }
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .spectral
        return (item, loaderDelegate)
    }

    public var isPlayingAudio: Bool { isCurrentItemReady && player.timeControlStatus == .playing }

    public func play() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        player.defaultRate = desiredPlaybackRate
        if player.timeControlStatus != .playing {
            player.play()
        }
        if abs(player.rate - desiredPlaybackRate) > 0.01 && (player.timeControlStatus == .playing || abs(desiredPlaybackRate - 1.0) > 0.01) {
            player.rate = desiredPlaybackRate
        }
        refreshOutputLatency()
    }

    public func currentOutputLatency() -> TimeInterval {
        cachedOutputLatency
    }

    private func refreshOutputLatency() {
        #if os(iOS)
        let raw = AVAudioSession.sharedInstance().outputLatency
        cachedOutputLatency = (raw.isFinite && raw > 0) ? min(0.6, raw) : 0
        #else
        cachedOutputLatency = 0
        #endif
    }

    public func setPlaybackRate(_ rate: Float) {
        let clamped = min(2.0, max(0.5, rate.isFinite ? rate : 1.0))
        desiredPlaybackRate = clamped
        desiredPitchShift.apply(to: timePitchUnit, playbackRate: clamped)
        player.defaultRate = clamped
        if player.timeControlStatus == .playing || player.rate > 0 {
            player.rate = clamped
        }
    }

    public func setPitchShift(_ settings: PitchShiftSettings) {
        desiredPitchShift = settings
        settings.apply(to: timePitchUnit, playbackRate: desiredPlaybackRate)
        equalizerController.updatePitchShift(settings)
        updateAudioTapAttachment(allowDetachOnActiveItem: true)
    }

    public func currentPitchShift() -> PitchShiftSettings {
        desiredPitchShift
    }

    public func setVolume(_ volume: Float) {
        let clamped = min(1.0, max(0.0, volume.isFinite ? volume : 1.0))
        player.volume = clamped
    }

    public func pause() {
        player.pause()
        equalizerController.spectrumSink.reset()
    }

    public func seek(to time: TimeInterval) {
        let clamped = max(0, time)
        guard isCurrentItemReady else {
            pendingSeekTime = clamped
            return
        }
        let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    public func applyEqualizer(_ settings: EqualizerSettings) {
        equalizerController.update(settings: settings)
        if settings.pitchShift != lastAppliedEQPitchShift {
            lastAppliedEQPitchShift = settings.pitchShift
            desiredPitchShift = settings.pitchShift
            settings.pitchShift.apply(to: timePitchUnit, playbackRate: desiredPlaybackRate)
            equalizerController.updatePitchShift(settings.pitchShift)
        }
        updateAudioTapAttachment(allowDetachOnActiveItem: true)
    }

    public func setTrackReplayGainDB(_ db: Double) {
        equalizerController.updateTrackReplayGainDB(db)
        updateAudioTapAttachment(allowDetachOnActiveItem: false)
    }

    public func setSpectrumEnabled(_ enabled: Bool) {
        equalizerController.setSpectrumEnabled(enabled)
        // Never detach an already-playing item's audioMix when hibernating spectrum in background;
        // RealtimeBoolFlag already bypasses FFT with zero CoreAudio graph rebuild glitches.
        updateAudioTapAttachment(allowDetachOnActiveItem: false)
    }

    public func readSpectrumBands() -> [Float] {
        equalizerController.spectrumSink.snapshot()
    }

    public func readVisualizerSnapshot() -> AudioVisualizerSnapshot {
        equalizerController.spectrumSink.snapshotFull()
    }

    private func updateAudioTapAttachment(allowDetachOnActiveItem: Bool) {
        if let queuedItem = preloadedEntry?.item {
            if !equalizerController.needsAudioTap {
                queuedItem.audioMix = nil
            } else if queuedItem.audioMix == nil {
                let controller = equalizerController
                Task(priority: .utility) { [weak self, weak queuedItem] in
                    guard let queuedItem else { return }
                    let mix = await controller.makeAudioMix(for: queuedItem.asset)
                    await MainActor.run { [weak self, weak queuedItem] in
                        guard let self,
                              let queuedItem,
                              self.preloadedEntry?.item === queuedItem,
                              self.equalizerController.needsAudioTap else { return }
                        queuedItem.audioMix = mix
                    }
                }
            }
        }
        guard let item = activeItem ?? player.currentItem else { return }
        if !equalizerController.needsAudioTap {
            equalizerAttachTask?.cancel()
            equalizerAttachTask = nil
            equalizerAttachingItem = nil
            if allowDetachOnActiveItem {
                item.audioMix = nil
            }
        } else if isCurrentItemReady {
            syncEqualizerMixIfNeeded(for: item)
        }
    }

    private func syncEqualizerMixIfNeeded(for item: AVPlayerItem) {
        guard equalizerController.needsAudioTap else {
            item.audioMix = nil
            return
        }
        guard item.audioMix == nil else { return }
        if equalizerAttachTask != nil && equalizerAttachingItem === item {
            // Avoid cancelling and thrashing an in-flight audioMix attachment while dragging EQ sliders.
            return
        }
        equalizerAttachTask?.cancel()
        equalizerAttachingItem = item
        let controller = equalizerController
        equalizerAttachTask = Task { @MainActor [weak self, weak item] in
            guard let item else { return }
            let mix = await controller.makeAudioMix(for: item.asset)
            guard !Task.isCancelled, let self, self.activeItem === item else { return }
            self.equalizerAttachTask = nil
            self.equalizerAttachingItem = nil
            if self.equalizerController.needsAudioTap {
                item.audioMix = mix
            } else {
                item.audioMix = nil
            }
        }
    }

    public func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {
        #if os(iOS)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: rate
        ]
        if let album = track.album {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if duration.isFinite && duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        if let url = track.artworkURL, !offlineMode || url.isFileURL {
            if cachedArtworkURL == url, let art = cachedArtwork {
                info[MPMediaItemPropertyArtwork] = art
            } else {
                loadArtwork(url: url, baseInfo: info)
            }
        } else {
            artworkTask?.cancel()
            artworkTask = nil
            cachedArtworkURL = nil
            cachedArtwork = nil
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        #endif
    }

    private func installTimeObserver() {
        timeObserver = Self.makePeriodicTimeObserver(for: player, owner: self)
    }

    private func handlePeriodicTimeTick(_ secs: TimeInterval) {
        guard isCurrentItemReady,
              pendingSeekTime == nil,
              player.currentItem === activeItem else { return }
        onTimeUpdate?(secs)
    }

    private func cleanupItemObservers() {
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let failObserver {
            NotificationCenter.default.removeObserver(failObserver)
            self.failObserver = nil
        }
    }

    private func configureAudioSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        applyAudioSessionCategory(session)
        refreshOutputLatency()
        let observers = Self.makeAudioSessionObservers(session: session, owner: self)
        interruptionObserver = observers.interruption
        routeObserver = observers.route
        #endif
    }

    #if os(iOS)
    private func applyAudioSessionCategory(_ session: AVAudioSession = AVAudioSession.sharedInstance()) {
        let options: AVAudioSession.CategoryOptions = mixWithOtherApps ? [.mixWithOthers] : []
        try? session.setCategory(.playback, mode: .default, options: options)
    }
    #endif

    public func setMixWithOtherApps(_ enabled: Bool) {
        guard mixWithOtherApps != enabled else { return }
        mixWithOtherApps = enabled
        #if os(iOS)
        applyAudioSessionCategory()
        #endif
    }

    public func setCacheWhilePlayingEnabled(_ enabled: Bool) {
        cacheWhilePlayingEnabled = enabled
    }

    #if os(iOS)
    private nonisolated static func hasExternalHeadphoneOutput(in route: AVAudioSessionRouteDescription) -> Bool {
        let externalPorts: Set<AVAudioSession.Port> = [
            .headphones,
            .bluetoothA2DP,
            .bluetoothHFP,
            .bluetoothLE,
            .usbAudio,
            .carAudio
        ]
        return route.outputs.contains { externalPorts.contains($0.portType) }
    }
    #endif

    public func setRoutePolicy(_ policy: AudioRoutePolicy) {
        routePolicy = policy
    }

    private func configureRemoteCommands() {
        #if os(iOS)
        let center = MPRemoteCommandCenter.shared()
        center.likeCommand.isEnabled = false
        center.likeCommand.localizedTitle = "我喜欢"
        center.likeCommand.localizedShortTitle = "喜欢"
        remoteCommandTargets = Self.installRemoteCommandTargets(center: center, owner: self)
        #endif
    }

    public func setLikeCommandState(isEnabled: Bool, isActive: Bool) {
        #if os(iOS)
        let cmd = MPRemoteCommandCenter.shared().likeCommand
        cmd.isEnabled = isEnabled
        cmd.isActive = isEnabled ? isActive : false
        #endif
    }

    #if os(iOS)
    private func loadArtwork(url: URL, baseInfo: [String: Any]) {
        artworkTask?.cancel()
        cachedArtworkURL = url
        artworkTask = Task { [weak self] in
            guard let artwork = await Self.fetchMediaItemArtwork(from: url),
                  !Task.isCancelled else { return }
            guard let self, self.cachedArtworkURL == url else { return }
            self.cachedArtwork = artwork
            var updated = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? baseInfo
            updated[MPMediaItemPropertyArtwork] = artwork
            MPNowPlayingInfoCenter.default().nowPlayingInfo = updated
        }
    }
    #endif

    // MARK: - Nonisolated Objective-C Block Factories (Prevents Swift 6 SE-0423 MainActor Thunk Traps)

    private nonisolated static func makeItemObservers(
        for item: AVPlayerItem,
        owner: AVAudioPlayerBackend
    ) -> (
        statusObservation: NSKeyValueObservation,
        endObserver: NSObjectProtocol,
        failObserver: NSObjectProtocol
    ) {
        // AVFoundation fires AVPlayerItem.status KVO on an internal background queue;
        // forming this closure in a `nonisolated` context prevents Swift 6 from injecting a MainActor assertion.
        let statusObservation = item.observe(\.status, options: [.new]) { [weak owner] observedItem, _ in
            Task { @MainActor [weak owner] in
                guard let owner, owner.activeItem === observedItem else { return }
                owner.handleObservedStatus(for: observedItem)
            }
        }

        let endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak owner, weak item] _ in
            Task { @MainActor [weak owner, weak item] in
                guard let owner, let item, owner.activeItem === item else { return }
                owner.onDidPlayToEnd?()
            }
        }

        let failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak owner, weak item] note in
            let err = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription ?? "播放中断"
            Task { @MainActor [weak owner, weak item] in
                guard let owner, let item, owner.activeItem === item else { return }
                owner.onPlaybackFailed?(LogRedactor.redact(err))
            }
        }

        return (statusObservation, endObserver, failObserver)
    }

    private nonisolated static func makePeriodicTimeObserver(
        for player: AVPlayer,
        owner: AVAudioPlayerBackend
    ) -> Any {
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        return player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak owner] cmTime in
            let secs = cmTime.seconds
            guard secs.isFinite else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    owner?.handlePeriodicTimeTick(secs)
                }
            } else {
                Task { @MainActor [weak owner] in
                    owner?.handlePeriodicTimeTick(secs)
                }
            }
        }
    }

    #if os(iOS)
    private nonisolated static func makeAudioSessionObservers(
        session: AVAudioSession,
        owner: AVAudioPlayerBackend
    ) -> (interruption: NSObjectProtocol, route: NSObjectProtocol) {
        let interruption = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak owner] note in
            guard let typeVal = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
            let optionsVal = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsVal).contains(.shouldResume)
            Task { @MainActor [weak owner] in
                guard let owner else { return }
                switch type {
                case .began:
                    owner.onRemoteCommand?(.pause)
                case .ended:
                    if shouldResume {
                        owner.onRemoteCommand?(.play)
                    }
                @unknown default:
                    break
                }
            }
        }

        let route = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak owner] note in
            guard let reasonVal = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonVal) else { return }
            let prevRoute = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
            let hadExternal = prevRoute.map { Self.hasExternalHeadphoneOutput(in: $0) } ?? false
            let hasExternal = Self.hasExternalHeadphoneOutput(in: session.currentRoute)
            Task { @MainActor [weak owner] in
                guard let owner else { return }
                owner.refreshOutputLatency()
                switch reason {
                case .oldDeviceUnavailable:
                    if owner.routePolicy.pauseOnHeadphonesDisconnect && (prevRoute == nil || (hadExternal && !hasExternal)) {
                        owner.onRemoteCommand?(.headphoneDisconnected)
                    }
                case .newDeviceAvailable:
                    if owner.routePolicy.resumeOnHeadphonesConnect && !hadExternal && hasExternal {
                        owner.onRemoteCommand?(.resumeIfPaused)
                    }
                default:
                    break
                }
            }
        }

        return (interruption, route)
    }

    private nonisolated static func installRemoteCommandTargets(
        center: MPRemoteCommandCenter,
        owner: AVAudioPlayerBackend
    ) -> [(MPRemoteCommand, Any)] {
        var targets: [(MPRemoteCommand, Any)] = []
        targets.append((center.playCommand, center.playCommand.addTarget { [weak owner] _ in
            Task { @MainActor [weak owner] in owner?.onRemoteCommand?(.play) }
            return .success
        }))
        targets.append((center.pauseCommand, center.pauseCommand.addTarget { [weak owner] _ in
            Task { @MainActor [weak owner] in owner?.onRemoteCommand?(.pause) }
            return .success
        }))
        targets.append((center.togglePlayPauseCommand, center.togglePlayPauseCommand.addTarget { [weak owner] _ in
            Task { @MainActor [weak owner] in owner?.onRemoteCommand?(.togglePlayPause) }
            return .success
        }))
        targets.append((center.nextTrackCommand, center.nextTrackCommand.addTarget { [weak owner] _ in
            Task { @MainActor [weak owner] in owner?.onRemoteCommand?(.next) }
            return .success
        }))
        targets.append((center.previousTrackCommand, center.previousTrackCommand.addTarget { [weak owner] _ in
            Task { @MainActor [weak owner] in owner?.onRemoteCommand?(.previous) }
            return .success
        }))
        targets.append((center.changePlaybackPositionCommand, center.changePlaybackPositionCommand.addTarget { [weak owner] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let pos = posEvent.positionTime
            Task { @MainActor [weak owner] in owner?.onRemoteCommand?(.seek(pos)) }
            return .success
        }))
        targets.append((center.likeCommand, center.likeCommand.addTarget { [weak owner] _ in
            Task { @MainActor [weak owner] in owner?.onRemoteCommand?(.toggleLike) }
            return .success
        }))
        return targets
    }

    private nonisolated static func fetchMediaItemArtwork(from url: URL) async -> MPMediaItemArtwork? {
        let data: Data?
        if url.isFileURL {
            data = try? Data(contentsOf: url)
        } else {
            data = (try? await URLSession.shared.data(from: url))?.0
        }
        guard let data,
              !Task.isCancelled,
              let image = UIImage(data: data),
              image.size.width > 0,
              image.size.height > 0 else {
            return nil
        }
        // MPNowPlayingInfoCenter invokes this requestHandler on a background XPC artwork-resizing queue;
        // creating MPMediaItemArtwork in a `nonisolated` function avoids Swift 6 MainActor thunk traps.
        return MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
    #endif
}
