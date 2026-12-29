import MusicCore
import SwiftUI
import UIKit

struct IncrementalCloudSyncSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var store: IncrementalCloudSyncStore
    @State private var bearerTokenInput: String = ""
    @State private var showBearerToken = false
    @State private var passphraseInput: String = ""
    @State private var showPassphrase = false
    @State private var showWorkerGuide = false
    @State private var statusBanner: String?
    @State private var errorBanner: String?
    @State private var copiedGuideToast = false

    init(store: IncrementalCloudSyncStore = .shared) {
        self._store = State(initialValue: store)
    }

    private var webDAVSources: [RemoteSourceRecord] {
        env.remoteLibraryManager.sources.filter { $0.kind == .webdav }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.14
                )

                List {
                    if let handoff = store.latestOtherDevicePlayback {
                        liveHandoffSection(handoff)
                    }

                    syncActionAndDiffSection
                    transportConfigSection
                    encryptionAndAutoSyncSection
                    cloudflareGuideSection

                    if let statusBanner {
                        Section {
                            Label(statusBanner, systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentMint)
                                .listRowBackground(AppTheme.surfaceRow)
                        }
                    }

                    if let errorText = errorBanner ?? store.lastError {
                        Section {
                            Label(errorText, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentRose)
                                .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
                .scrollDismissesKeyboard(.immediately)
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("跨设备增量云同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onDisappear { env.editingCloudSettings = false }
            .onAppear {
                env.editingCloudSettings = true
                if store.webdavSourceId.isEmpty, let first = webDAVSources.first {
                    store.webdavSourceId = first.sourceId
                }
                bearerTokenInput = store.loadCustomServerToken()
                passphraseInput = store.loadEncryptionPassphrase()
            }
        }
    }

    // MARK: - Live Handoff Card

    @ViewBuilder
    private func liveHandoffSection(_ handoff: LivePlaybackHandoffState) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "airplayaudio")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(AppTheme.primaryGradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("从其他设备继续播放")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("来自 \(handoff.deviceName) · \(handoff.updatedAt.formatted(.relative(presentation: .named)))")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                    }

                    Spacer()

                    GlassBadge(
                        text: handoff.isPlaying ? "播放中 \(handoff.formattedPosition)" : "已暂停 \(handoff.formattedPosition)",
                        tint: handoff.isPlaying ? AppTheme.accentMint : AppTheme.accentSecondary
                    )
                }

                HStack(spacing: 12) {
                    AsyncImage(url: AppExperienceModesStore.shared.pureOfflineModeEnabled ? nil : handoff.track.artworkURL) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        default:
                            ZStack {
                                AppTheme.surfacePill
                                Image(systemName: "music.note")
                                    .foregroundStyle(AppTheme.accentPrimary)
                            }
                        }
                    }
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(handoff.track.title)
                            .font(.headline)
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                        Text(handoff.track.artist)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                        Text("精确进度：\(handoff.formattedPosition)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    Button {
                        resumeFromOtherDevice(handoff)
                    } label: {
                        Label("立即从 \(handoff.formattedPosition) 接着听", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.accentPrimary)

                    Button("忽略") {
                        store.dismissOtherDevicePlayback()
                    }
                    .buttonStyle(.bordered)
                    .tint(AppTheme.textSecondary)
                }
            }
            .padding(.vertical, 6)
            .listRowBackground(AppTheme.surfaceRowActive)
        }
    }

    // MARK: - Sync Action & CRDT Diff Summary

    private var syncActionAndDiffSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("CRDT 无冲突状态", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    GlassBadge(
                        text: store.transportMode.displayName,
                        tint: store.transportMode == .webdav ? AppTheme.accentSecondary : AppTheme.accentLavender
                    )
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    statPill("红心收藏", value: "\(store.localState.activeFavoritesCount) 首")
                    statPill("本地歌单", value: "\(store.localState.activePlaylistsCount) 个")
                    statPill("同步设置项", value: "\(store.localState.activeSettingsCount) 项")
                    statPill("墓碑保留", value: "\(store.localState.deletedFavoritesCount) 条")
                }

                if let summary = store.lastMergeSummary {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.caption)
                            .foregroundStyle(AppTheme.accentMint)
                        Text("最近差异：\(summary)")
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                HStack {
                    Text("本机：\(store.deviceName) (\(String(store.deviceId.prefix(6))))")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textTertiary)
                    Spacer()
                    if let lastSync = store.lastSyncDate {
                        Text("上次同步：\(lastSync.formatted(.relative(presentation: .named)))")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textTertiary)
                    } else {
                        Text("尚未同步")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                }

                Button {
                    Task { await runBidirectionalSync() }
                } label: {
                    HStack {
                        if store.isSyncing {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text(store.isSyncing ? "正在增量合并与同步…" : "立即增量同步")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accentPrimary)
                .disabled(store.isSyncing)

                HStack(spacing: 10) {
                    Button {
                        Task { await pushCurrentPlaybackOnly() }
                    } label: {
                        Label("推送当前进度", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isSyncing || env.playerService.currentTrack == nil)

                    Button {
                        Task { await pullRemotePlaybackOnly() }
                    } label: {
                        Label("检查设备接力", systemImage: "laptopcomputer.and.iphone")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isSyncing)
                }
            }
            .padding(.vertical, 4)
            .listRowBackground(AppTheme.surfaceRow)
        }
    }

    private func statPill(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
            Spacer()
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(AppTheme.textPrimary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Transport Switcher & Config

    private var transportConfigSection: some View {
        Section {
            Picker("同步通道", selection: $store.transportMode) {
                Text("WebDAV 零服务器模式").tag(IncrementalCloudSyncStore.SyncTransportMode.webdav)
                Text("自建 Sync Server").tag(IncrementalCloudSyncStore.SyncTransportMode.customServer)
            }
            .pickerStyle(.segmented)
            .listRowBackground(AppTheme.surfaceRow)

            if store.transportMode == .webdav {
                if webDAVSources.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("暂未配置 WebDAV 远程源")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("请先前往「音源」添加坚果云、Alist、Nextcloud 或 NAS 的 WebDAV 连接，无需自建服务器即可启用跨设备 CRDT 增量同步。")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(AppTheme.surfaceRow)
                } else {
                    Picker("WebDAV 源", selection: $store.webdavSourceId) {
                        ForEach(webDAVSources, id: \.sourceId) { source in
                            Text(source.name).tag(source.sourceId)
                        }
                    }
                    .listRowBackground(AppTheme.surfaceRow)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("远端目录：/\(IncrementalCloudSyncClient.webDAVSyncDirectory)/")
                            .font(.caption.monospaced())
                            .foregroundStyle(AppTheme.textSecondary)
                        Text("自动创建目录并增量读写 xinran-crdt-sync-v1.json 与 xinran-live-playback.json。")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                    .listRowBackground(AppTheme.surfaceRow)
                }
            } else {
                TextField("Sync Server 地址（如 https://sync.example.workers.dev）", text: $store.customServerURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.subheadline)
                    .listRowBackground(AppTheme.surfaceRow)

                HStack {
                    if showBearerToken {
                        TextField("Bearer Token（存入系统钥匙串）", text: $bearerTokenInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        SecureField("Bearer Token（存入系统钥匙串）", text: $bearerTokenInput)
                    }
                    Button {
                        showBearerToken.toggle()
                    } label: {
                        Image(systemName: showBearerToken ? "eye.slash" : "eye")
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(AppTheme.surfaceRow)
                .onChange(of: bearerTokenInput) { _, nextValue in
                    do { try store.saveCustomServerToken(nextValue) }
                    catch { errorBanner = "未能保存到系统钥匙串：\(error.localizedDescription)" }
                }

                Text("兼容 Cloudflare Worker 及任意实现 GET/PUT /v1/sync/state 与 /v1/sync/playback 的自建服务，令牌仅存于 Keychain。")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textTertiary)
                    .listRowBackground(AppTheme.surfaceRow)
            }
        } header: {
            Text("同步通道配置")
        }
    }

    // MARK: - E2E Encryption & Auto Sync

    private var encryptionAndAutoSyncSection: some View {
        Section {
            Toggle(isOn: $store.encryptionEnabled) {
                Label("端到端 AES-256-GCM 加密", systemImage: "lock.shield.fill")
                    .font(.subheadline.weight(.medium))
            }
            .tint(AppTheme.accentPrimary)
            .listRowBackground(AppTheme.surfaceRow)

            if store.encryptionEnabled {
                HStack {
                    if showPassphrase {
                        TextField("输入同步口令（所有设备保持一致）", text: $passphraseInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        SecureField("输入同步口令（所有设备保持一致）", text: $passphraseInput)
                    }
                    Button {
                        showPassphrase.toggle()
                    } label: {
                        Image(systemName: showPassphrase ? "eye.slash" : "eye")
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(AppTheme.surfaceRow)
                .onChange(of: passphraseInput) { _, nextValue in
                    do { try store.saveEncryptionPassphrase(nextValue) }
                    catch { errorBanner = "未能保存到系统钥匙串：\(error.localizedDescription)" }
                }
            }

            Toggle(isOn: $store.autoSyncEnabled) {
                Label("自动同步", systemImage: "clock.arrow.2.circlepath")
                    .font(.subheadline.weight(.medium))
            }
            .tint(AppTheme.accentPrimary)
            .listRowBackground(AppTheme.surfaceRow)

            if store.autoSyncEnabled {
                Picker("前台同步间隔", selection: $store.syncIntervalMinutes) {
                    Text("每 1 分钟").tag(1)
                    Text("每 5 分钟").tag(5)
                    Text("每 15 分钟").tag(15)
                    Text("每 30 分钟").tag(30)
                }
                .listRowBackground(AppTheme.surfaceRow)
            }
        } header: {
            Text("安全与自动同步")
        } footer: {
            if store.autoSyncEnabled {
                VStack(alignment: .leading, spacing: 4) {
                    Text("前台按所选间隔同步。后台由 iOS 择机刷新，实际时间取决于系统设置、电量和使用情况。编辑连接信息或处于纯离线模式时暂停自动同步。")
                    if !AppExperienceModesStore.isOffline, !store.canSyncAutomatically(remoteLibraryManager: env.remoteLibraryManager) {
                        Text("自动同步尚未就绪，请检查同步通道、凭据和加密口令。")
                    }
                    if let message = env.cloudScheduleError { Text(message) }
                }
            }
        }
    }

    // MARK: - Cloudflare Worker Guide

    private var cloudflareGuideSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showWorkerGuide) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("免费部署专属云同步服务（约 2 分钟）：")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)

                    Text(Self.workerDeploymentCommands)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .textSelection(.enabled)

                    Text("完整单文件 Worker 脚本位于仓库 docs/sync-server/cloudflare-worker.js，支持 KV 持久化、CORS、Bearer 恒定时间鉴权及体积上限保护。")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textTertiary)

                    Button {
                        UIPasteboard.general.string = Self.workerDeploymentCommands
                        copiedGuideToast = true
                        statusBanner = "已复制 Cloudflare Worker 部署指引到剪贴板"
                    } label: {
                        Label(
                            copiedGuideToast ? "已复制部署命令" : "复制部署命令",
                            systemImage: copiedGuideToast ? "checkmark" : "doc.on.doc"
                        )
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 4)
            } label: {
                Label("Cloudflare Worker 自建部署指南", systemImage: "cloud.bolt.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .listRowBackground(AppTheme.surfaceRow)
        }
    }

    // MARK: - Actions

    private func runBidirectionalSync() async {
        statusBanner = nil
        errorBanner = nil
        // Reading the library must not publish a stale paused position as a new playback event.
        do {
            let result = try await store.syncNow(
                libraryStore: env.libraryStore,
                pluginManager: env.pluginManager,
                remoteLibraryManager: env.remoteLibraryManager,
                customThemeStore: env.customThemeStore,
                playlistFolderStore: PlaylistFolderStore.shared
            )
            statusBanner = "增量同步完成：\(IncrementalCloudSyncStore.formatMergeSummary(result))"
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    private func pushCurrentPlaybackOnly() async {
        statusBanner = nil
        errorBanner = nil
        guard let currentTrack = env.playerService.currentTrack else { return }
        store.recordLivePlayback(
            track: currentTrack,
            positionSeconds: env.playerService.currentTime,
            isPlaying: env.playerService.status == .playing
        )
        do {
            try await store.pushLivePlaybackNow(remoteLibraryManager: env.remoteLibraryManager)
            let formatted = store.localState.livePlayback?.formattedPosition ?? "00:00"
            statusBanner = "已推送「\(currentTrack.title)」进度（\(formatted)）供其他设备接力"
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    private func pullRemotePlaybackOnly() async {
        statusBanner = nil
        errorBanner = nil
        do {
            if let handoff = try await store.pullLivePlaybackNow(remoteLibraryManager: env.remoteLibraryManager) {
                statusBanner = "发现来自「\(handoff.deviceName)」的播放进度：\(handoff.track.title) (\(handoff.formattedPosition))"
            } else {
                statusBanner = "暂无更新的其他设备播放进度"
            }
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    private func resumeFromOtherDevice(_ handoff: LivePlaybackHandoffState) {
        let player = env.playerService
        let snapshot = PlaybackSnapshot(
            queue: [handoff.track],
            currentIndex: 0,
            playMode: player.playMode,
            positionSeconds: max(0, handoff.positionSeconds),
            preferredQuality: player.preferredQuality
        )
        player.restore(snapshot: snapshot)
        player.togglePlayPause()
        store.recordLivePlayback(
            track: handoff.track,
            positionSeconds: handoff.positionSeconds,
            isPlaying: true
        )
        statusBanner = "已从 \(handoff.formattedPosition) 接力播放「\(handoff.track.title)」"
    }

    private static let workerDeploymentCommands = """
    # 1. 创建 Cloudflare KV 命名空间
    npx wrangler kv namespace create XINRAN_SYNC_KV

    # 2. 在 wrangler.toml 绑定 XINRAN_SYNC_KV 并设置入口为 docs/sync-server/cloudflare-worker.js
    # 3. 写入高强度随机访问令牌
    npx wrangler secret put SYNC_TOKEN

    # 4. 一键部署，将生成的 workers.dev 域名与令牌填入上方即可
    npx wrangler deploy
    """
}
