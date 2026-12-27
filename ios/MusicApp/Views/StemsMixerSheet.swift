import MusicCore
import SwiftUI
import UniformTypeIdentifiers

/// Studio 4-Track AI Stems Separation & Synchronized Multi-Track Mixer Sheet.
struct StemsMixerSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let initialTrack: Track?

    @State private var configStore: StemsConfigurationStore
    @State private var stemsPlayer = FourTrackStemsPlayer()

    @State private var pickedLocalURL: URL?
    @State private var pickedLocalDisplayName: String?

    @State private var bearerTokenInput: String = ""
    @State private var showBearerToken = false
    @State private var demucsHealthStatus: String?
    @State private var isTestingDemucsHealth = false

    @State private var isSeparating = false
    @State private var separationProgress: Double = 0
    @State private var separationTask: Task<Void, Never>?
    @State private var separationID = UUID()
    @State private var modelTask: Task<Void, Never>?
    @State private var modelCheck: String?
    @State private var healthTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @State private var statusMessage: String?

    @State private var isDraggingScrubber = false
    @State private var scrubberDraftTime: TimeInterval = 0
    @State private var showCoreMLImporter = false

    init(initialTrack: Track? = nil, configStore: StemsConfigurationStore = .shared) {
        self.initialTrack = initialTrack
        self._configStore = State(initialValue: configStore)
    }

    private var activeTrack: Track? {
        initialTrack ?? env.playerService.currentTrack
    }

    private var activeSourceTitle: String {
        if let pickedLocalDisplayName {
            return pickedLocalDisplayName
        }
        return activeTrack?.title ?? "未选择曲目"
    }

    private var activeSourceSubtitle: String {
        if let pickedLocalURL {
            return "本地文件 · \(pickedLocalURL.pathExtension.uppercased())"
        }
        if let track = activeTrack {
            return track.artist
        }
        return "可选择当前播放歌曲或本地音频文件"
    }

    private var activeTrackKey: String? {
        if let pickedLocalURL {
            return "local-file::\(StemsCachePaths.trackHash(for: pickedLocalURL.standardizedFileURL.path))"
        }
        guard let track = activeTrack else { return nil }
        return "\(track.sourceId)::\(track.id)"
    }

    private struct SourceSelection: Equatable {
        let key: String?
        let mode: StemsBackendMode
        let server: String
    }

    private var selection: SourceSelection {
        SourceSelection(key: activeTrackKey, mode: configStore.backendMode, server: configStore.demucsServerURL)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: activeTrack?.artworkURL,
                    artworkOpacity: 0.22
                )

                ScrollView {
                    VStack(spacing: 16) {
                        sourceHeaderCard
                        separationActionCard

                        if stemsPlayer.loadedBundle != nil {
                            presetsStrip
                            mixerConsoleCard
                            transportControlCard
                        }

                        backendConfigCard

                        if let statusMessage {
                            Label(statusMessage, systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentMint)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .glassCard(cornerRadius: 14)
                        }

                        if let err = errorMessage ?? stemsPlayer.lastError {
                            Label(err, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentRose)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .glassCard(cornerRadius: 14)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 32)
                }
            }
            .navigationTitle("4 轨分轨混音台")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                bearerTokenInput = configStore.loadDemucsBearerToken()
                configStore.refreshCacheStats()
                configStore.refreshInstalledCoreMLModels()
                reloadSelectedSource()
            }
            .onChange(of: selection) { _, _ in reloadSelectedSource() }
            .onDisappear {
                cancelSeparation()
                modelTask?.cancel()
                healthTask?.cancel()
                stemsPlayer.stop()
            }
            .fileImporter(
                isPresented: $showCoreMLImporter,
                allowedContentTypes: coreMLContentTypes,
                allowsMultipleSelection: false
            ) { result in
                handleCoreMLImport(result)
            }
        }
    }

    // MARK: - Source Track Card

    private var sourceHeaderCard: some View {
        HStack(spacing: 12) {
            if let track = activeTrack, pickedLocalURL == nil {
                ArtworkView(url: track.artworkURL, seed: track.id, cornerRadius: 12)
                    .frame(width: 50, height: 50)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(AppTheme.lavenderGradient)
                        .frame(width: 50, height: 50)
                    Image(systemName: "waveform.and.magnifyingglass")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(activeSourceTitle)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Text(activeSourceSubtitle)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                DocumentPickerPresenter.shared.present(mode: .audioFiles) { urls in
                    guard let first = urls.first else { return }
                    let sameFile = first == pickedLocalURL
                    pickedLocalURL = first
                    pickedLocalDisplayName = first.deletingPathExtension().lastPathComponent
                    if sameFile { reloadSelectedSource() }
                }
            } label: {
                Label("选音频", systemImage: "folder.badge.plus")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(AppTheme.surfacePill, in: Capsule())
                    .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
            }
            .buttonStyle(TactileScaleButtonStyle())
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    // MARK: - Separation Action Card

    private var separationActionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(configStore.backendMode.shortLabel)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(stemsPlayer.loadedBundle != nil
                         ? "4 轨已就绪（人声 / 鼓点 / 贝斯 / 伴奏）"
                         : "一键分离为独立 4 轨同步混音")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                if let bundle = stemsPlayer.loadedBundle {
                    GlassBadge(
                        text: bundle.backendMode.shortLabel,
                        tint: AppTheme.accentMint
                    )
                }
            }

            if isSeparating {
                VStack(spacing: 8) {
                    ProgressView(value: separationProgress, total: 1.0)
                        .tint(AppTheme.accentPrimary)
                    HStack {
                        Text("正在分轨处理… \(Int((separationProgress * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(AppTheme.textSecondary)
                        Spacer()
                        Button("取消", role: .destructive) {
                            cancelSeparation()
                            statusMessage = nil
                            errorMessage = StemsSeparationError.cancelled.localizedDescription
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Button {
                        startSeparation(forceRecompute: stemsPlayer.loadedBundle != nil)
                    } label: {
                        Label(
                            stemsPlayer.loadedBundle == nil ? "开始 4 轨分轨" : "重新 4 轨分轨",
                            systemImage: "sparkles"
                        )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(AppTheme.primaryGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                    .disabled(activeTrackKey == nil)

                    if pickedLocalURL != nil && activeTrack != nil {
                        Button {
                            pickedLocalURL = nil
                            pickedLocalDisplayName = nil
                        } label: {
                            Text("回当前曲")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 12)
                                .background(AppTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Quick Studio Presets

    private var presetsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(StemsMixerPreset.allCases) { preset in
                    let isSelected = stemsPlayer.mixerState.matchingPreset == preset
                    Button {
                        stemsPlayer.applyMixerState(preset.mixerState)
                    } label: {
                        Label(preset.displayName, systemImage: preset.icon)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isSelected ? .white : AppTheme.textPrimary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(
                                isSelected
                                    ? AnyShapeStyle(AppTheme.primaryGradient)
                                    : AnyShapeStyle(AppTheme.surfacePill),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isSelected ? Color.clear : AppTheme.borderHairline,
                                    lineWidth: 0.7
                                )
                            )
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                }
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: - 4 Studio Channel Strips

    private var mixerConsoleCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("录音室 4 轨调音台", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Button("重置 100%") {
                    stemsPlayer.applyMixerState(.original)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.accentPrimary)
            }

            ForEach(StemTrackKind.allCases) { kind in
                channelStripRow(for: kind)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private func channelStripRow(for kind: StemTrackKind) -> some View {
        let state = stemsPlayer.mixerState.channel(for: kind)
        let effective = stemsPlayer.mixerState.effectiveGain(for: kind)
        let isEffectivelySilent = effective <= 0.001
        let stemColor = Self.color(fromHex: kind.colorHex)
        let meter = Double(stemsPlayer.meterLevels[kind] ?? 0)

        return VStack(spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(stemColor.opacity(isEffectivelySilent ? 0.10 : 0.22))
                        .frame(width: 34, height: 34)
                    Image(systemName: kind.icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isEffectivelySilent ? AppTheme.textTertiary : stemColor)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(kind.displayName)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(isEffectivelySilent ? AppTheme.textTertiary : AppTheme.textPrimary)
                        Text("\(Int((state.gain * 100).rounded()))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(isEffectivelySilent ? AppTheme.textTertiary : stemColor)
                            .onTapGesture(count: 2) {
                                var next = stemsPlayer.mixerState
                                next.setGain(1.0, for: kind)
                                stemsPlayer.applyMixerState(next)
                            }
                    }

                    // Real-time VU Peak Meter Bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(AppTheme.surfaceSubtle)
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [stemColor.opacity(0.65), stemColor],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(0, geo.size.width * CGFloat(min(1.0, meter))))
                                .animation(.linear(duration: 0.05), value: meter)
                        }
                    }
                    .frame(height: 5)
                }

                Spacer(minLength: 4)

                // Solo (S) Button
                Button {
                    var next = stemsPlayer.mixerState
                    next.toggleSolo(for: kind)
                    stemsPlayer.applyMixerState(next)
                } label: {
                    Text("S")
                        .font(.caption.weight(.black))
                        .foregroundStyle(state.isSoloed ? Color.black : AppTheme.textSecondary)
                        .frame(width: 32, height: 32)
                        .background(
                            state.isSoloed
                                ? Color(red: 0.98, green: 0.76, blue: 0.18)
                                : AppTheme.surfaceSubtle,
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                        .shadow(
                            color: state.isSoloed ? Color.orange.opacity(0.45) : .clear,
                            radius: 6
                        )
                }
                .buttonStyle(TactileScaleButtonStyle())
                .accessibilityLabel("独奏\(kind.displayName)")

                // Mute (M) Button
                Button {
                    var next = stemsPlayer.mixerState
                    next.toggleMute(for: kind)
                    stemsPlayer.applyMixerState(next)
                } label: {
                    Text("M")
                        .font(.caption.weight(.black))
                        .foregroundStyle(state.isMuted ? .white : AppTheme.textSecondary)
                        .frame(width: 32, height: 32)
                        .background(
                            state.isMuted ? AppTheme.accentRose : AppTheme.surfaceSubtle,
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                        .shadow(
                            color: state.isMuted ? AppTheme.accentRose.opacity(0.45) : .clear,
                            radius: 6
                        )
                }
                .buttonStyle(TactileScaleButtonStyle())
                .accessibilityLabel("静音\(kind.displayName)")
            }

            Slider(
                value: Binding(
                    get: { Double(state.gain) },
                    set: { newValue in
                        var next = stemsPlayer.mixerState
                        next.setGain(Float(newValue), for: kind)
                        stemsPlayer.applyMixerState(next)
                    }
                ),
                in: Double(StemChannelState.minGain)...Double(StemChannelState.maxGain)
            )
            .tint(isEffectivelySilent ? AppTheme.textTertiary : stemColor)
        }
        .padding(12)
        .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Synchronized Transport Bar

    private var transportControlCard: some View {
        VStack(spacing: 12) {
            Slider(
                value: Binding(
                    get: { isDraggingScrubber ? scrubberDraftTime : stemsPlayer.currentTime },
                    set: { scrubberDraftTime = $0 }
                ),
                in: 0...max(0.1, stemsPlayer.duration),
                onEditingChanged: { editing in
                    isDraggingScrubber = editing
                    if !editing {
                        stemsPlayer.seek(to: scrubberDraftTime)
                    }
                }
            )
            .tint(AppTheme.accentPrimary)

            HStack {
                Text(formatDuration(isDraggingScrubber ? scrubberDraftTime : stemsPlayer.currentTime))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                Text(formatDuration(stemsPlayer.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
            }

            HStack(spacing: 20) {
                Button {
                    stemsPlayer.seek(to: 0)
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.headline)
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(AppTheme.surfacePill, in: Circle())
                }
                .buttonStyle(TactileScaleButtonStyle())

                Button {
                    if !stemsPlayer.isPlaying {
                        // Automatically pause main player so stems preview never overlaps
                        if env.playerService.status == .playing {
                            env.playerService.pause()
                        }
                        stemsPlayer.play()
                    } else {
                        stemsPlayer.pause()
                    }
                } label: {
                    Image(systemName: stemsPlayer.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 58, height: 58)
                        .background(AppTheme.primaryGradient, in: Circle())
                }
                .buttonStyle(TactileScaleButtonStyle())

                Button {
                    stemsPlayer.seek(to: min(stemsPlayer.duration, stemsPlayer.currentTime + 10))
                } label: {
                    Image(systemName: "goforward.10")
                        .font(.headline)
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(AppTheme.surfacePill, in: Circle())
                }
                .buttonStyle(TactileScaleButtonStyle())
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Backend Selector & Configuration Card

    private var backendConfigCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("分轨引擎设置")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(AppTheme.textPrimary)

            Picker("分轨后端", selection: Binding(
                get: { configStore.backendMode },
                set: { configStore.backendMode = $0 }
            )) {
                ForEach(StemsBackendMode.allCases) { mode in
                    Text(mode.shortLabel).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Text(configStore.backendMode.subtitle)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)

            if configStore.backendMode == .selfHostedDemucs {
                demucsServerConfigFields
            }

            DisclosureGroup("CoreML 模型兼容性检查") {
                Text("可读取模型的输入和输出。这里不执行分轨，已导入的模型不会改变上方分轨方式。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                coreMLSlotConfigFields
                if let modelCheck { Text(modelCheck).font(.caption) }
            }
            .font(.subheadline)

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("本地分轨缓存")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("\(configStore.cachedBundleCount) 首 · \(ByteCountFormatter.string(fromByteCount: configStore.cachedStemsBytes, countStyle: .file))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                Button("清空缓存", role: .destructive) {
                    cancelSeparation()
                    stemsPlayer.stop()
                    do {
                        try configStore.clearCache()
                        errorMessage = nil
                        statusMessage = "已清空本地分轨缓存"
                    } catch {
                        statusMessage = nil
                        errorMessage = "分轨缓存清理失败：\(error.localizedDescription)"
                    }
                }
                .font(.caption.weight(.semibold))
                .disabled(configStore.cachedStemsBytes == 0 || isSeparating)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private var demucsServerConfigFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("服务地址，如 http://192.168.1.10:8765", text: Binding(
                get: { configStore.demucsServerURL },
                set: { configStore.demucsServerURL = $0 }
            ))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
            .font(.caption)
            .padding(10)
            .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 8) {
                Group {
                    if showBearerToken {
                        TextField("Bearer 密钥（可选）", text: $bearerTokenInput)
                    } else {
                        SecureField("Bearer 密钥（可选）", text: $bearerTokenInput)
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.caption)
                .onChange(of: bearerTokenInput) { _, newValue in
                    configStore.saveDemucsBearerToken(newValue)
                }

                Button {
                    showBearerToken.toggle()
                } label: {
                    Image(systemName: showBearerToken ? "eye.slash" : "eye")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .padding(10)
            .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack {
                Button {
                    testDemucsServerHealth()
                } label: {
                    if isTestingDemucsHealth {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("测试服务连接", systemImage: "bolt.horizontal.circle")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isTestingDemucsHealth || isSeparating)

                Spacer()

                if let demucsHealthStatus {
                    Text(demucsHealthStatus)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
        }
    }

    private var coreMLSlotConfigFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            if configStore.installedCoreMLModels.isEmpty {
                Text("尚未导入本地 CoreML 模型。点击下方导入你自行转换的 .mlmodelc / .mlpackage 模型包（不占用主 App 包体积）。")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textSecondary)
            } else {
                ForEach(configStore.installedCoreMLModels) { model in
                    HStack {
                        Image(systemName: configStore.importedCoreMLModelName == model.name ? "checkmark.circle.fill" : "cube.box")
                            .foregroundStyle(AppTheme.accentPrimary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text(ByteCountFormatter.string(fromByteCount: model.sizeBytes, countStyle: .file))
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            modelTask?.cancel()
                            do {
                                try configStore.removeCoreMLModel(named: model.name)
                                modelCheck = nil
                            } catch { modelCheck = error.localizedDescription }
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                        }
                    }
                    .padding(10)
                    .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onTapGesture { inspectModel(name: model.name) }
                }
            }

            Button {
                showCoreMLImporter = true
            } label: {
                Label("导入并检查 .mlmodelc / .mlpackage", systemImage: "square.and.arrow.down")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: - Actions

    private var coreMLContentTypes: [UTType] {
        var types: [UTType] = [.folder, .package, .data]
        for ext in ["mlmodelc", "mlpackage"] {
            if let ut = UTType(filenameExtension: ext), !types.contains(ut) {
                types.insert(ut, at: 0)
            }
        }
        return types
    }

    private func cancelSeparation() {
        separationID = UUID()
        separationTask?.cancel()
        separationTask = nil
        isSeparating = false
    }

    private func reloadSelectedSource() {
        healthTask?.cancel()
        isTestingDemucsHealth = false
        demucsHealthStatus = nil
        startSeparation(forceRecompute: false, cacheOnly: true)
    }

    private func startSeparation(forceRecompute: Bool, cacheOnly: Bool = false) {
        cancelSeparation()
        stemsPlayer.stop()
        errorMessage = nil
        statusMessage = nil
        let requested = selection
        guard let trackKey = requested.key else {
            if !cacheOnly { errorMessage = StemsSeparationError.sourceFileUnavailable.localizedDescription }
            return
        }
        let id = separationID
        isSeparating = !cacheOnly
        separationProgress = 0.02
        let pickedURL = pickedLocalURL
        let track = activeTrack
        let quality = env.playerService.activeQuality ?? env.playerService.preferredQuality

        separationTask = Task { @MainActor in
            defer {
                if separationID == id {
                    isSeparating = false
                    separationTask = nil
                }
            }
            let progress: @Sendable (Double) -> Void = { fraction in
                Task { @MainActor in
                    guard separationID == id, isSeparating else { return }
                    separationProgress = max(separationProgress, min(1, fraction))
                }
            }
            @MainActor func resolve(_ url: URL) async throws -> SeparatedStemsBundle? {
                try Task.checkCancellation()
                guard selection == requested else { throw CancellationError() }
                if cacheOnly { return configStore.cachedBundle(for: trackKey, sourceURL: url) }
                return try await configStore.separate(sourceURL: url, trackKey: trackKey,
                                                      forceRecompute: forceRecompute, progress: progress)
            }
            do {
                let bundle: SeparatedStemsBundle?
                if let pickedURL {
                    let accessed = pickedURL.startAccessingSecurityScopedResource()
                    defer { if accessed { pickedURL.stopAccessingSecurityScopedResource() } }
                    bundle = try await resolve(pickedURL)
                } else if let track, track.sourceKind == .local {
                    bundle = try await env.localLibraryManager.withTransientLocalURL(
                        for: track, downloadIfNeeded: !cacheOnly, resolve
                    )
                } else if let track, let source = env.downloadManager.localMediaSource(for: track)
                    ?? env.streamCacheManager.completeCachedSource(for: track, quality: quality) {
                    bundle = try await resolve(source.url)
                } else {
                    throw StemsSeparationError.sourceFileUnavailable
                }
                guard !Task.isCancelled, separationID == id, selection == requested, let bundle else { return }
                try stemsPlayer.load(bundle: bundle)
                if !cacheOnly { statusMessage = "分轨完成，已载入 4 轨同步调音台" }
            } catch {
                guard !Task.isCancelled, separationID == id, selection == requested else { return }
                if !cacheOnly { errorMessage = "分轨失败：\(LogRedactor.redact(error.localizedDescription))" }
            }
        }
    }

    private func testDemucsServerHealth() {
        isTestingDemucsHealth = true
        demucsHealthStatus = nil
        let rawURL = configStore.demucsServerURL
        let token = bearerTokenInput

        healthTask?.cancel()
        healthTask = Task { @MainActor in
            defer { if !Task.isCancelled { isTestingDemucsHealth = false } }
            do {
                let url = try SelfHostedDemucsClient.normalizedBaseURL(from: rawURL)
                let client = SelfHostedDemucsClient()
                let health = try await client.checkHealth(serverURL: url, bearerToken: token.isEmpty ? nil : token)
                guard !Task.isCancelled, configStore.demucsServerURL == rawURL else { return }
                if configStore.demucsModel != health.model {
                    configStore.demucsModel = health.model
                    startSeparation(forceRecompute: false, cacheOnly: true)
                }
                let modelName = health.model ?? "demucs"
                demucsHealthStatus = "连接成功 · \(modelName)"
            } catch {
                guard !Task.isCancelled else { return }
                demucsHealthStatus = "连接失败：\(LogRedactor.redact(error.localizedDescription))"
            }
        }
    }

    private func handleCoreMLImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            if let first = urls.first { inspectModel(name: first.lastPathComponent, importURL: first) }
        case .failure(let error):
            modelCheck = "导入失败：\(error.localizedDescription)"
        }
    }

    private func inspectModel(name: String, importURL: URL? = nil) {
        modelTask?.cancel()
        modelCheck = "正在检查模型…"
        modelTask = Task { @MainActor in
            do {
                let summary: String
                if let importURL {
                    summary = try await configStore.coreMLStore.importAndInspect(from: importURL)
                    configStore.refreshInstalledCoreMLModels()
                } else {
                    summary = try await configStore.coreMLStore.inspectModelSummary(named: name)
                }
                guard !Task.isCancelled else { return }
                configStore.importedCoreMLModelName = name
                modelCheck = "\(name) 可加载。\(summary)"
            } catch {
                guard !Task.isCancelled else { return }
                modelCheck = "模型检查失败：\(error.localizedDescription)"
            }
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private static func color(fromHex hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return AppTheme.accentPrimary
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}
