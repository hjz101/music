import MusicCore
import SwiftUI

struct SettingsAudioCategoryView: View {
    @Environment(AppEnvironment.self) private var env

    private enum ActiveSheet: String, Identifiable {
        case equalizer
        case parametricEQ
        case convolverSpatial
        case hiResFormatDecoder
        case stemsMixer
        case deviceAudioProfiles
        case batchLoudness
        case smartDJCrossfade
        case pitchAndAB
        var id: String { rawValue }
    }

    @State private var activeSheet: ActiveSheet?

    private var eqSubtitle: String {
        let eq = env.equalizerSettings
        let bands = eq.use10BandMode ? "10 段" : "5 段"
        guard eq.isEffectivelyActive else { return "\(bands) EQ · 直通（已关闭）" }
        if eq.headphoneProfile != .none {
            return "\(bands) EQ · \(eq.preset.displayName) · AutoEQ 已开"
        }
        return "\(bands) EQ · \(eq.preset.displayName)"
    }

    private var longAudioThresholdMinutes: Int {
        Int((env.longAudioBookmarkStore.autoThresholdSeconds / 60.0).rounded())
    }

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    qualityAndResolverCard

                    acousticsToolsCard

                    playbackTogglesCard
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 156)
            }
        }
        .navigationTitle("音频与声学")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(item: $activeSheet) { sheet in
            Group {
                switch sheet {
                case .equalizer:
                    EqualizerSheet()
                case .parametricEQ:
                    ParametricEQEditorSheet()
                case .convolverSpatial:
                    ConvolverAndSpatialSheet()
                case .hiResFormatDecoder:
                    HiResFormatDecoderSheet()
                case .stemsMixer:
                    StemsMixerSheet()
                case .deviceAudioProfiles:
                    DeviceAudioProfileSheet()
                case .batchLoudness:
                    BatchLoudnessScannerSheet()
                case .smartDJCrossfade:
                    SmartDJCrossfadeSheet()
                case .pitchAndAB:
                    PitchAndABControlSheet()
                }
            }
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    // MARK: - Quality & Resolver Priority

    private var qualityAndResolverCard: some View {
        VStack(spacing: 14) {
            HStack {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AppTheme.accentLavender.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: "hifispeaker.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentLavender)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("默认在线音质")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("播歌与离线下载默认优先请求的音质档位")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                Spacer(minLength: 6)
                Menu {
                    ForEach(AudioQuality.allCases, id: \.self) { quality in
                        Button {
                            env.playerService.preferredQuality = quality
                        } label: {
                            if quality == env.playerService.preferredQuality {
                                Label(quality.displayName, systemImage: "checkmark")
                            } else {
                                Text(quality.displayName)
                            }
                        }
                    }
                } label: {
                    Text(env.playerService.preferredQuality.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppTheme.surfacePill, in: Capsule())
                        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                }
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { env.playerService.preferExternalResolvers },
                    set: { newValue in
                        env.playerService.preferExternalResolvers = newValue
                        env.downloadManager.preferExternalResolvers = newValue
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("优先使用独立解析源（LX / QT）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("优先通过高音质直链解析脚本取流，失败自动回退原目录源")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Acoustics & DSP Tools

    private var acousticsToolsCard: some View {
        VStack(spacing: 14) {
            SettingsFeatureRow(
                icon: "slider.horizontal.3",
                tint: AppTheme.accentPrimary,
                title: "均衡器（5/10 段 EQ）与 AutoEQ",
                subtitle: eqSubtitle
            ) {
                activeSheet = .equalizer
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "airpodspro.chargingcase.wireless.fill",
                tint: AppTheme.accentLavender,
                title: "IR 脉冲卷积器与 AirPods 头部追踪",
                subtitle: ConvolverAndSpatialStore.shared.convolverEnabled || ConvolverAndSpatialStore.shared.headTrackingEnabled
                    ? "实时 FFT 卷积 / 空间声场运行中"
                    : "4 套内置胆机/音乐厅 IR · 导入 .wav · 空间头部追踪"
            ) {
                activeSheet = .convolverSpatial
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "waveform.badge.magnifyingglass",
                tint: AppTheme.accentMint,
                title: "Hi-Res 格式软解内核（DSD / Opus）",
                subtitle: "DSD64/128 端侧软解 · \(LosslessDecoderConfigStore.shared.dsdOutputSampleRate.shortLabel) · Ogg-Vorbis 索引"
            ) {
                activeSheet = .hiResFormatDecoder
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "slider.horizontal.below.square.and.square.filled",
                tint: AppTheme.accentRose,
                title: "4 轨 AI 分轨混音台（Stems）",
                subtitle: "\(StemsConfigurationStore.shared.backendMode.shortLabel) · 人声/鼓/贝斯/伴奏独立推子与 Solo"
            ) {
                activeSheet = .stemsMixer
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "slider.vertical.3",
                tint: AppTheme.accentSecondary,
                title: "可视化参数均衡器（PEQ）与交叉馈送",
                subtitle: "拖拽频点/Q 值曲线 · 耳机交叉馈送 · 声道平衡与单声道"
            ) {
                activeSheet = .parametricEQ
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "headphones.circle",
                tint: AppTheme.accentLavender,
                title: "分设备音频配置",
                subtitle: "按耳机 / 车载路由自动切换 AutoEQ、增益与静音裁切"
            ) {
                activeSheet = .deviceAudioProfiles
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "dial.medium.fill",
                tint: AppTheme.accentMint,
                title: "整库 / 整专辑批量 LUFS 响度扫描",
                subtitle: "后台批量计算单曲与专辑 Album Gain，拉平切歌响度"
            ) {
                activeSheet = .batchLoudness
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "dial.high.fill",
                tint: AppTheme.accentRose,
                title: "BPM 检测与智能 DJ 节拍混音",
                subtitle: "按拍点对齐淡入淡出过渡，预览双碟混音衔接"
            ) {
                activeSheet = .smartDJCrossfade
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "tuningfork",
                tint: AppTheme.accentPrimary,
                title: "升降调、变速与 A-B 循环复读",
                subtitle: "半音移调不变速 · 乐器扒谱 / 外语练耳 A-B 区间复读"
            ) {
                activeSheet = .pitchAndAB
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Playback & Device Interaction Toggles

    private var playbackTogglesCard: some View {
        VStack(spacing: 14) {
            Toggle(
                isOn: Binding(
                    get: { env.allowMixWithOtherApps },
                    set: { env.allowMixWithOtherApps = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("允许多应用同时播放")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("开启后可与视频、导航、游戏等其他应用同时出声")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { env.cacheWhilePlayingEnabled },
                    set: { env.cacheWhilePlayingEnabled = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("边听边存")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(env.cacheWhilePlayingEnabled ? "播完自动缓存音频，重听与离线保存免重复耗流" : "已关闭，在线播歌不写入本地流媒体缓存")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            Divider().overlay(AppTheme.surfaceSubtle)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("切歌淡入淡出")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(env.crossfadeDuration > 0 ? "曲尾与新歌平滑过渡 \(String(format: "%.1f", env.crossfadeDuration)) 秒" : "已关闭")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                Picker(
                    "淡入淡出",
                    selection: Binding(
                        get: { env.crossfadeDuration },
                        set: { env.crossfadeDuration = $0 }
                    )
                ) {
                    Text("关").tag(0.0 as TimeInterval)
                    Text("1.5s").tag(1.5 as TimeInterval)
                    Text("3s").tag(3.0 as TimeInterval)
                    Text("5s").tag(5.0 as TimeInterval)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 188)
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { env.gaplessPlaybackEnabled && env.crossfadeDuration <= 0 },
                    set: { enabled in
                        env.gaplessPlaybackEnabled = enabled
                        if enabled { env.nextTrackPreloadEnabled = true }
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("真无缝播放（Gapless）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(env.crossfadeDuration > 0 ? "开启后将自动关闭淡入淡出，实现 Live / 古典曲目零停顿衔接" : "队列采样级预衔接，曲目过渡零缝隙（含沙盒本地音乐）")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentMint)

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { env.nextTrackPreloadEnabled },
                    set: { env.nextTrackPreloadEnabled = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("下一首智能预加载")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("曲尾 20 秒提前解析并预缓冲下一首，切歌几乎零停顿")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { env.spectrumVisualizerEnabled },
                    set: { env.spectrumVisualizerEnabled = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("实时音频频谱可视化")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("基于 Accelerate FFT 驱动播放页与驾驶模式频谱条（退后台自动休眠）")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            Divider().overlay(AppTheme.surfaceSubtle)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("长音频自动断点续播阈值")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("超过 \(longAudioThresholdMinutes) 分钟的播客 / 有声书 / Live 自动记忆播放进度")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer(minLength: 6)
                Menu {
                    ForEach([5, 10, 15, 30, 60], id: \.self) { minutes in
                        let seconds = TimeInterval(minutes * 60)
                        Button {
                            env.longAudioBookmarkStore.autoThresholdSeconds = seconds
                        } label: {
                            if longAudioThresholdMinutes == minutes {
                                Label("\(minutes) 分钟", systemImage: "checkmark")
                            } else {
                                Text("\(minutes) 分钟")
                            }
                        }
                    }
                } label: {
                    Text("\(longAudioThresholdMinutes) 分钟")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppTheme.surfacePill, in: Capsule())
                        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                }
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { env.shakeToSkipEnabled },
                    set: { env.shakeToSkipEnabled = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("摇一摇切歌")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("正在播放时晃动设备自动切换下一首（1.5 秒防抖）")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { env.keepScreenAwakeOnNowPlaying },
                    set: { env.keepScreenAwakeOnNowPlaying = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("播放页 / 歌词页防息屏常亮")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("展开播放页或看歌词时保持屏幕常亮（退出或切后台自动恢复）")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { env.audioRoutePolicy.pauseOnHeadphonesDisconnect },
                    set: { enabled in
                        var next = env.audioRoutePolicy
                        next.pauseOnHeadphonesDisconnect = enabled
                        env.audioRoutePolicy = next
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("耳机/蓝牙断开时自动暂停")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("拔出有线耳机或断开蓝牙音频时避免外放")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { env.audioRoutePolicy.resumeOnHeadphonesConnect },
                    set: { enabled in
                        var next = env.audioRoutePolicy
                        next.resumeOnHeadphonesConnect = enabled
                        env.audioRoutePolicy = next
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("连接耳机/蓝牙时自动续播")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("仅在已有暂停曲目且接入蓝牙/有线耳机或车载音频时自动恢复播放")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }
}

// MARK: - Shared Settings Components

enum SettingsFormatters {
    static func formatByteSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

struct SettingsFeatureRow: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.caption2.bold())
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SettingsFeedbackBanner: View {
    let isLoading: Bool
    var loadingText: String = "正在处理..."
    let message: String?
    let onDismiss: () -> Void

    var body: some View {
        if isLoading || message != nil {
            VStack(spacing: 8) {
                if isLoading {
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(AppTheme.accentPrimary)
                        Text(loadingText)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                    }
                    .padding(12)
                    .glassCard(cornerRadius: 16)
                }
                if let message {
                    HStack(spacing: 10) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(AppTheme.accentPrimary)
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                        Button(action: onDismiss) {
                            Image(systemName: "xmark")
                                .font(.caption.bold())
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(14)
                    .glassCard(cornerRadius: 18)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 6)
        }
    }
}
