import MusicCore
import SwiftUI

struct RemoteTranscodeAndSyncSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var policyStore = RemoteTranscodePolicyStore.shared
    @State private var syncQueue = RemoteOfflineSyncQueue.shared
    @State private var statusBanner: String?

    var body: some View {
        let isCellular = env.networkMonitor.isCellular
        let activeSetting = policyStore.policy.effectiveSetting(isCellular: isCellular)

        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.14
                )

                List {
                    if let statusBanner {
                        Section {
                            Text(statusBanner)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentPrimary)
                                .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    Section("当前网络与生效策略") {
                        HStack(spacing: 12) {
                            Image(systemName: isCellular ? "antenna.radiowaves.left.and.right" : "wifi")
                                .font(.title3)
                                .foregroundStyle(isCellular ? .orange : AppTheme.accentPrimary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(isCellular ? "当前为蜂窝移动网络" : "当前为 Wi-Fi / 有线网络")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                if let activeSetting {
                                    Text("远程流媒体将请求服务端转码：\(activeSetting.codec.shortLabel) · \(activeSetting.bitrateKbps) kbps")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                } else {
                                    Text("远程流媒体保持原文件直出（不触发服务端转码）")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            Spacer()
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section {
                        Toggle(isOn: Binding(
                            get: { policyStore.policy.enabled },
                            set: { newValue in
                                var next = policyStore.policy
                                next.enabled = newValue
                                policyStore.policy = next
                                policyStore.updateNetworkState(isCellular: isCellular)
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("启用远程服务端转码")
                                    .font(.subheadline.weight(.medium))
                                Text("支持 OpenSubsonic / Navidrome、Jellyfin / Emby 与 Plex")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.accentPrimary)
                        .listRowBackground(AppTheme.surfaceRow)
                    } header: {
                        Text("转码总开关")
                    }

                    if policyStore.policy.enabled {
                        Section("Wi-Fi 网络策略") {
                            Picker("编码格式", selection: Binding(
                                get: { policyStore.policy.wifiCodec },
                                set: { newValue in
                                    var next = policyStore.policy
                                    next.wifiCodec = newValue
                                    policyStore.policy = next
                                }
                            )) {
                                ForEach(RemoteAudioCodec.allCases) { codec in
                                    Text(codec.displayName).tag(codec)
                                }
                            }
                            .listRowBackground(AppTheme.surfaceRow)

                            if policyStore.policy.wifiCodec != .original {
                                Picker("最高码率", selection: Binding(
                                    get: { policyStore.policy.wifiBitrateKbps },
                                    set: { newValue in
                                        var next = policyStore.policy
                                        next.wifiBitrateKbps = newValue
                                        policyStore.policy = next
                                    }
                                )) {
                                    ForEach(RemoteTranscodePolicy.availableBitratesKbps, id: \.self) { kbps in
                                        Text("\(kbps) kbps").tag(kbps)
                                    }
                                }
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }

                        Section("蜂窝移动网络策略") {
                            Picker("编码格式", selection: Binding(
                                get: { policyStore.policy.cellularCodec },
                                set: { newValue in
                                    var next = policyStore.policy
                                    next.cellularCodec = newValue
                                    policyStore.policy = next
                                }
                            )) {
                                ForEach(RemoteAudioCodec.allCases) { codec in
                                    Text(codec.displayName).tag(codec)
                                }
                            }
                            .listRowBackground(AppTheme.surfaceRow)

                            if policyStore.policy.cellularCodec != .original {
                                Picker("最高码率", selection: Binding(
                                    get: { policyStore.policy.cellularBitrateKbps },
                                    set: { newValue in
                                        var next = policyStore.policy
                                        next.cellularBitrateKbps = newValue
                                        policyStore.policy = next
                                    }
                                )) {
                                    ForEach(RemoteTranscodePolicy.availableBitratesKbps, id: \.self) { kbps in
                                        Text("\(kbps) kbps").tag(kbps)
                                    }
                                }
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }

                    Section {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("待回传事件：\(syncQueue.pendingCount) 条")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                if let summary = syncQueue.lastSyncSummary {
                                    Text("上次同步：\(summary.humanReadableDescription)")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                } else {
                                    Text("离线播放记录、收藏与播放进度将在联网后双向回传至媒体服务器")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            Spacer()
                            Button {
                                triggerFlush()
                            } label: {
                                if syncQueue.isFlushing {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
                                        .font(.caption.weight(.semibold))
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.accentPrimary)
                            .disabled(syncQueue.isFlushing || syncQueue.pendingCount == 0)
                        }
                        .listRowBackground(AppTheme.surfaceRow)

                        if syncQueue.events.isEmpty {
                            Text("队列为空，所有远程播放状态均已同步。")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .listRowBackground(AppTheme.surfaceRow)
                        } else {
                            ForEach(syncQueue.events) { event in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(event.trackTitle ?? "曲目 \(event.trackId)")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(event.serverKind.displayName)
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(AppTheme.accentPrimary.opacity(0.14), in: Capsule())
                                            .foregroundStyle(AppTheme.accentPrimary)
                                    }
                                    HStack(spacing: 8) {
                                        Text(event.action.displayName)
                                        if event.retryCount > 0 {
                                            Text("已重试 \(event.retryCount) 次")
                                                .foregroundStyle(.orange)
                                        }
                                        Spacer()
                                        Text(event.createdAt, style: .relative)
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)

                                    if let err = event.lastError, !err.isEmpty {
                                        Text(err)
                                            .font(.caption2)
                                            .foregroundStyle(.red)
                                            .lineLimit(2)
                                    }
                                }
                                .swipeActions(edge: .trailing) {
                                    Button("移除", role: .destructive) {
                                        syncQueue.remove(id: event.id)
                                    }
                                }
                                .listRowBackground(AppTheme.surfaceRow)
                            }

                            Button("清空待同步队列", role: .destructive) {
                                syncQueue.clear()
                                statusBanner = "已清空待同步队列"
                            }
                            .font(.caption.weight(.medium))
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    } header: {
                        Text("离线状态双向同步队列")
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("远程转码与离线同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                policyStore.updateNetworkState(isCellular: env.networkMonitor.isCellular)
            }
        }
    }

    private func triggerFlush() {
        guard !AppExperienceModesStore.isOffline else {
            statusBanner = "纯离线模式已开启，待同步记录将保留在本机。"
            return
        }
        Task {
            let summary = await syncQueue.flush(using: env.remoteLibraryManager)
            statusBanner = "同步完成：\(summary.humanReadableDescription)"
        }
    }
}
