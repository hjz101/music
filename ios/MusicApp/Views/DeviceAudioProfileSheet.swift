import MusicCore
import SwiftUI

/// Manages per-audio-output-device DSP profiles bound to hardware route UID & portName:
/// AutoEQ preset, preamp gain, ReplayGain mode & target LUFS, independent pitch shift, and silence trim.
struct DeviceAudioProfileSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var activeRoute: AudioRouteDescriptor = .currentActiveRoute()
    @State private var customAutoEQProfiles: [AutoEQProfile] = []
    @State private var selectedAutoEQId: String = ""
    @State private var preampDB: Double = 0.0
    @State private var replayGainMode: ReplayGainMode = .track
    @State private var targetLUFS: Double = LoudnessSettings.defaultTargetLUFS
    @State private var pitchSemitones: Double = 0.0
    @State private var silenceTrimEnabled: Bool = false
    @State private var statusBanner: String?

    private let customAutoEQStore = CustomAutoEQStore()
    private let onProfileApplied: ((DeviceAudioProfile) -> Void)?

    init(onProfileApplied: ((DeviceAudioProfile) -> Void)? = nil) {
        self.onProfileApplied = onProfileApplied
    }

    private var allAutoEQProfiles: [AutoEQProfile] {
        customAutoEQProfiles + AutoEQCatalog.builtInProfiles
    }

    private var suggestedAutoEQ: AutoEQProfile? {
        AutoEQCatalog.matchConnectedDevice(activeRoute.displayTitle, customProfiles: customAutoEQProfiles)
    }

    private var savedProfiles: [DeviceAudioProfile] {
        let _ = env.deviceEQProfilesRevision
        return env.deviceEQProfileStore.allAudioProfiles
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        activeDeviceCard
                        editorCard

                        if let statusBanner {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(AppTheme.accentMint)
                                Text(statusBanner)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassCard(cornerRadius: 16)
                        }

                        savedDevicesCard
                    }
                    .padding(18)
                }
            }
            .navigationTitle("分设备音频配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                loadInitialState()
            }
        }
    }

    // MARK: - Active Device Header

    private var activeDeviceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: iconForPortType(activeRoute.portType))
                    .font(.title2)
                    .foregroundStyle(AppTheme.accentPrimary)
                    .frame(width: 44, height: 44)
                    .background(AppTheme.surfacePill, in: Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text(activeRoute.displayTitle)
                        .font(.headline)
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    Text("路由类型：\(activeRoute.portType)\(activeRoute.uid.isEmpty ? "" : " · UID 已识别")")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    refreshActiveRoute()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(8)
                        .background(AppTheme.surfacePill, in: Circle())
                }
                .buttonStyle(.plain)
            }

            Toggle(
                isOn: Binding(
                    get: { env.deviceEQAutoSwitchEnabled },
                    set: { env.deviceEQAutoSwitchEnabled = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("切换输出设备时自动恢复配置")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("优先匹配硬件 UID，其次匹配设备名称")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            if let suggested = suggestedAutoEQ, selectedAutoEQId != suggested.id {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(AppTheme.accentMint)
                    Text("推荐 AutoEQ：\(suggested.displayName)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    Button("选用") {
                        selectedAutoEQId = suggested.id
                        preampDB = suggested.preampDB
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentInkForeground)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(AppTheme.accentInk, in: Capsule())
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Profile Editor Card

    private var editorCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("绑定到「\(activeRoute.displayTitle)」的 DSP 参数")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)

            // AutoEQ Preset Picker
            HStack {
                Text("AutoEQ 耳机补偿")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                Picker("AutoEQ 预设", selection: $selectedAutoEQId) {
                    Text("保持当前 EQ 曲线").tag("")
                    ForEach(allAutoEQProfiles) { profile in
                        Text(profile.displayName).tag(profile.id)
                    }
                }
                .pickerStyle(.menu)
                .tint(AppTheme.accentPrimary)
                .onChange(of: selectedAutoEQId) { _, newId in
                    if let matched = allAutoEQProfiles.first(where: { $0.id == newId }) {
                        preampDB = matched.preampDB
                    }
                }
            }

            // Preamp Slider
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("前级增益 (Preamp)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Text(String(format: "%+.1f dB", preampDB))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
                Slider(value: $preampDB, in: EqualizerSettings.minPreampDB...EqualizerSettings.maxPreampDB, step: 0.5)
                    .tint(AppTheme.accentPrimary)
            }

            Divider().opacity(0.35)

            // ReplayGain Mode & Target LUFS
            VStack(alignment: .leading, spacing: 8) {
                Text("ReplayGain / 响度均衡")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textSecondary)

                Picker("ReplayGain 模式", selection: $replayGainMode) {
                    ForEach(ReplayGainMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if replayGainMode != .off {
                    HStack(spacing: 6) {
                        Text("目标响度")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                        Spacer()
                        ForEach(LoudnessSettings.supportedTargetPresets, id: \.self) { lufs in
                            let selected = abs(targetLUFS - lufs) < 0.25
                            Button {
                                targetLUFS = lufs
                            } label: {
                                Text("\(Int(lufs)) LUFS")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(selected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(selected ? AppTheme.accentInk : AppTheme.surfacePill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Divider().opacity(0.35)

            // Pitch Shift & Silence Trim
            HStack {
                Text("独立变调")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                Stepper(
                    value: $pitchSemitones,
                    in: PitchShiftSettings.minSemitones...PitchShiftSettings.maxSemitones,
                    step: 1
                ) {
                    Text(abs(pitchSemitones) < 0.05 ? "原调" : String(format: "%+d 半音", Int(pitchSemitones.rounded())))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(abs(pitchSemitones) < 0.05 ? AppTheme.textSecondary : AppTheme.accentPrimary)
                }
                .fixedSize()
            }

            Toggle(isOn: $silenceTrimEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动跳过首尾静音")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("无缝衔接曲目，过滤片头片尾长时间空白")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            Button {
                saveAndApplyCurrentProfile()
            } label: {
                Label("保存并应用到「\(activeRoute.displayTitle)」", systemImage: "square.and.arrow.down.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accentInkForeground)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(AppTheme.accentInk, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Saved Devices List

    private var savedDevicesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("已保存的设备配置（\(savedProfiles.count)）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
            }

            if savedProfiles.isEmpty {
                Text("尚未保存任何设备专属配置。连接耳机、车载蓝牙或音箱后点击上方按钮即可绑定。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 10) {
                    ForEach(savedProfiles) { profile in
                        let isCurrent = isProfileMatchingActiveRoute(profile)
                        HStack(spacing: 10) {
                            Button {
                                applyProfile(profile)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(profile.portName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .lineLimit(1)
                                        if isCurrent {
                                            GlassBadge(text: "当前", tint: AppTheme.accentMint)
                                        }
                                    }
                                    Text(profileDetailSummary(profile))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)

                            Button(role: .destructive) {
                                env.deviceEQProfileStore.removeAudioProfile(id: profile.id)
                                env.deviceEQProfilesRevision &+= 1
                                statusBanner = "已删除「\(profile.portName)」配置"
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.accentRose)
                                    .padding(8)
                                    .background(AppTheme.accentRose.opacity(0.10), in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Actions

    private func loadInitialState() {
        customAutoEQProfiles = customAutoEQStore.loadAll()
        refreshActiveRoute()
    }

    private func refreshActiveRoute() {
        var detected = AudioRouteDescriptor.currentActiveRoute()
        if !env.currentAudioOutputName.isEmpty && detected.portName == "本机扬声器" {
            detected = AudioRouteDescriptor(uid: detected.uid, portName: env.currentAudioOutputName, portType: detected.portType)
        }
        activeRoute = detected
        if let existing = env.deviceEQProfileStore.audioProfile(for: detected) {
            selectedAutoEQId = existing.autoEQProfileId ?? ""
            preampDB = existing.preampDB
            replayGainMode = existing.replayGainMode
            targetLUFS = existing.targetLUFS
            pitchSemitones = existing.pitchShift.semitones
            silenceTrimEnabled = existing.silenceTrimEnabled
        } else {
            let eq = env.equalizerSettings
            selectedAutoEQId = ""
            preampDB = eq.preampGainDB
            replayGainMode = eq.replayGainEnabled ? eq.replayGainMode : .off
            targetLUFS = eq.targetLUFS
            pitchSemitones = eq.pitchShift.semitones
            silenceTrimEnabled = eq.silenceSkipEnabled
        }
    }

    private func saveAndApplyCurrentProfile() {
        let selectedAutoEQ = allAutoEQProfiles.first { $0.id == selectedAutoEQId }
        let pitch = PitchShiftSettings(semitones: pitchSemitones)
        let saved = env.deviceEQProfileStore.captureCurrentProfile(
            for: activeRoute,
            equalizerSettings: env.equalizerSettings,
            autoEQ: selectedAutoEQ,
            preampDB: preampDB,
            replayGainMode: replayGainMode,
            targetLUFS: targetLUFS,
            pitchShift: pitch,
            silenceTrimEnabled: silenceTrimEnabled
        )
        env.equalizerSettings = saved.resolvedEqualizerSettings()
        env.deviceEQProfilesRevision &+= 1
        onProfileApplied?(saved)
        statusBanner = "已保存并应用「\(saved.portName)」音频配置"
    }

    private func applyProfile(_ profile: DeviceAudioProfile) {
        selectedAutoEQId = profile.autoEQProfileId ?? ""
        preampDB = profile.preampDB
        replayGainMode = profile.replayGainMode
        targetLUFS = profile.targetLUFS
        pitchSemitones = profile.pitchShift.semitones
        silenceTrimEnabled = profile.silenceTrimEnabled
        env.equalizerSettings = profile.resolvedEqualizerSettings()
        onProfileApplied?(profile)
        statusBanner = "已切换到「\(profile.portName)」音频配置"
    }

    private func isProfileMatchingActiveRoute(_ profile: DeviceAudioProfile) -> Bool {
        if let uid = profile.routeUID, !uid.isEmpty, !activeRoute.uid.isEmpty, uid == activeRoute.uid {
            return true
        }
        return profile.portName.caseInsensitiveCompare(activeRoute.displayTitle) == .orderedSame
    }

    private func profileDetailSummary(_ profile: DeviceAudioProfile) -> String {
        var parts: [String] = []
        if let autoEQ = profile.autoEQDisplayName, !autoEQ.isEmpty {
            parts.append("AutoEQ: \(autoEQ)")
        } else {
            parts.append("EQ: \(profile.equalizerSettings.preset.displayName)")
        }
        parts.append(String(format: "Preamp %+.1f dB", profile.preampDB))
        if profile.replayGainMode != .off {
            parts.append("RG \(profile.replayGainMode.displayName) (\(Int(profile.targetLUFS)) LUFS)")
        }
        if profile.pitchShift.isActive {
            parts.append("变调 \(profile.pitchShift.formattedLabel)")
        }
        if profile.silenceTrimEnabled {
            parts.append("跳过静音")
        }
        return parts.joined(separator: " · ")
    }

    private func iconForPortType(_ portType: String) -> String {
        let lower = portType.lowercased()
        if lower.contains("bluetooth") { return "airpodspro" }
        if lower.contains("headphone") { return "headphones" }
        if lower.contains("car") { return "car.fill" }
        if lower.contains("usb") { return "cable.connector" }
        return "hifispeaker.fill"
    }
}
