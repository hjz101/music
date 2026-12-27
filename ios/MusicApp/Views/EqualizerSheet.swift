import MusicCore
import SwiftUI

struct EqualizerSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var showAutoEQPicker = false
    @State private var showParametricEQSheet = false
    @State private var showBatchLoudnessSheet = false
    @State private var showConvolverSpatialSheet = false

    var body: some View {
        let settings = env.equalizerSettings
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        Toggle(
                            isOn: Binding(
                                get: { settings.isEnabled },
                                set: { enabled in
                                    var next = env.equalizerSettings
                                    next.isEnabled = enabled
                                    env.equalizerSettings = next
                                }
                            )
                        ) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(settings.use10BandMode ? "启用 10 段专业均衡器" : "启用 5 段均衡器")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text(
                                    settings.isEffectivelyActive || (settings.isEnabled && settings.silenceSkipEnabled)
                                        ? activeStatusSummary(settings)
                                        : "当前为直通模式（零额外开销）"
                                )
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.accentPrimary)
                        .padding(14)
                        .glassCard(cornerRadius: 20)

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("音效预设")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Spacer()
                                Picker("段数", selection: Binding(
                                    get: { env.equalizerSettings.use10BandMode },
                                    set: { use10 in
                                        var next = env.equalizerSettings
                                        next.use10BandMode = use10
                                        if use10 && !next.tenBandGainsDB.contains(where: { abs($0) >= 0.05 }) && next.bandGainsDB.contains(where: { abs($0) >= 0.05 }) {
                                            next.tenBandGainsDB = EqualizerSettings.interpolate5To10Bands(next.bandGainsDB)
                                        }
                                        env.equalizerSettings = next
                                    }
                                )) {
                                    Text("5 段").tag(false)
                                    Text("10 段").tag(true)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 132)
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(EqualizerPreset.allCases, id: \.self) { preset in
                                        let selected = settings.preset == preset
                                        Button {
                                            var next = env.equalizerSettings
                                            next.preset = preset
                                            if preset == .flat {
                                                let wasEnabled = next.isEnabled
                                                next.bandGainsDB = EqualizerPreset.flat.defaultGainsDB
                                                next.tenBandGainsDB = EqualizerPreset.flat.defaultTenBandGainsDB
                                                next.isEnabled = wasEnabled && (next.isEffectivelyActive || next.silenceSkipEnabled)
                                            } else if preset == .custom {
                                                next.isEnabled = true
                                            } else {
                                                next.bandGainsDB = preset.defaultGainsDB
                                                next.tenBandGainsDB = preset.defaultTenBandGainsDB
                                                next.isEnabled = true
                                            }
                                            env.equalizerSettings = next
                                        } label: {
                                            Text(preset.displayName)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(selected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                                                .padding(.horizontal, 13)
                                                .padding(.vertical, 7)
                                                .background(
                                                    selected ? AppTheme.accentInk : AppTheme.surfacePill,
                                                    in: Capsule()
                                                )
                                                .overlay(
                                                    Capsule().strokeBorder(
                                                        selected ? Color.clear : AppTheme.borderHairline,
                                                        lineWidth: 0.7
                                                    )
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        VStack(spacing: settings.use10BandMode ? 10 : 14) {
                            let labels = settings.use10BandMode ? EqualizerSettings.tenBandLabels : EqualizerSettings.bandLabels
                            let activeGains = settings.use10BandMode ? settings.tenBandGainsDB : settings.bandGainsDB
                            ForEach(0..<labels.count, id: \.self) { index in
                                let gain = index < activeGains.count ? activeGains[index] : 0
                                HStack(spacing: 12) {
                                    Text(labels[index])
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .frame(width: 44, alignment: .leading)

                                    Slider(
                                        value: Binding(
                                            get: {
                                                let arr = env.equalizerSettings.use10BandMode
                                                    ? env.equalizerSettings.tenBandGainsDB
                                                    : env.equalizerSettings.bandGainsDB
                                                return index < arr.count ? arr[index] : 0
                                            },
                                            set: { newVal in
                                                var next = env.equalizerSettings
                                                let snapped = (newVal * 2).rounded() / 2
                                                if next.use10BandMode {
                                                    var gains = EqualizerSettings.normalizedTenBandGains(next.tenBandGainsDB)
                                                    gains[index] = snapped
                                                    next.tenBandGainsDB = gains
                                                } else {
                                                    var gains = EqualizerSettings.normalizedGains(next.bandGainsDB)
                                                    gains[index] = snapped
                                                    next.bandGainsDB = gains
                                                }
                                                next.preset = .custom
                                                next.isEnabled = true
                                                env.equalizerSettings = next
                                            }
                                        ),
                                        in: EqualizerSettings.minGainDB...EqualizerSettings.maxGainDB
                                    )
                                    .tint(AppTheme.accentPrimary)

                                    Text(String(format: "%+.1f dB", gain))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(abs(gain) < 0.05 ? AppTheme.textTertiary : AppTheme.accentPrimary)
                                        .frame(width: 56, alignment: .trailing)
                                }
                            }
                        }
                        .padding(16)
                        .glassCard(cornerRadius: 22)

                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("AutoEQ 耳机频响补偿")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("叠加 10 段哈曼曲线补偿，可与自定义均衡器同时使用")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                Spacer()
                                Picker("耳机型号", selection: Binding(
                                    get: { env.equalizerSettings.headphoneProfile },
                                    set: { profile in
                                        var next = env.equalizerSettings
                                        next.headphoneProfile = profile
                                        if profile != .none { next.isEnabled = true }
                                        env.equalizerSettings = next
                                    }
                                )) {
                                    ForEach(HeadphoneEQProfile.allCases) { profile in
                                        Text(profile.displayName).tag(profile)
                                    }
                                }
                                .pickerStyle(.menu)
                            }

                            Divider().opacity(0.35)

                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("立体声场扩展（Mid / Side）")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Spacer()
                                    Button {
                                        var next = env.equalizerSettings
                                        next.stereoWidth = 1.0
                                        env.equalizerSettings = next
                                    } label: {
                                        Text("\(Int((settings.stereoWidth * 100).rounded()))%")
                                            .font(.caption.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(abs(settings.stereoWidth - 1.0) < 0.01 ? AppTheme.textTertiary : AppTheme.accentPrimary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                HStack(spacing: 10) {
                                    Text("单声道")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Slider(
                                        value: Binding(
                                            get: { env.equalizerSettings.stereoWidth },
                                            set: { newVal in
                                                var next = env.equalizerSettings
                                                let snapped = (newVal * 20).rounded() / 20
                                                next.stereoWidth = abs(snapped - 1.0) < 0.03 ? 1.0 : snapped
                                                if abs(next.stereoWidth - 1.0) >= 0.01 { next.isEnabled = true }
                                                env.equalizerSettings = next
                                            }
                                        ),
                                        in: EqualizerSettings.minStereoWidth...EqualizerSettings.maxStereoWidth
                                    )
                                    .tint(AppTheme.accentPrimary)
                                    .disabled(settings.vocalRemovalEnabled)
                                    Text("宽声场")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }

                            Divider().opacity(0.35)

                            Toggle(
                                isOn: Binding(
                                    get: { env.equalizerSettings.vocalRemovalEnabled },
                                    set: { enabled in
                                        var next = env.equalizerSettings
                                        next.vocalRemovalEnabled = enabled
                                        if enabled {
                                            next.vocalBoostEnabled = false
                                            next.isEnabled = true
                                        }
                                        env.equalizerSettings = next
                                    }
                                )
                            ) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("人声消除（KTV 伴奏模式）")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("衰减居中人声频段同时保留 180Hz 以下低频鼓点")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            .tint(AppTheme.accentPrimary)

                            Divider().opacity(0.35)

                            Toggle(
                                isOn: Binding(
                                    get: { env.equalizerSettings.vocalBoostEnabled },
                                    set: { enabled in
                                        var next = env.equalizerSettings
                                        next.vocalBoostEnabled = enabled
                                        if enabled {
                                            next.vocalRemovalEnabled = false
                                            next.isEnabled = true
                                        }
                                        env.equalizerSettings = next
                                    }
                                )
                            ) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("清晰人声增强")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("提亮 1k–4kHz 人声频段，流行与有声书对白更通透")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            .tint(AppTheme.accentPrimary)

                            Divider().opacity(0.35)

                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("独立低音增强（Bass Boost）")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                        Text("叠加 31–125Hz 低频搁架增强，不覆盖自定义 EQ 曲线")
                                            .font(.caption2)
                                            .foregroundStyle(AppTheme.textSecondary)
                                    }
                                    Spacer()
                                    Text("\(Int((settings.bassBoostLevel * 100).rounded()))%")
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(settings.bassBoostLevel >= 0.02 ? AppTheme.accentPrimary : AppTheme.textTertiary)
                                }
                                Slider(
                                    value: Binding(
                                        get: { env.equalizerSettings.bassBoostLevel },
                                        set: { newVal in
                                            var next = env.equalizerSettings
                                            let snapped = (newVal * 20).rounded() / 20
                                            next.bassBoostLevel = snapped < 0.03 ? 0 : snapped
                                            if next.bassBoostLevel >= 0.02 { next.isEnabled = true }
                                            env.equalizerSettings = next
                                        }
                                    ),
                                    in: 0...1
                                )
                                .tint(AppTheme.accentPrimary)
                            }

                            Divider().opacity(0.35)

                            VStack(alignment: .leading, spacing: 8) {
                                Text("空间混响（3D 声场）")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(ReverbPreset.allCases) { room in
                                            let selected = settings.reverbPreset == room
                                            Button {
                                                var next = env.equalizerSettings
                                                next.reverbPreset = room
                                                if room != .off { next.isEnabled = true }
                                                env.equalizerSettings = next
                                            } label: {
                                                Text(room.displayName)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(selected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 6)
                                                    .background(
                                                        selected ? AppTheme.accentInk : AppTheme.surfaceSubtle,
                                                        in: Capsule()
                                                    )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }

                            Divider().opacity(0.35)

                            Toggle(
                                isOn: Binding(
                                    get: { env.equalizerSettings.crossfeedEnabled },
                                    set: { enabled in
                                        var next = env.equalizerSettings
                                        next.crossfeedEnabled = enabled
                                        if enabled { next.isEnabled = true }
                                        env.equalizerSettings = next
                                    }
                                )
                            ) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("耳机交叉馈送（Crossfeed）")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("700Hz 低通模拟自然音箱声场，缓解长时间戴耳机的听觉疲劳")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            .tint(AppTheme.accentPrimary)
                        }
                        .padding(16)
                        .glassCard(cornerRadius: 22)

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("前级播放增益（Preamp）")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("统一调节播放响度（-6 ~ +6 dB），正增益请注意避免削波")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                Spacer()
                                Text(String(format: "%+.1f dB", settings.preampGainDB))
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(abs(settings.preampGainDB) < 0.05 ? AppTheme.textTertiary : AppTheme.accentPrimary)
                            }

                            Slider(
                                value: Binding(
                                    get: { env.equalizerSettings.preampGainDB },
                                    set: { newVal in
                                        var next = env.equalizerSettings
                                        let snapped = (newVal * 2).rounded() / 2
                                        next.preampGainDB = snapped
                                        if abs(snapped) >= 0.05 {
                                            next.isEnabled = true
                                        }
                                        env.equalizerSettings = next
                                    }
                                ),
                                in: EqualizerSettings.minPreampDB...EqualizerSettings.maxPreampDB
                            )
                            .tint(AppTheme.accentPrimary)
                        }
                        .padding(16)
                        .glassCard(cornerRadius: 22)

                        VStack(alignment: .leading, spacing: 14) {
                            Toggle(
                                isOn: Binding(
                                    get: { env.equalizerSettings.loudnessNormalizationEnabled },
                                    set: { enabled in
                                        var next = env.equalizerSettings
                                        next.loudnessNormalizationEnabled = enabled
                                        if enabled { next.isEnabled = true }
                                        env.equalizerSettings = next
                                    }
                                )
                            ) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("动态 RMS 响度均衡")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("实时平滑不同曲目与音源的音量差异，防止切歌忽大忽小")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            .tint(AppTheme.accentPrimary)

                            Divider().opacity(0.35)

                            Toggle(
                                isOn: Binding(
                                    get: { env.equalizerSettings.replayGainEnabled },
                                    set: { enabled in
                                        var next = env.equalizerSettings
                                        next.replayGainEnabled = enabled
                                        if enabled { next.isEnabled = true }
                                        env.equalizerSettings = next
                                    }
                                )
                            ) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("ReplayGain / Sound Check 标签")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("读取本地/离线音频内嵌响度标签并防削波补偿（切歌生效）")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            .tint(AppTheme.accentPrimary)

                            Divider().opacity(0.35)

                            Toggle(
                                isOn: Binding(
                                    get: { env.equalizerSettings.silenceSkipEnabled },
                                    set: { enabled in
                                        var next = env.equalizerSettings
                                        next.silenceSkipEnabled = enabled
                                        if enabled { next.isEnabled = true }
                                        env.equalizerSettings = next
                                    }
                                )
                            ) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("静音跳过（播客 / 尾奏留白）")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("持续静音超过 1.6 秒时自动略过空白段")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            .tint(AppTheme.accentPrimary)

                            Divider().opacity(0.35)

                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("左右声道平衡（L / R）")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Spacer()
                                    Button {
                                        var next = env.equalizerSettings
                                        next.balance = 0
                                        env.equalizerSettings = next
                                    } label: {
                                        Text(balanceLabel(settings.balance))
                                            .font(.caption.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(abs(settings.balance) < 0.01 ? AppTheme.textTertiary : AppTheme.accentPrimary)
                                    }
                                    .buttonStyle(.plain)
                                }

                                HStack(spacing: 10) {
                                    Text("L")
                                        .font(.caption2.bold())
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Slider(
                                        value: Binding(
                                            get: { env.equalizerSettings.balance },
                                            set: { newVal in
                                                var next = env.equalizerSettings
                                                let snapped = (newVal * 20).rounded() / 20
                                                next.balance = abs(snapped) < 0.03 ? 0 : snapped
                                                if abs(next.balance) >= 0.01 {
                                                    next.isEnabled = true
                                                }
                                                env.equalizerSettings = next
                                            }
                                        ),
                                        in: EqualizerSettings.minBalance...EqualizerSettings.maxBalance
                                    )
                                    .tint(AppTheme.accentPrimary)
                                    Text("R")
                                        .font(.caption2.bold())
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                        }
                        .padding(16)
                        .glassCard(cornerRadius: 22)

                        deviceAutoEQCard

                        Button {
                            showParametricEQSheet = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "slider.vertical.3")
                                    .font(.title3)
                                    .foregroundStyle(AppTheme.accentSecondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("可视化参数均衡器（PEQ）与耳机交叉馈送")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("自由拖拽频点/Q 值曲线 · 4 档交叉馈送 · 单声道合并")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                            .padding(16)
                            .glassCard(cornerRadius: 22)
                        }
                        .buttonStyle(.plain)

                        Button {
                            showBatchLoudnessSheet = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "dial.medium.fill")
                                    .font(.title3)
                                    .foregroundStyle(AppTheme.accentMint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("整库 / 整专辑批量 LUFS 响度扫描")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("后台测算单曲与整专辑 Album Gain · 统一响度基准")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                            .padding(16)
                            .glassCard(cornerRadius: 22)
                        }
                        .buttonStyle(.plain)

                        Button {
                            showConvolverSpatialSheet = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "airpodspro.chargingcase.wireless.fill")
                                    .font(.title3)
                                    .foregroundStyle(AppTheme.accentLavender)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("IR 脉冲卷积器与 AirPods 头部追踪")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("实时 FFT 卷积模拟胆机/音乐厅 · 导入 .wav IR · 空间声场")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                            .padding(16)
                            .glassCard(cornerRadius: 22)
                        }
                        .buttonStyle(.plain)

                        Button {
                            showAutoEQPicker = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "waveform.path.ecg")
                                    .font(.title3)
                                    .foregroundStyle(AppTheme.accentPrimary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("AutoEQ 耳机声学库与参数导入")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("内置 36 款热门耳机哈曼补偿 · 支持导入 GraphicEQ / ParametricEQ .txt")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                            .padding(16)
                            .glassCard(cornerRadius: 22)
                        }
                        .buttonStyle(.plain)

                        Text("提示：调节实时生效；AirPlay 隔空播放直传模式下，系统可能会绕过本地音频处理。")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textTertiary)
                            .padding(.horizontal, 4)
                    }
                    .padding(18)
                }
            }
            .navigationTitle("均衡器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重置") {
                        env.equalizerSettings = EqualizerSettings()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .sheet(isPresented: $showAutoEQPicker) {
            AutoEQPickerSheet()
        }
        .sheet(isPresented: $showParametricEQSheet) {
            ParametricEQEditorSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showBatchLoudnessSheet) {
            BatchLoudnessScannerSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showConvolverSpatialSheet) {
            ConvolverAndSpatialSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    private var deviceAutoEQCard: some View {
        let _ = env.deviceEQProfilesRevision
        let activeDevice = env.currentAudioOutputName.isEmpty ? "本机扬声器" : env.currentAudioOutputName
        let savedDevices = env.deviceEQProfileStore.savedDeviceNames
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "headphones")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accentPrimary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("分设备自动切换 EQ")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("当前输出：\(activeDevice)")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
            }

            Toggle(
                isOn: Binding(
                    get: { env.deviceEQAutoSwitchEnabled },
                    set: { env.deviceEQAutoSwitchEnabled = $0 }
                )
            ) {
                Text("切换蓝牙 / 耳机 / 扬声器时自动应用专属曲线")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .tint(AppTheme.accentPrimary)

            Button {
                env.saveCurrentEQForActiveDevice()
            } label: {
                Label("将当前 EQ 保存到「\(activeDevice)」", systemImage: "square.and.arrow.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentInkForeground)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(AppTheme.accentInk, in: Capsule())
            }
            .buttonStyle(.plain)

            if !savedDevices.isEmpty {
                Divider().opacity(0.35)
                VStack(spacing: 8) {
                    ForEach(savedDevices, id: \.self) { deviceName in
                        HStack(spacing: 8) {
                            Button {
                                env.applySavedEQ(forDevice: deviceName)
                            } label: {
                                HStack(spacing: 6) {
                                    Text(deviceName)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                    if deviceName == activeDevice {
                                        GlassBadge(text: "当前", tint: AppTheme.accentMint)
                                    }
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)

                            Button(role: .destructive) {
                                env.removeSavedEQ(forDevice: deviceName)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.accentRose)
                                    .padding(6)
                                    .background(AppTheme.accentRose.opacity(0.10), in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private func activeStatusSummary(_ settings: EqualizerSettings) -> String {
        var parts = [settings.use10BandMode ? "10段 · \(settings.preset.displayName)" : "预设：\(settings.preset.displayName)"]
        if settings.headphoneProfile != .none {
            parts.append(settings.headphoneProfile.displayName)
        }
        if settings.vocalRemovalEnabled {
            parts.append("伴奏模式")
        } else if abs(settings.stereoWidth - 1.0) >= 0.01 {
            parts.append("声场 \(Int((settings.stereoWidth * 100).rounded()))%")
        }
        if settings.effectiveCrossfeedPreset != .off {
            parts.append("交叉馈送·\(settings.effectiveCrossfeedPreset.displayName)")
        }
        if settings.parametricEQEnabled && settings.parametricBands.contains(where: { $0.enabled && abs($0.gainDB) >= 0.05 }) {
            let activeCount = settings.parametricBands.filter { $0.enabled && abs($0.gainDB) >= 0.05 }.count
            parts.append("PEQ(\(activeCount)段)")
        }
        if settings.monoDownmixEnabled {
            parts.append("单声道")
        }
        if abs(settings.preampGainDB) >= 0.05 {
            parts.append(String(format: "前级 %+.1f dB", settings.preampGainDB))
        }
        if settings.loudnessNormalizationEnabled {
            parts.append("RMS 均衡")
        }
        if settings.replayGainEnabled {
            parts.append("ReplayGain")
        }
        if settings.silenceSkipEnabled {
            parts.append("静音跳过")
        }
        if abs(settings.balance) >= 0.01 {
            parts.append(balanceLabel(settings.balance))
        }
        return parts.joined(separator: " · ")
    }

    private func balanceLabel(_ balance: Double) -> String {
        if abs(balance) < 0.01 { return "居中" }
        let pct = Int((abs(balance) * 100).rounded())
        return balance < 0 ? "偏左 \(pct)%" : "偏右 \(pct)%"
    }
}

enum TrackSortOption: String, CaseIterable, Identifiable {
    case defaultOrder
    case title
    case artist

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .defaultOrder: return "默认排序"
        case .title: return "按歌名"
        case .artist: return "按歌手"
        }
    }

    func apply(to tracks: [Track], query: String) -> [Track] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [Track]
        if trimmed.isEmpty {
            filtered = tracks
        } else {
            filtered = tracks.filter {
                $0.title.localizedCaseInsensitiveContains(trimmed)
                    || $0.artist.localizedCaseInsensitiveContains(trimmed)
                    || ($0.album?.localizedCaseInsensitiveContains(trimmed) == true)
            }
        }
        switch self {
        case .defaultOrder:
            return filtered
        case .title:
            return filtered.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist:
            return filtered.sorted {
                let cmp = $0.artist.localizedStandardCompare($1.artist)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
    }
}

struct BatchAddToPlaylistSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    let tracks: [Track]

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()
                List {
                    if env.libraryStore.playlists.isEmpty {
                        ContentUnavailableView(
                            "暂无自建歌单",
                            systemImage: "music.note.list",
                            description: Text("请先在曲库页创建一个歌单")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(env.libraryStore.playlists, id: \.playlistId) { playlist in
                            Button {
                                guard env.libraryStore.addTracks(tracks, toPlaylist: playlist.playlistId) else { return }
                                dismiss()
                            } label: {
                                HStack {
                                    Text(playlist.name)
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Spacer()
                                    Text("\(playlist.decodedTracks().count) 首")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .libraryWriteFeedback(env.libraryStore)
            .navigationTitle("批量加入歌单（\(tracks.count) 首）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
