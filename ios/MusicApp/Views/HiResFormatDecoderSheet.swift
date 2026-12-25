import MusicCore
import SwiftUI

struct HiResFormatDecoderSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var configStore: LosslessDecoderConfigStore
    @State private var cacheBytes: Int64 = 0
    @State private var cacheFileCount: Int = 0
    @State private var feedbackText: String?

    init(configStore: LosslessDecoderConfigStore = .shared) {
        self._configStore = State(initialValue: configStore)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.14
                )

                List {
                    overviewHeaderSection
                    dsdSettingsSection
                    cacheManagementSection
                    formatCapabilityMatrixSection
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Hi-Res 与端侧软解引擎")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                refreshCacheStats()
            }
        }
    }

    // MARK: - Overview Header

    private var overviewHeaderSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "waveform.path.ecg.rectangle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(AppTheme.mintGradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("端侧无损软解内核")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("64 阶 Blackman-Harris FIR · DSD64/128/256 直解 PCM")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }

                    Spacer()

                    GlassBadge(
                        text: configStore.dsdOutputSampleRate.shortLabel,
                        tint: AppTheme.accentMint
                    )
                }

                HStack(spacing: 8) {
                    statChip(title: "目标 PCM", value: configStore.dsdOutputSampleRate.shortLabel)
                    statChip(title: "DSD 增益", value: String(format: "+%.1f dB", configStore.dsdGainBoostDB))
                    statChip(title: "软限幅", value: configStore.dsdSoftLimiterEnabled ? "已开启" : "直通")
                }
            }
            .padding(.vertical, 4)
            .listRowBackground(AppTheme.surfaceRow)
        }
    }

    private func statChip(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary)
            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - DSD Soft-Decoder Settings

    private var dsdSettingsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("DSD 解码输出采样率")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text(decimationSummary)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Picker("DSD 输出采样率", selection: Binding(
                    get: { configStore.dsdOutputSampleRate },
                    set: { configStore.dsdOutputSampleRate = $0 }
                )) {
                    ForEach(DSDTargetSampleRate.allCases) { rate in
                        Text(rate.shortLabel).tag(rate)
                    }
                }
                .pickerStyle(.segmented)

                Text("DSD 1-bit PDM 流经 64-tap 窗函数低通抽取为 32-bit Float Linear PCM；推荐使用 88.2 kHz 兼顾高频延展与缓存体积。")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .padding(.vertical, 4)
            .listRowBackground(AppTheme.surfaceRow)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("DSD 电平增益补偿")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text(String(format: "+%.1f dB", configStore.dsdGainBoostDB))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }

                Slider(
                    value: Binding(
                        get: { configStore.dsdGainBoostDB },
                        set: { configStore.dsdGainBoostDB = $0 }
                    ),
                    in: 0.0...6.0,
                    step: 0.5
                )
                .tint(AppTheme.accentPrimary)

                Text("SACD/DSD 规范默认预留 50% 调制余量（约 -6 dB），默认 +6.0 dB 补偿可与常规 FLAC/ALAC 曲目响度对齐。")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .padding(.vertical, 4)
            .listRowBackground(AppTheme.surfaceRow)

            Toggle(isOn: Binding(
                get: { configStore.dsdSoftLimiterEnabled },
                set: { configStore.dsdSoftLimiterEnabled = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("软限幅削波保护（tanh > 0.98）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("在 +6 dB 增益下对接近 0 dBFS 的瞬态峰值施加平滑双曲正切压限，防止数字硬削波。")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentMint)
            .listRowBackground(AppTheme.surfaceRow)

            Button {
                configStore.resetToDefaults()
                feedbackText = "已恢复推荐 DSD 解码参数（88.2 kHz / +6.0 dB / 软限幅开启）"
            } label: {
                Label("恢复推荐默认参数", systemImage: "arrow.counterclockwise")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.accentPrimary)
            }
            .listRowBackground(AppTheme.surfaceRow)
        } header: {
            Text("DSD 端侧软解配置")
        }
    }

    private var decimationSummary: String {
        switch configStore.dsdOutputSampleRate {
        case .hz44100: return "DSD64 64:1 抽取"
        case .hz88200: return "DSD64 32:1 抽取"
        case .hz176400: return "DSD64 16:1 抽取"
        }
    }

    // MARK: - Cache Management

    private var cacheManagementSection: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("DSD 已解码 CAF 缓存")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("共 \(cacheFileCount) 个缓存文件 · 位于 Caches/DSDDecodedCAF")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer()

                Text(SettingsFormatters.formatByteSize(cacheBytes))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(AppTheme.accentSecondary)
            }
            .listRowBackground(AppTheme.surfaceRow)

            Button(role: .destructive) {
                let freed = configStore.clearDecodedDSDCache()
                refreshCacheStats()
                feedbackText = freed > 0
                    ? "已清理 DSD 解码缓存，释放 \(SettingsFormatters.formatByteSize(freed))"
                    : "当前没有可清理的 DSD 缓存文件"
            } label: {
                Label("一键清理 DSD 解码缓存", systemImage: "trash")
                    .font(.subheadline.weight(.semibold))
            }
            .disabled(cacheBytes == 0 && cacheFileCount == 0)
            .listRowBackground(AppTheme.surfaceRow)

            if let feedbackText {
                Label(feedbackText, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.accentMint)
                    .listRowBackground(AppTheme.surfaceRow)
            }
        } header: {
            Text("解码缓存管理")
        }
    }

    // MARK: - Format Capability Matrix

    private var formatCapabilityMatrixSection: some View {
        Section {
            ForEach(AudioFormatSupportDescriptor.catalog) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(item.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)

                        Spacer(minLength: 6)

                        tierBadge(for: item.tier)
                    }

                    HStack(spacing: 6) {
                        ForEach(item.extensions, id: \.self) { ext in
                            Text(".\(ext)")
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AppTheme.surfacePill, in: Capsule())
                        }
                        Spacer(minLength: 4)
                        Text(item.maxSpecSummary)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }

                    Text(item.detailDescription)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
                .listRowBackground(AppTheme.surfaceRow)
            }
        } header: {
            Text("音频格式支持矩阵")
        } footer: {
            Text("带有「端侧原生软解」标记的格式在离线本地导入后即可直接播放；「元信息索引·服务端转码」格式支持完整入库与标签展示，推荐通过 Navidrome / Jellyfin 转码流播。")
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary)
        }
    }

    @ViewBuilder
    private func tierBadge(for tier: AudioFormatDecodingTier) -> some View {
        switch tier {
        case .hardwareNative:
            GlassBadge(text: tier.badgeTitle, tint: .green)
        case .onDeviceSoftDecoded:
            GlassBadge(text: tier.badgeTitle, tint: AppTheme.accentMint)
        case .metadataAndServerTranscode:
            GlassBadge(text: tier.badgeTitle, tint: .orange)
        }
    }

    private func refreshCacheStats() {
        cacheBytes = configStore.decodedDSDCacheBytes()
        cacheFileCount = configStore.decodedDSDCacheFileCount()
    }
}
