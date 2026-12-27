import Foundation
import MusicCore
import Network
import Observation
import SwiftData

public enum MenuBarLabelFormatter {
    public static func statusTitle(
        track: Track?,
        isPlaying: Bool,
        activeLyricLine: String?,
        showLyricsInMenuBar: Bool,
        maxLength: Int = 20
    ) -> String {
        guard let track else { return "" }
        let raw: String
        if showLyricsInMenuBar,
           isPlaying,
           let lyric = activeLyricLine?.trimmingCharacters(in: .whitespacesAndNewlines),
           !lyric.isEmpty {
            raw = lyric
        } else {
            let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            raw = artist.isEmpty ? track.title : "\(track.title) - \(artist)"
        }
        let cleaned = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard maxLength > 1, cleaned.count > maxLength else { return cleaned }
        return String(cleaned.prefix(maxLength - 1)) + "…"
    }

    public static func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

@Observable
@MainActor
public final class MacCompanionStore {
    public let modelContainer: ModelContainer
    public let libraryStore: LibraryStore
    public let pluginManager: PluginManager
    public let localLibraryManager: LocalLibraryManager
    public let remoteLibraryManager: RemoteLibraryManager
    public let streamCacheManager: StreamCacheManager
    public let lyricCacheStore: LyricCacheStore
    public let playerService: AudioPlayerService
    public let handoffBridge: MacLANHandoffBridge

    public var showLyricsInMenuBar: Bool = true
    public var statusMessage: String?
    public var searchQuery: String = ""
    public var searchResults: [Track] = []
    public var isSearching: Bool = false

    private let isInMemory: Bool
    private var bootstrapTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private static let eqSettingsKey = "com.hjz101.music.menubar.equalizerSettings"

    public init(inMemory: Bool = false, baseDirectory: URL? = nil, secretStore: (any SecretStore)? = nil) {
        let schema = Schema([
            InstalledPluginRecord.self,
            PluginSubscriptionRecord.self,
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            DailyListenRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self,
            DownloadedTrackRecord.self,
            LocalTrackRecord.self,
            LocalFolderRecord.self,
            RemoteSourceRecord.self
        ])
        let supportRoot: URL
        if let baseDirectory {
            supportRoot = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            supportRoot = appSupport.appendingPathComponent("MusicMenuBar", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: supportRoot, withIntermediateDirectories: true)

        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else {
            config = ModelConfiguration(
                schema: schema,
                url: supportRoot.appendingPathComponent("music-menubar.store")
            )
        }
        var fellBackToMemory = false
        do {
            self.modelContainer = try ModelContainer(for: schema, configurations: [config])
        } catch {
            fellBackToMemory = true
            self.modelContainer = try! ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
            )
        }

        let context = modelContainer.mainContext
        let secrets = secretStore ?? (inMemory ? InMemorySecretStore() : KeychainSecretStore(service: "com.hjz101.music.menubar.secrets"))
        let pluginsDir = supportRoot.appendingPathComponent("Plugins", isDirectory: true)
        let localArtDir = supportRoot.appendingPathComponent("LocalArtwork", isDirectory: true)
        let cacheDir = supportRoot.appendingPathComponent("StreamCache", isDirectory: true)
        let lyricCacheDir = supportRoot.appendingPathComponent("LyricCache", isDirectory: true)

        let libStore = LibraryStore(modelContext: context)
        let plugManager = PluginManager(modelContext: context, pluginsDirectory: pluginsDir, secretStore: secrets)
        let localManager = LocalLibraryManager(modelContext: context, artworkDirectory: localArtDir)
        let remoteManager = RemoteLibraryManager(modelContext: context, secretStore: secrets)
        let cacheManager = StreamCacheManager(directory: cacheDir, maxBytes: 512 * 1024 * 1024)
        let lrcCache = LyricCacheStore(directory: lyricCacheDir)

        let providerLookup: @MainActor (String) -> (any MusicSourceProvider)? = { sourceId in
            plugManager.playbackProvider(forSourceId: sourceId) ?? remoteManager.provider(forSourceId: sourceId)
        }

        self.isInMemory = inMemory
        self.libraryStore = libStore
        self.pluginManager = plugManager
        self.localLibraryManager = localManager
        self.remoteLibraryManager = remoteManager
        self.streamCacheManager = cacheManager
        self.lyricCacheStore = lrcCache
        self.handoffBridge = MacLANHandoffBridge(inMemory: inMemory)
        self.playerService = AudioPlayerService(
            backend: AVAudioPlayerBackend(streamCacheManager: cacheManager),
            playbackResolver: PlaybackResolver(preferExternalResolvers: true),
            originProviderLookup: providerLookup,
            resolversProvider: { plugManager.enabledMediaResolvers() },
            localMediaLookup: { track, quality in
                if track.sourceKind == .local {
                    return nil
                }
                localManager.releaseActiveScopedAccess()
                return cacheManager.completeCachedSource(for: track, quality: quality)
            },
            localTrackLookup: { track in
                try await localManager.resolveLocalMediaSource(for: track)
            },
            cachedMediaLookup: { track, quality in
                guard track.sourceKind != .local else { return nil }
                return cacheManager.completeCachedSource(for: track, quality: quality)
            },
            localLyricsLookup: { track, fileURL in
                if let fileURL {
                    return await LocalLibraryManager.readEmbeddedOrSiblingLyrics(from: fileURL)
                }
                if track.sourceKind == .local {
                    return await localManager.readLocalLyrics(for: track)
                }
                return nil
            },
            cacheKeyProvider: { track, quality in
                cacheManager.cacheKey(for: track, quality: quality)
            },
            onSnapshotChanged: { snapshot in
                libStore.savePlaybackSnapshot(snapshot)
            },
            onTrackStarted: { track in
                libStore.recordPlay(track)
            },
            onListenSecondsAccumulated: { track, secs in
                libStore.recordListenDuration(secs, for: track)
            }
        )
        self.playerService.lyricCacheStore = lrcCache
        if !inMemory,
           let data = UserDefaults.standard.data(forKey: Self.eqSettingsKey),
           let savedEQ = try? JSONDecoder().decode(EqualizerSettings.self, from: data) {
            self.playerService.equalizerSettings = savedEQ
        }
        if fellBackToMemory {
            self.statusMessage = "数据库初始化失败，已降级为临时内存模式（退出后改动不会保存）"
        }
        self.handoffBridge.onReceiveEnvelope = { [weak self] envelope in
            guard let self else {
                return HandoffStatusResponse(ok: false, message: "macOS 伴侣端未就绪")
            }
            return self.handleIncomingHandoffEnvelope(envelope)
        }
        self.handoffBridge.localDeviceInfoProvider = { [weak self] host, port in
            self?.makeLocalHandoffDeviceInfo(host: host, port: port)
        }
    }

    public func applyEqualizerPreset(_ preset: EqualizerPreset) {
        var updated = playerService.equalizerSettings
        let base = EqualizerSettings.preset(preset, enabled: preset != .flat)
        updated.preset = preset
        updated.isEnabled = preset != .flat
        updated.bandGainsDB = base.bandGainsDB
        updated.tenBandGainsDB = base.tenBandGainsDB
        playerService.equalizerSettings = updated
        if let data = try? JSONEncoder().encode(updated) {
            UserDefaults.standard.set(data, forKey: Self.eqSettingsKey)
        }
    }

    public var currentActiveLyricLine: String? {
        guard let doc = playerService.lyrics, !doc.lines.isEmpty else { return nil }
        guard let idx = doc.activeLineIndex(at: playerService.currentTime), doc.lines.indices.contains(idx) else {
            return nil
        }
        return doc.lines[idx].text
    }

    public var menuBarTitle: String {
        MenuBarLabelFormatter.statusTitle(
            track: playerService.currentTrack,
            isPlaying: playerService.status == .playing,
            activeLyricLine: currentActiveLyricLine,
            showLyricsInMenuBar: showLyricsInMenuBar
        )
    }

    public func bootstrapIfNeeded() async {
        if let existing = bootstrapTask {
            await existing.value
            return
        }
        let task = Task { @MainActor in
            await pluginManager.loadAllEnabledPlugins()
            await localLibraryManager.refreshFolders()
            if playerService.queue.isEmpty, let snapshot = libraryStore.loadPlaybackSnapshot() {
                playerService.restore(snapshot: snapshot)
            }
            if !isInMemory {
                handoffBridge.start()
            }
        }
        bootstrapTask = task
        await task.value
    }

    public func performSearch() {
        searchTask?.cancel()
        searchTask = nil
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            isSearching = false
            searchResults = []
            return
        }
        let providers = pluginManager.enabledCatalogProviders() + remoteLibraryManager.enabledSearchProviders()
        guard !providers.isEmpty else {
            isSearching = false
            statusMessage = "请先在「曲库与源」中导入目录插件"
            return
        }
        isSearching = true
        statusMessage = nil
        searchTask = Task { @MainActor in
            var merged: [Track] = []
            var seen = Set<String>()
            var errors: [String] = []

            await withTaskGroup(of: (String, Result<SearchPage, Error>).self) { group in
                for provider in providers {
                    let name = provider.displayName
                    group.addTask {
                        do {
                            let page = try await provider.search(query: trimmed, page: 1, type: .music)
                            return (name, .success(page))
                        } catch {
                            return (name, .failure(error))
                        }
                    }
                }
                for await (name, result) in group {
                    if Task.isCancelled { return }
                    switch result {
                    case .success(let page):
                        for track in page.tracks {
                            let key = "\(track.sourceId)::\(track.id)"
                            if seen.insert(key).inserted {
                                merged.append(track)
                            }
                        }
                    case .failure(let err):
                        errors.append("\(name): \(LogRedactor.redact(err.localizedDescription))")
                    }
                }
            }
            guard !Task.isCancelled else { return }
            searchResults = merged
            isSearching = false
            if merged.isEmpty && !errors.isEmpty {
                statusMessage = "搜索失败：\(errors.first ?? "")"
            }
        }
    }

    public func importPluginFile(url: URL) async {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let code = try String(contentsOf: url, encoding: .utf8)
            let record = try await pluginManager.importPlugin(code: code, sourceURL: nil)
            statusMessage = "已导入音源插件：\(record.name)"
        } catch {
            statusMessage = "导入插件失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    public func importPluginURL(_ urlString: String) async {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            statusMessage = "无效的插件订阅链接"
            return
        }
        do {
            let records = try await pluginManager.importFromURL(url)
            statusMessage = "已导入 \(records.count) 个音源插件"
        } catch {
            statusMessage = "URL 导入失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    public func importLocalAudio(urls: [URL]) async {
        var count = 0
        for url in urls {
            if (try? await localLibraryManager.importFile(url: url)) != nil {
                count += 1
            }
        }
        statusMessage = count > 0 ? "已导入 \(count) 首本地音频" : "未导入支持的音频文件"
    }

    public func importLocalFolder(url: URL) async {
        do {
            _ = try await localLibraryManager.importFolder(url: url)
            statusMessage = "已关联本地文件夹：\(url.lastPathComponent)"
        } catch {
            statusMessage = "关联文件夹失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    // MARK: - Cross-Device LAN Handoff Dispatch

    public func makeLocalHandoffDeviceInfo(host: String? = nil, port: UInt16? = nil) -> HandoffDeviceInfo {
        let current = playerService.currentTrack
        return HandoffDeviceInfo(
            deviceId: handoffBridge.deviceId,
            name: handoffBridge.localDeviceName,
            role: .macOS,
            host: host ?? handoffBridge.localAddress ?? "127.0.0.1",
            port: port ?? handoffBridge.boundPort ?? LANDeviceHandoffProtocol.defaultPort,
            nowPlayingTitle: current?.title,
            nowPlayingArtist: current?.artist,
            isPlaying: playerService.status == .playing
        )
    }

    @discardableResult
    public func handleIncomingHandoffEnvelope(_ envelope: HandoffEnvelope) -> HandoffStatusResponse {
        let expectedCode = handoffBridge.requirePairCode ? handoffBridge.pairCode : nil
        guard envelope.verifyPairCode(expected: expectedCode) else {
            return HandoffStatusResponse(
                ok: false,
                message: "配对码校验失败，请核对 Mac 菜单栏显示的 4 位配对码"
            )
        }

        switch envelope.command {
        case .ping, .requestStatus:
            return HandoffStatusResponse(
                ok: true,
                message: "macOS 伴侣端在线",
                device: makeLocalHandoffDeviceInfo(),
                positionSeconds: playerService.currentTime,
                durationSeconds: playerService.duration
            )

        case .handoffPlay(let track, let positionSeconds, let autoplay):
            let clampedPos = max(0, positionSeconds.isFinite ? positionSeconds : 0)
            let snapshot = PlaybackSnapshot(
                queue: [track],
                currentIndex: 0,
                playMode: playerService.playMode,
                positionSeconds: clampedPos,
                preferredQuality: playerService.preferredQuality
            )
            playerService.restore(snapshot: snapshot)
            if autoplay {
                playerService.togglePlayPause()
            }
            statusMessage = "已接力来自 \(envelope.senderName) 的「\(track.title)」"
            handoffBridge.recordIncomingEvent("接力播放「\(track.title)」")
            return HandoffStatusResponse(
                ok: true,
                message: "Mac 已接力「\(track.title)」",
                device: makeLocalHandoffDeviceInfo(),
                positionSeconds: clampedPos,
                durationSeconds: playerService.duration
            )

        case .togglePlayPause:
            playerService.togglePlayPause()
            handoffBridge.recordIncomingEvent("\(envelope.senderName) 遥控：播放/暂停")
            return HandoffStatusResponse(
                ok: true,
                message: "已切换播放状态",
                device: makeLocalHandoffDeviceInfo(),
                positionSeconds: playerService.currentTime,
                durationSeconds: playerService.duration
            )

        case .nextTrack:
            playerService.next()
            handoffBridge.recordIncomingEvent("\(envelope.senderName) 遥控：下一首")
            return HandoffStatusResponse(
                ok: true,
                message: "已切至下一首",
                device: makeLocalHandoffDeviceInfo(),
                positionSeconds: playerService.currentTime,
                durationSeconds: playerService.duration
            )

        case .previousTrack:
            playerService.previous()
            handoffBridge.recordIncomingEvent("\(envelope.senderName) 遥控：上一首")
            return HandoffStatusResponse(
                ok: true,
                message: "已切至上一首",
                device: makeLocalHandoffDeviceInfo(),
                positionSeconds: playerService.currentTime,
                durationSeconds: playerService.duration
            )

        case .seek(let seconds):
            let clamped = max(0, seconds.isFinite ? seconds : 0)
            playerService.seek(to: clamped)
            handoffBridge.recordIncomingEvent("\(envelope.senderName) 遥控：\(envelope.command.shortDescription)")
            return HandoffStatusResponse(
                ok: true,
                message: "已跳转播放进度",
                device: makeLocalHandoffDeviceInfo(),
                positionSeconds: playerService.currentTime,
                durationSeconds: playerService.duration
            )

        case .setVolume(let volume):
            let clamped = max(0, min(1, volume.isFinite ? volume : 1))
            playerService.setAlarmVolumeFactor(clamped)
            handoffBridge.recordIncomingEvent("\(envelope.senderName) 遥控：\(envelope.command.shortDescription)")
            return HandoffStatusResponse(
                ok: true,
                message: "已调整音量",
                device: makeLocalHandoffDeviceInfo(),
                positionSeconds: playerService.currentTime,
                durationSeconds: playerService.duration
            )
        }
    }

    public func handoffCurrentTrackToDevice(
        _ device: HandoffDeviceInfo,
        pairCodeOverride: String? = nil
    ) async {
        guard let track = playerService.currentTrack else {
            statusMessage = "当前没有正在播放的曲目可接力"
            return
        }
        let pos = max(0, playerService.currentTime)
        let result = await handoffBridge.sendCommand(
            .handoffPlay(track: track.sanitizedForPersistence(), positionSeconds: pos, autoplay: true),
            to: device,
            pairCodeOverride: pairCodeOverride
        )
        switch result {
        case .success(let resp):
            playerService.pause()
            statusMessage = resp.message.isEmpty ? "已接力至 \(device.name)" : resp.message
        case .failure(let error):
            statusMessage = "接力失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }
}

/// Bonjour + HTTP LAN Handoff bridge for the macOS Menu Bar companion (`_xinran-handoff._tcp`).
@Observable
@MainActor
public final class MacLANHandoffBridge {
    public let deviceId: String
    public let localDeviceName: String

    public private(set) var isRunning = false
    public private(set) var isBrowsing = false
    public private(set) var boundPort: UInt16?
    public private(set) var localAddress: String?
    public private(set) var discoveredDevices: [HandoffDeviceInfo] = []
    public private(set) var lastEventDescription: String?
    public private(set) var statusError: String?
    public private(set) var isSendingCommand = false

    public var requirePairCode: Bool {
        didSet {
            if !inMemory {
                UserDefaults.standard.set(requirePairCode, forKey: Self.requirePairCodeKey)
            }
            configBox.update(pairCode: pairCode, requirePairCode: requirePairCode)
        }
    }

    public var pairCode: String {
        didSet {
            let trimmed = pairCode.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed != pairCode {
                pairCode = trimmed
                return
            }
            if !inMemory {
                UserDefaults.standard.set(trimmed, forKey: Self.pairCodeKey)
            }
            configBox.update(pairCode: trimmed, requirePairCode: requirePairCode)
        }
    }

    public var onReceiveEnvelope: (@MainActor (HandoffEnvelope) -> HandoffStatusResponse)?
    public var localDeviceInfoProvider: (@MainActor (String?, UInt16?) -> HandoffDeviceInfo?)?

    public var localEndpointString: String? {
        guard isRunning, let host = localAddress, let port = boundPort else { return nil }
        return "\(host):\(port)"
    }

    private static let deviceIdKey = "com.hjz101.music.menubar.handoff.deviceId"
    private static let pairCodeKey = "com.hjz101.music.menubar.handoff.pairCode"
    private static let requirePairCodeKey = "com.hjz101.music.menubar.handoff.requirePairCode"

    private let inMemory: Bool
    private let queue = DispatchQueue(label: "com.hjz101.music.menubar.lan-handoff", qos: .userInitiated)
    private let configBox = ConfigBox()
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var generation: UInt64 = 0
    private var didFallbackToEphemeralPort = false

    private final class ConfigBox: @unchecked Sendable {
        private let lock = NSLock()
        private var pairCode: String = ""
        private var requirePairCode: Bool = false

        func update(pairCode: String, requirePairCode: Bool) {
            lock.withLock {
                self.pairCode = pairCode
                self.requirePairCode = requirePairCode
            }
        }

        func expectedPairCode() -> String? {
            lock.withLock { requirePairCode ? pairCode : nil }
        }
    }

    private final class BufferBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private var completed = false

        func append(_ chunk: Data) -> Data {
            lock.withLock {
                data.append(chunk)
                return data
            }
        }

        func currentData() -> Data {
            lock.withLock { data }
        }

        func markCompleted() -> Bool {
            lock.withLock {
                if completed { return false }
                completed = true
                return true
            }
        }
    }

    public init(inMemory: Bool = false) {
        self.inMemory = inMemory
        self.localDeviceName = Host.current().localizedName ?? "Mac"

        if inMemory {
            self.deviceId = UUID().uuidString
            self.pairCode = "1234"
            self.requirePairCode = false
        } else {
            let defaults = UserDefaults.standard
            if let existing = defaults.string(forKey: Self.deviceIdKey), !existing.isEmpty {
                self.deviceId = existing
            } else {
                let generated = UUID().uuidString
                defaults.set(generated, forKey: Self.deviceIdKey)
                self.deviceId = generated
            }
            let stored = defaults.string(forKey: Self.pairCodeKey) ?? LANDeviceHandoffProtocol.generatePairCode()
            defaults.set(stored, forKey: Self.pairCodeKey)
            self.pairCode = stored
            self.requirePairCode = defaults.bool(forKey: Self.requirePairCodeKey)
        }
        self.configBox.update(pairCode: self.pairCode, requirePairCode: self.requirePairCode)
        self.localAddress = LANDeviceHandoffProtocol.resolveLocalWiFiIPv4Address()
    }

    public func regeneratePairCode() {
        pairCode = LANDeviceHandoffProtocol.generatePairCode()
    }

    public func recordIncomingEvent(_ description: String) {
        lastEventDescription = description
    }

    public func start() {
        if isRunning && isBrowsing {
            refreshDiscovery()
            return
        }
        stop()
        didFallbackToEphemeralPort = false
        statusError = nil
        localAddress = LANDeviceHandoffProtocol.resolveLocalWiFiIPv4Address()
        startListener(port: NWEndpoint.Port(rawValue: LANDeviceHandoffProtocol.defaultPort))
        startBrowser()
    }

    public func stop() {
        generation &+= 1
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil

        browser?.stateUpdateHandler = nil
        browser?.browseResultsChangedHandler = nil
        browser?.cancel()
        browser = nil

        for conn in activeConnections.values {
            conn.cancel()
        }
        activeConnections.removeAll()
        isRunning = false
        isBrowsing = false
        boundPort = nil
    }

    public func refreshDiscovery() {
        localAddress = LANDeviceHandoffProtocol.resolveLocalWiFiIPv4Address()
        let peers = discoveredDevices
        Task { @MainActor [weak self] in
            guard let self else { return }
            for peer in peers {
                _ = await self.sendCommand(.requestStatus, to: peer)
            }
        }
    }

    public func sendCommand(
        _ command: HandoffCommand,
        to device: HandoffDeviceInfo,
        pairCodeOverride: String? = nil
    ) async -> Result<HandoffStatusResponse, Error> {
        await sendCommand(command, toHost: device.host, port: device.port, pairCodeOverride: pairCodeOverride)
    }

    public func sendCommand(
        _ command: HandoffCommand,
        toManualEndpoint rawEndpoint: String,
        pairCodeOverride: String? = nil
    ) async -> Result<HandoffStatusResponse, Error> {
        guard let parsed = LANDeviceHandoffProtocol.parseManualEndpoint(rawEndpoint) else {
            return .failure(NSError(
                domain: "MacLANHandoffBridge",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "请输入有效的局域网 IP:端口（如 192.168.1.12:8197）"]
            ))
        }
        return await sendCommand(command, toHost: parsed.host, port: parsed.port, pairCodeOverride: pairCodeOverride)
    }

    public func sendCommand(
        _ command: HandoffCommand,
        toHost host: String,
        port: UInt16,
        pairCodeOverride: String? = nil
    ) async -> Result<HandoffStatusResponse, Error> {
        guard WiFiTransferPolicy.isPrivateLANHost(host) else {
            return .failure(NSError(
                domain: "MacLANHandoffBridge",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "仅允许连接同一私有局域网内的设备"]
            ))
        }

        let effectivePairCode: String? = {
            if let override = pairCodeOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
                return override
            }
            return requirePairCode ? pairCode : nil
        }()

        let envelope = HandoffEnvelope(
            senderDeviceId: deviceId,
            senderName: localDeviceName,
            senderRole: .macOS,
            pairCode: effectivePairCode,
            command: command
        )

        let hostPart = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        guard let url = URL(string: "http://\(hostPart):\(port)\(LANDeviceHandoffProtocol.apiPath)") else {
            return .failure(NSError(
                domain: "MacLANHandoffBridge",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "无效的目标地址"]
            ))
        }

        isSendingCommand = true
        defer { isSendingCommand = false }

        do {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 5.0
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try LANDeviceHandoffProtocol.encodeEnvelope(envelope)

            let (data, _) = try await URLSession.shared.data(for: request)
            let decoded = try LANDeviceHandoffProtocol.decodeResponse(from: data)
            if let remote = decoded.device, remote.deviceId != deviceId {
                upsertDiscoveredDevice(remote)
            }
            if decoded.ok {
                statusError = nil
                if command != .ping && command != .requestStatus {
                    lastEventDescription = "\(command.shortDescription) · 已发送"
                }
                return .success(decoded)
            } else {
                statusError = decoded.message
                return .failure(NSError(
                    domain: "MacLANHandoffBridge",
                    code: 4,
                    userInfo: [NSLocalizedDescriptionKey: decoded.message]
                ))
            }
        } catch {
            statusError = error.localizedDescription
            return .failure(error)
        }
    }

    // MARK: - NWListener & NWBrowser

    private func startListener(port: NWEndpoint.Port?) {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.acceptLocalOnly = true

        do {
            let created = try NWListener(using: params, on: port ?? .any)
            created.service = NWListener.Service(
                name: localDeviceName,
                type: LANDeviceHandoffProtocol.bonjourServiceType
            )
            attachListener(created)
        } catch {
            if !didFallbackToEphemeralPort && port != nil {
                didFallbackToEphemeralPort = true
                startListener(port: nil)
            } else {
                statusError = "接力服务启动失败：\(error.localizedDescription)"
            }
        }
    }

    private func attachListener(_ created: NWListener) {
        let currentGen = generation
        listener = created

        created.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, self.listener === created, self.generation == currentGen else { return }
                switch state {
                case .ready:
                    self.boundPort = created.port?.rawValue
                    self.localAddress = LANDeviceHandoffProtocol.resolveLocalWiFiIPv4Address()
                    self.isRunning = true
                    self.statusError = nil
                case .failed(let error):
                    if !self.isRunning && !self.didFallbackToEphemeralPort {
                        self.didFallbackToEphemeralPort = true
                        created.stateUpdateHandler = nil
                        created.newConnectionHandler = nil
                        created.cancel()
                        self.listener = nil
                        self.startListener(port: nil)
                    } else {
                        self.statusError = "接力监听失败：\(error.localizedDescription)"
                        self.isRunning = false
                    }
                case .cancelled:
                    self.isRunning = false
                    self.boundPort = nil
                default:
                    break
                }
            }
        }

        created.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in
                guard let self, self.listener === created, self.generation == currentGen else {
                    connection.cancel()
                    return
                }
                self.acceptConnection(connection, gen: currentGen)
            }
        }

        created.start(queue: queue)
    }

    private func acceptConnection(_ connection: NWConnection, gen: UInt64) {
        if case .hostPort(let host, _) = connection.endpoint,
           !WiFiTransferPolicy.isPrivateLANHost("\(host)") {
            connection.cancel()
            return
        }
        guard activeConnections.count < 12 else {
            connection.cancel()
            return
        }

        let connId = ObjectIdentifier(connection)
        let buffer = BufferBox()
        activeConnections[connId] = connection

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                _ = buffer.markCompleted()
                Task { @MainActor [weak self] in
                    self?.activeConnections.removeValue(forKey: connId)
                }
            default:
                break
            }
        }

        connection.start(queue: queue)
        receiveRequest(on: connection, buffer: buffer, gen: gen)
    }

    private nonisolated func receiveRequest(
        on connection: NWConnection,
        buffer: BufferBox,
        gen: UInt64
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            let combined = (data.map { $0.isEmpty ? buffer.currentData() : buffer.append($0) }) ?? buffer.currentData()

            if let frame = LANDeviceHandoffProtocol.parseHTTPRequestFrame(from: combined) {
                self.processFrame(frame, on: connection, buffer: buffer, gen: gen)
                return
            }

            if combined.count > LANDeviceHandoffProtocol.maxPayloadBytes + WiFiTransferPolicy.maxHeaderBytes || isComplete {
                let errBytes = WiFiHTTPResponseBuilder.json(status: 400, reason: "Bad Request", ok: false, message: "无效请求")
                self.sendAndClose(connection, buffer: buffer, data: errBytes)
                return
            }
            self.receiveRequest(on: connection, buffer: buffer, gen: gen)
        }
    }

    private nonisolated func processFrame(
        _ frame: HandoffHTTPFrame,
        on connection: NWConnection,
        buffer: BufferBox,
        gen: UInt64
    ) {
        guard WiFiTransferPolicy.isAllowedHostHeader(frame.head.headers["host"], expectedPort: nil),
              WiFiTransferPolicy.isAllowedOriginAndFetchSite(
                  origin: frame.head.headers["origin"],
                  secFetchSite: frame.head.headers["sec-fetch-site"]
              ) else {
            sendAndClose(connection, buffer: buffer, data: WiFiHTTPResponseBuilder.json(status: 403, reason: "Forbidden", ok: false, message: "已拒绝非局域网请求"))
            return
        }
        guard frame.head.method == "POST", frame.head.path == LANDeviceHandoffProtocol.apiPath else {
            sendAndClose(connection, buffer: buffer, data: WiFiHTTPResponseBuilder.json(status: 404, reason: "Not Found", ok: false, message: "接口不存在"))
            return
        }
        guard let envelope = try? LANDeviceHandoffProtocol.decodeEnvelope(from: frame.body) else {
            sendAndClose(connection, buffer: buffer, data: WiFiHTTPResponseBuilder.json(status: 400, reason: "Bad Request", ok: false, message: "无效的接力 JSON"))
            return
        }
        let expected = configBox.expectedPairCode()
        guard envelope.verifyPairCode(expected: expected) else {
            let unauth = HandoffStatusResponse(ok: false, message: "配对码错误")
            let raw = (try? LANDeviceHandoffProtocol.buildHTTPResponse(status: 401, reason: "Unauthorized", response: unauth))
                ?? WiFiHTTPResponseBuilder.json(status: 401, reason: "Unauthorized", ok: false, message: "配对码错误")
            sendAndClose(connection, buffer: buffer, data: raw)
            return
        }

        Task { @MainActor [weak self] in
            guard let self, self.generation == gen else {
                connection.cancel()
                return
            }
            let response: HandoffStatusResponse
            if let handler = self.onReceiveEnvelope {
                response = handler(envelope)
            } else {
                let device = self.localDeviceInfoProvider?(self.localAddress, self.boundPort)
                response = HandoffStatusResponse(ok: true, message: "已接收", device: device)
            }
            let raw = (try? LANDeviceHandoffProtocol.buildHTTPResponse(response: response))
                ?? WiFiHTTPResponseBuilder.json(status: 200, reason: "OK", ok: response.ok, message: response.message)
            self.queue.async {
                self.sendAndClose(connection, buffer: buffer, data: raw)
            }
        }
    }

    private func startBrowser() {
        let currentGen = generation
        let descriptor = NWBrowser.Descriptor.bonjour(
            type: LANDeviceHandoffProtocol.bonjourServiceType,
            domain: nil
        )
        let params = NWParameters()
        params.includePeerToPeer = true
        let created = NWBrowser(for: descriptor, using: params)
        browser = created

        created.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, self.browser === created, self.generation == currentGen else { return }
                switch state {
                case .ready:
                    self.isBrowsing = true
                case .failed(let error):
                    self.isBrowsing = false
                    self.statusError = "局域网设备发现失败：\(error.localizedDescription)"
                case .cancelled:
                    self.isBrowsing = false
                default:
                    break
                }
            }
        }

        created.browseResultsChangedHandler = { [weak self] results, _ in
            let endpoints = results.map(\.endpoint)
            Task { @MainActor [weak self] in
                guard let self, self.browser === created, self.generation == currentGen else { return }
                self.probeEndpoints(endpoints, gen: currentGen)
            }
        }

        created.start(queue: queue)
    }

    private func probeEndpoints(_ endpoints: [NWEndpoint], gen: UInt64) {
        let envelope = HandoffEnvelope(
            senderDeviceId: deviceId,
            senderName: localDeviceName,
            senderRole: .macOS,
            pairCode: requirePairCode ? pairCode : nil,
            command: .requestStatus
        )
        guard let requestData = try? LANDeviceHandoffProtocol.buildHTTPPostRequest(
            envelope: envelope,
            host: "localhost",
            port: LANDeviceHandoffProtocol.defaultPort
        ) else {
            return
        }

        for endpoint in endpoints {
            let conn = NWConnection(to: endpoint, using: .tcp)
            let probeBuf = BufferBox()
            conn.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    conn.send(content: requestData, completion: .contentProcessed { [weak self] _ in
                        self?.receiveProbe(on: conn, buffer: probeBuf, gen: gen)
                    })
                case .failed, .cancelled:
                    _ = probeBuf.markCompleted()
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 4.0) {
                if probeBuf.markCompleted() {
                    conn.cancel()
                }
            }
        }
    }

    private nonisolated func receiveProbe(on connection: NWConnection, buffer: BufferBox, gen: UInt64) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            let combined = (data.map { $0.isEmpty ? buffer.currentData() : buffer.append($0) }) ?? buffer.currentData()
            if let parsed = LANDeviceHandoffProtocol.parseHTTPResponseBody(from: combined),
               let status = try? LANDeviceHandoffProtocol.decodeResponse(from: parsed.body),
               let remote = status.device {
                let resolvedHost: String? = {
                    if case .hostPort(let h, _) = connection.currentPath?.remoteEndpoint {
                        let raw = "\(h)".components(separatedBy: "%").first ?? "\(h)"
                        return WiFiTransferPolicy.isPrivateLANHost(raw) ? raw : nil
                    }
                    return nil
                }()
                let finalHost = WiFiTransferPolicy.isPrivateLANHost(remote.host) && remote.host != "127.0.0.1"
                    ? remote.host
                    : (resolvedHost ?? remote.host)
                let normalized = HandoffDeviceInfo(
                    deviceId: remote.deviceId,
                    name: remote.name,
                    role: remote.role,
                    host: finalHost,
                    port: remote.port,
                    nowPlayingTitle: remote.nowPlayingTitle,
                    nowPlayingArtist: remote.nowPlayingArtist,
                    isPlaying: remote.isPlaying
                )
                _ = buffer.markCompleted()
                connection.cancel()
                Task { @MainActor [weak self] in
                    guard let self, self.generation == gen, normalized.deviceId != self.deviceId else { return }
                    self.upsertDiscoveredDevice(normalized)
                }
                return
            }
            if isComplete || combined.count > LANDeviceHandoffProtocol.maxPayloadBytes {
                _ = buffer.markCompleted()
                connection.cancel()
                return
            }
            self.receiveProbe(on: connection, buffer: buffer, gen: gen)
        }
    }

    private func upsertDiscoveredDevice(_ device: HandoffDeviceInfo) {
        if let idx = discoveredDevices.firstIndex(where: { $0.deviceId == device.deviceId }) {
            discoveredDevices[idx] = device
        } else {
            discoveredDevices.append(device)
            discoveredDevices.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private nonisolated func sendAndClose(_ connection: NWConnection, buffer: BufferBox, data: Data) {
        _ = buffer.markCompleted()
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
