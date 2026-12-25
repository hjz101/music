import MusicCore
import SwiftUI

struct LANDeviceHandoffSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var service: LANHandoffService
    @State private var manualEndpointInput: String = ""
    @State private var remotePairCodeInput: String = ""
    @State private var actionFeedback: String?

    init(service: LANHandoffService = .shared) {
        self._service = State(initialValue: service)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.16)

                List {
                    localStatusSection
                    discoveredDevicesSection
                    manualFallbackSection
                    pairingSecuritySection
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("局域网设备接力")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        service.refreshDiscovery()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新附近设备")
                }
            }
            .onAppear {
                service.start(environment: env)
            }
        }
    }

    @ViewBuilder
    private var localStatusSection: some View {
        Section {
            VStack(spacing: 12) {
                Image(systemName: service.isListening ? "laptopcomputer.and.iphone" : "wifi.slash")
                    .font(.system(size: 40))
                    .foregroundStyle(service.isListening ? AppTheme.accentPrimary : AppTheme.textTertiary)

                Text(service.isListening ? "本机接力服务已就绪" : "局域网接力未启动")
                    .font(.headline)
                    .foregroundStyle(AppTheme.textPrimary)

                Text("同一 Wi-Fi 下自动发现附近的 Mac 菜单栏伴侣端与 iPad，一键把当前歌曲和播放进度无缝接力到电脑继续播放，并双向遥控切歌。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .multilineTextAlignment(.center)

                if let endpoint = service.localEndpointString {
                    HStack(spacing: 6) {
                        Image(systemName: "network")
                            .font(.caption)
                            .foregroundStyle(AppTheme.accentPrimary)
                        Text("本机地址：\(endpoint)")
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .textSelection(.enabled)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(AppTheme.surfaceRowActive, in: Capsule())
                }

                if let feedback = actionFeedback ?? service.lastEventDescription {
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(AppTheme.accentPrimary)
                        .multilineTextAlignment(.center)
                }

                if let error = service.statusError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                Button {
                    if service.isListening {
                        service.stop()
                    } else {
                        service.start(environment: env)
                    }
                } label: {
                    Label(
                        service.isListening ? "停止局域网接力" : "启动发现与接力服务",
                        systemImage: service.isListening ? "stop.fill" : "dot.radiowaves.left.and.right"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(service.isListening ? .red : AppTheme.accentPrimary)
            }
            .padding(.vertical, 6)
            .listRowBackground(AppTheme.surfaceRow)
        }
    }

    @ViewBuilder
    private var discoveredDevicesSection: some View {
        Section {
            if service.discoveredDevices.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        if service.isBrowsing {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(service.isBrowsing ? "正在 Wi-Fi 中搜索附近的 Mac / iPad…" : "尚未启动附近设备发现")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    Text("请确认 Mac 已打开欣然菜单栏伴侣端并处于同一局域网；若未自动出现，可在下方输入 Mac 的 IP:端口直连。")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textTertiary)
                }
                .padding(.vertical, 4)
                .listRowBackground(AppTheme.surfaceRow)
            } else {
                ForEach(service.discoveredDevices) { device in
                    deviceCard(for: device)
                        .listRowBackground(AppTheme.surfaceRow)
                }
            }
        } header: {
            Text("发现的附近设备（\(service.discoveredDevices.count)）")
        }
    }

    @ViewBuilder
    private func deviceCard(for device: HandoffDeviceInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: device.role.systemImage)
                    .font(.title3)
                    .foregroundStyle(AppTheme.accentPrimary)
                    .frame(width: 34, height: 34)
                    .background(AppTheme.surfaceRowActive, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("\(device.role.displayName) · \(device.host):\(device.port)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                if device.isPlaying {
                    Label("播放中", systemImage: "waveform")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
            }

            if let title = device.nowPlayingTitle, !title.isEmpty {
                Text("正在播放：\(title)\(device.nowPlayingArtist.map { " - \($0)" } ?? "")")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }

            Button {
                Task {
                    let result = await service.handoffCurrentTrack(
                        to: device,
                        from: env.playerService,
                        autoplay: true,
                        pairCodeOverride: remotePairCodeInput
                    )
                    applyResultFeedback(result, successFallback: "已接力到 \(device.name)")
                }
            } label: {
                Label(
                    "接力到这台 \(device.role.displayName) 播放（带当前进度）",
                    systemImage: "arrow.up.right.circle.fill"
                )
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.accentPrimary)
            .disabled(env.playerService.currentTrack == nil || service.isSendingCommand)

            HStack(spacing: 12) {
                remoteButton(systemImage: "backward.fill", label: "上一首") {
                    await service.sendCommand(.previousTrack, to: device, pairCodeOverride: remotePairCodeInput)
                }
                remoteButton(systemImage: device.isPlaying ? "pause.fill" : "play.fill", label: "播放/暂停") {
                    await service.sendCommand(.togglePlayPause, to: device, pairCodeOverride: remotePairCodeInput)
                }
                remoteButton(systemImage: "forward.fill", label: "下一首") {
                    await service.sendCommand(.nextTrack, to: device, pairCodeOverride: remotePairCodeInput)
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func remoteButton(
        systemImage: String,
        label: String,
        action: @escaping () async -> Result<HandoffStatusResponse, Error>
    ) -> some View {
        Button {
            Task {
                let result = await action()
                applyResultFeedback(result, successFallback: "\(label) 指令已发送")
            }
        } label: {
            Image(systemName: systemImage)
                .font(.subheadline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
        .disabled(service.isSendingCommand)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var manualFallbackSection: some View {
        Section {
            TextField("目标设备 IP:端口（如 192.168.1.25:8197）", text: $manualEndpointInput)
                .font(.system(.subheadline, design: .monospaced))
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .listRowBackground(AppTheme.surfaceRow)

            TextField("对端 4 位配对码（若对方未开启可留空）", text: $remotePairCodeInput)
                .font(.system(.subheadline, design: .monospaced))
                .keyboardType(.numberPad)
                .listRowBackground(AppTheme.surfaceRow)

            HStack(spacing: 10) {
                Button {
                    Task {
                        let result = await service.sendCommand(
                            .requestStatus,
                            toManualEndpoint: manualEndpointInput,
                            pairCodeOverride: remotePairCodeInput
                        )
                        applyResultFeedback(result, successFallback: "已连接并发现设备")
                    }
                } label: {
                    Label("连接探测", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(manualEndpointInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || service.isSendingCommand)

                Button {
                    Task {
                        guard let track = env.playerService.currentTrack else {
                            actionFeedback = "当前没有正在播放的曲目"
                            return
                        }
                        let pos = max(0, env.playerService.currentTime)
                        let result = await service.sendCommand(
                            .handoffPlay(track: track.sanitizedForPersistence(), positionSeconds: pos, autoplay: true),
                            toManualEndpoint: manualEndpointInput,
                            pairCodeOverride: remotePairCodeInput
                        )
                        if case .success = result {
                            env.playerService.pause()
                        }
                        applyResultFeedback(result, successFallback: "已接力当前曲目到目标设备")
                    }
                } label: {
                    Label("直连接力播放", systemImage: "paperplane.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accentPrimary)
                .disabled(
                    manualEndpointInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || env.playerService.currentTrack == nil
                        || service.isSendingCommand
                )
            }
            .listRowBackground(AppTheme.surfaceRow)
        } header: {
            Text("手动 IP:端口 直连（Bonjour 不可用时）")
        } footer: {
            Text("安全限制：仅允许连接同一私有局域网 IP（RFC1918 / Link-Local）。")
        }
    }

    @ViewBuilder
    private var pairingSecuritySection: some View {
        Section("本机配对码保护") {
            Toggle(isOn: Binding(
                get: { service.requirePairCode },
                set: { service.requirePairCode = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("接收接力时校验 4 位配对码")
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("开启后，其他设备遥控或接力到本机前需匹配下方配对码。")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)
            .listRowBackground(AppTheme.surfaceRow)

            HStack {
                Text("本机配对码")
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                Text(service.pairCode)
                    .font(.system(.title3, design: .monospaced).bold())
                    .foregroundStyle(AppTheme.textPrimary)
                Button {
                    service.regeneratePairCode()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("刷新配对码")
            }
            .listRowBackground(AppTheme.surfaceRow)
        }
    }

    private func applyResultFeedback(_ result: Result<HandoffStatusResponse, Error>, successFallback: String) {
        switch result {
        case .success(let resp):
            actionFeedback = resp.message.isEmpty ? successFallback : resp.message
        case .failure(let error):
            actionFeedback = "操作失败：\(error.localizedDescription)"
        }
    }
}
