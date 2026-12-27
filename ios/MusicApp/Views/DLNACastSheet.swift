import SwiftUI
import MusicCore

struct DLNACastSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var manualInput = ""
    @State private var remoteVolume: Double = 50
    @State private var isCasting = false
    @State private var castTask: Task<Void, Never>?
    @State private var resolutionError: String?

    private var dlna: DLNACastingService { env.dlnaService }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    if let active = dlna.activeDevice {
                        Section("正在投屏到 \(active.name)") {
                            HStack(spacing: 12) {
                                Button {
                                    Task { await dlna.sendTransportCommand("Play") }
                                } label: {
                                    Label("播放", systemImage: "play.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)

                                Button {
                                    Task { await dlna.sendTransportCommand("Pause") }
                                } label: {
                                    Label("暂停", systemImage: "pause.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)

                                Button(role: .destructive) {
                                    Task { await dlna.sendTransportCommand("Stop") }
                                } label: {
                                    Label("停止", systemImage: "stop.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                            }
                            .controlSize(.small)

                            if active.renderingControlURL != nil {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("设备音量：\(Int(remoteVolume))%")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Slider(value: $remoteVolume, in: 0...100, step: 5) { editing in
                                        if !editing {
                                            Task { await dlna.setRemoteVolume(Int(remoteVolume)) }
                                        }
                                    }
                                    .tint(AppTheme.accentPrimary)
                                }
                            }
                        }
                    }

                    Section {
                        Button {
                            Task { await dlna.scanLAN() }
                        } label: {
                            HStack {
                                Label(dlna.isScanning ? "正在扫描局域网…" : "自动扫描局域网 DLNA 设备", systemImage: "dot.radiowaves.left.and.right")
                                Spacer()
                                if dlna.isScanning {
                                    ProgressView().controlSize(.small)
                                }
                            }
                        }
                        .disabled(dlna.isScanning)

                        HStack(spacing: 8) {
                            TextField("手动输入设备 IP 或 XML 地址（如 192.168.1.50）", text: $manualInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.subheadline)
                            Button("添加") {
                                let input = manualInput
                                manualInput = ""
                                Task { await dlna.addManualDevice(input: input) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(manualInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || dlna.isScanning)
                        }
                    } header: {
                        Text("发现与手动添加")
                    } footer: {
                        Text("支持小爱/Sonos/功放/电视等 UPnP MediaRenderer 设备；自签 IPA 若被系统拦截组播，直接输入设备局域网 IP 即可探测。")
                    }

                    if let status = dlna.statusMessage {
                        Section {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(AppTheme.accentMint)
                        }
                    }

                    if let error = resolutionError ?? dlna.lastError {
                        Section {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(AppTheme.accentRose)
                        }
                    }

                    Section("可用设备（\(dlna.devices.count)）") {
                        if dlna.devices.isEmpty {
                            Text("尚未发现设备，请点击上方扫描或输入局域网 IP")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        } else {
                            ForEach(dlna.devices) { device in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(device.name)
                                            .font(.subheadline.weight(.semibold))
                                        Text(device.locationURL)
                                            .font(.caption2)
                                            .foregroundStyle(AppTheme.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Button(isCasting ? "推送中…" : "投屏当前曲目") {
                                        castCurrentTrack(to: device)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                    .disabled(isCasting || env.playerService.currentTrack == nil)
                                }
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        dlna.removeDevice(device)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("DLNA / UPnP 局域网投屏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onDisappear { castTask?.cancel() }
            .task {
                if dlna.devices.isEmpty {
                    await dlna.scanLAN()
                }
            }
        }
    }

    private func castCurrentTrack(to device: DLNADevice) {
        guard let track = env.playerService.currentTrack else { return }
        isCasting = true
        resolutionError = nil
        castTask = Task {
            defer { isCasting = false }
            let quality = env.playerService.activeQuality ?? env.playerService.preferredQuality
            do {
                let source: ResolvedMediaSource
                if track.sourceKind == .local {
                    source = try await env.localLibraryManager.resolveLocalMediaSource(for: track)
                } else if let dl = env.downloadManager.localMediaSource(for: track) {
                    source = dl
                } else if let cached = env.streamCacheManager.completeCachedSource(for: track, quality: quality) {
                    source = cached
                } else {
                    guard !env.playerService.offlineModeEnabled else {
                        resolutionError = AudioPlayerService.offlineMessage
                        return
                    }
                    let origin = env.pluginManager.enabledCatalogProviders().first(where: { $0.sourceId == track.sourceId })
                    let resolvers = env.pluginManager.enabledMediaResolvers()
                    let resolver = PlaybackResolver(preferExternalResolvers: true)
                    source = try await resolver.resolve(
                        track: track,
                        preferredQuality: quality,
                        resolvers: resolvers,
                        originProvider: origin,
                        preferredResolverId: env.playerService.preferredResolverId
                    )
                }
                guard !Task.isCancelled, env.playerService.currentTrack == track else { return }
                await dlna.cast(source: source, track: track, to: device)
                if dlna.lastError == nil, env.playerService.currentTrack == track, env.playerService.status == .playing {
                    env.playerService.pause()
                }
            } catch {
                guard !Task.isCancelled else { return }
                resolutionError = "投屏失败：\(LogRedactor.redact(error.localizedDescription))"
            }
        }
    }
}
