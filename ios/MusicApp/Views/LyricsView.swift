import MusicCore
import SwiftUI

struct LyricsView: View {
    @Environment(AppEnvironment.self) private var env

    let track: Track?
    let document: LyricDocument?
    let player: AudioPlayerService
    @Binding var lyricOffsetSeconds: Double
    var hasCustomLyric: Bool = false
    let onTapBackground: () -> Void
    var onImportLRC: (() -> Void)? = nil
    var onRemoveCustomLRC: (() -> Void)? = nil
    var onPickLyricSource: (() -> Void)? = nil
    var isPiPSupported: Bool = false
    var isPiPActive: Bool = false
    var pipErrorMessage: String? = nil
    var onTogglePiP: (() -> Void)? = nil
    var onLyricsTranslated: ((LyricDocument) -> Void)? = nil

    @AppStorage(LyricColorPreset.lyricFontScaleStorageKey) private var fontScale: Double = 1.0
    @AppStorage(LyricColorPreset.lyricFontIdStorageKey) private var lyricFontId: String = AppFontChoice.followGlobalToken
    @AppStorage(LyricColorPreset.presetStorageKey) private var lyricColorPresetRaw: String = LyricColorPreset.followArtwork.rawValue
    @AppStorage(LyricColorPreset.customHexStorageKey) private var lyricCustomColorHex: String = "#737AF5"
    @AppStorage("com.hjz101.music.lyricDisplayMode") private var lyricDisplayModeRaw: String = LyricDisplayMode.bilingual.rawValue
    @AppStorage("com.hjz101.music.lyricPronunciationMode") private var pronunciationModeRaw: String = LyricPronunciationMode.off.rawValue
    @State private var showSearchBar = false
    @State private var searchQuery = ""
    @State private var showShareCard = false
    @State private var showStyleSheet = false
    @State private var showPhoneticSettingsSheet = false
    @State private var showSpeechToLyricsSheet = false
    @State private var phoneticAnnotations: [Int: String] = [:]
    private let phoneticStore = LyricPhoneticStore.shared
    private struct EditingTarget: Identifiable {
        let id = UUID()
        let track: Track
        let document: LyricDocument?
    }
    @State private var editingTarget: EditingTarget?
    @State private var showToolsExpanded = false
    @State private var activeLineID: Int?
    @State private var pronunciationCache: [Int: String] = [:]
    @State private var isUserDraggingLyrics = false
    @State private var centerSeekLine: LyricLine?
    @State private var dragResetTask: Task<Void, Never>?
    @State private var translateTriggerToken = 0
    @State private var isTranslatingLyrics = false
    @State private var translationErrorMessage: String?

    private var lyricDisplayMode: LyricDisplayMode {
        LyricDisplayMode(rawValue: lyricDisplayModeRaw) ?? .bilingual
    }

    private var pronunciationMode: LyricPronunciationMode {
        LyricPronunciationMode(rawValue: pronunciationModeRaw) ?? .off
    }

    private var effectiveLyricFont: AppFontChoice {
        if lyricFontId == AppFontChoice.followGlobalToken {
            return env.globalFontChoice
        }
        return AppFontChoice(storedId: lyricFontId)
    }

    private var effectiveLyricAccentColor: Color {
        let preset = LyricColorPreset(rawValue: lyricColorPresetRaw) ?? .followArtwork
        let fallback: Color = {
            if env.dynamicArtworkThemeEnabled, let palette = env.artworkPaletteStore.activePalette {
                return palette.primary.swiftUIColor
            }
            return env.skinTheme.primaryColor
        }()
        return preset.resolvedColor(customHex: lyricCustomColorHex, fallback: fallback)
    }

    var body: some View {
        VStack(spacing: 10) {
            if let document, !document.lines.isEmpty {
                if showSearchBar {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textTertiary)
                        TextField("搜索本曲歌词关键词", text: $searchQuery)
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.textPrimary)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !searchQuery.isEmpty {
                            Button {
                                searchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                            .buttonStyle(.plain)
                        }
                        Button("完成") {
                            searchQuery = ""
                            showSearchBar = false
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(AppTheme.surfacePill, in: Capsule())
                    .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                    .padding(.horizontal, 24)
                }

                if let pipErrorMessage, !pipErrorMessage.isEmpty {
                    Text(pipErrorMessage)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(AppTheme.surfacePill, in: Capsule())
                        .padding(.horizontal, 20)
                }

                if !document.isSynced {
                    Text("纯文本歌词（无时间轴）")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(AppTheme.surfacePill, in: Capsule())
                }

                let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                let isFiltering = !query.isEmpty
                let visibleLines = isFiltering ? document.lines.filter {
                    $0.text.localizedCaseInsensitiveContains(query)
                        || $0.translation?.localizedCaseInsensitiveContains(query) == true
                } : document.lines

                if visibleLines.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "text.magnifyingglass")
                            .font(.title2)
                            .foregroundStyle(AppTheme.textTertiary)
                        Text("未找到包含「\(searchQuery)」的歌词")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    GeometryReader { viewportGeo in
                        let viewportMidY = viewportGeo.frame(in: .named("lyricScrollArea")).midY
                        let activeIndex = visibleLines.firstIndex(where: { $0.id == activeLineID })
                        ZStack {
                            ScrollViewReader { proxy in
                                ScrollView(showsIndicators: false) {
                                    LazyVStack(spacing: 18) {
                                        if document.isSynced, !isFiltering, let firstLine = visibleLines.first, firstLine.time >= 5.0 {
                                            InterludeBreathingDots(
                                                player: player,
                                                startTime: 0,
                                                endTime: firstLine.time,
                                                offset: lyricOffsetSeconds
                                            )
                                        }
                                        ForEach(Array(visibleLines.enumerated()), id: \.element.id) { idx, line in
                                            let nextLineTime: TimeInterval? = (idx + 1 < visibleLines.count)
                                                ? visibleLines[idx + 1].time
                                                : nil
                                            let isLineActive = isFiltering || !document.isSynced || line.id == activeLineID
                                            let distance = activeIndex.map { abs(idx - $0) } ?? 0
                                            lyricRow(
                                                line: line,
                                                nextLineTime: nextLineTime,
                                                isActive: isLineActive,
                                                isSynced: document.isSynced && !isFiltering,
                                                distanceFromActive: distance
                                            )
                                            .id(line.id)
                                            .background(
                                                GeometryReader { rowGeo in
                                                    Color.clear.preference(
                                                        key: LyricRowMidYPreferenceKey.self,
                                                        value: [line.id: rowGeo.frame(in: .named("lyricScrollArea")).midY]
                                                    )
                                                }
                                            )
                                            .onTapGesture {
                                                if document.isSynced {
                                                    isUserDraggingLyrics = false
                                                    centerSeekLine = nil
                                                    dragResetTask?.cancel()
                                                    player.seek(to: max(0, line.time - lyricOffsetSeconds))
                                                    if isFiltering {
                                                        searchQuery = ""
                                                        showSearchBar = false
                                                    }
                                                } else {
                                                    onTapBackground()
                                                }
                                            }

                                            if document.isSynced, !isFiltering, isLineActive,
                                               let nextLineTime, (nextLineTime - line.time) >= 6.0 {
                                                let vocalEnd = line.segments.last?.endTime ?? min(nextLineTime - 2.0, line.time + 3.2)
                                                if (nextLineTime - vocalEnd) >= 4.0 {
                                                    InterludeBreathingDots(
                                                        player: player,
                                                        startTime: vocalEnd,
                                                        endTime: nextLineTime,
                                                        offset: lyricOffsetSeconds
                                                    )
                                                }
                                            }
                                        }
                                    }
                                    .padding(.vertical, isFiltering ? 20 : max(72, viewportGeo.size.height * 0.38))
                                }
                                .coordinateSpace(name: "lyricScrollArea")
                                .simultaneousGesture(
                                    DragGesture(minimumDistance: 6)
                                        .onChanged { _ in
                                            guard document.isSynced, !isFiltering else { return }
                                            if !isUserDraggingLyrics {
                                                withAnimation(.easeOut(duration: 0.16)) {
                                                    isUserDraggingLyrics = true
                                                }
                                            }
                                            dragResetTask?.cancel()
                                        }
                                        .onEnded { _ in
                                            guard document.isSynced, !isFiltering else { return }
                                            scheduleDragGuideAutoDismiss()
                                        }
                                )
                                .onPreferenceChange(LyricRowMidYPreferenceKey.self) { positions in
                                    guard isUserDraggingLyrics, document.isSynced, !isFiltering else { return }
                                    if let nearest = positions.min(by: { abs($0.value - viewportMidY) < abs($1.value - viewportMidY) }),
                                       let matched = visibleLines.first(where: { $0.id == nearest.key }) {
                                        centerSeekLine = matched
                                    }
                                }
                                .mask(
                                    LinearGradient(
                                        stops: [
                                            .init(color: .clear, location: 0.0),
                                            .init(color: .black, location: 0.12),
                                            .init(color: .black, location: 0.88),
                                            .init(color: .clear, location: 1.0)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .modifier(LyricFollower(
                                    player: player, document: document, offset: lyricOffsetSeconds,
                                    isFiltering: isFiltering, isUserDragging: isUserDraggingLyrics,
                                    activeLineID: $activeLineID, proxy: proxy
                                ))
                            }

                            if isUserDraggingLyrics, document.isSynced, !isFiltering, let target = centerSeekLine {
                                HStack(spacing: 8) {
                                    Text(formatLyricTimestamp(target.time))
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(AppTheme.surfacePill, in: Capsule())
                                    Rectangle()
                                        .fill(AppTheme.accentPrimary.opacity(0.32))
                                        .frame(height: 0.8)
                                    Button {
                                        dragResetTask?.cancel()
                                        withAnimation(.easeOut(duration: 0.18)) {
                                            isUserDraggingLyrics = false
                                            centerSeekLine = nil
                                        }
                                        player.seek(to: max(0, target.time - lyricOffsetSeconds))
                                    } label: {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 24, height: 24)
                                            .background(AppTheme.accentPrimary, in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 16)
                                .transition(.opacity)
                            }
                        }
                    }
                }

                lyricControlsBar(
                    showOffset: document.isSynced,
                    canShare: track != nil,
                    hasTranslation: document.hasTranslation
                )
                    .onChange(of: track.map { "\($0.sourceId)::\($0.id)" }) { _, _ in
                        searchQuery = ""
                        showSearchBar = false
                        showToolsExpanded = false
                    }
                    .task(id: pronunciationTaskId(document: document)) {
                        await rebuildPronunciationCacheOffMain(document: document)
                    }
                    .sheet(isPresented: $showShareCard) {
                        if let track {
                            LyricShareCardView(
                                track: track,
                                lines: document.lines,
                                initialActiveIndex: document.activeLineIndex(at: player.currentTime, extraOffsetSeconds: lyricOffsetSeconds)
                            )
                        }
                    }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 34))
                        .foregroundStyle(AppTheme.textTertiary)
                    Text("暂无歌词")
                        .font(.headline)
                        .foregroundStyle(AppTheme.textSecondary)
                    HStack(spacing: 10) {
                        if let onPickLyricSource {
                            Button {
                                onPickLyricSource()
                            } label: {
                                Label("换词源搜索", systemImage: "arrow.triangle.2.circlepath")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentInkForeground)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(AppTheme.accentInk, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        if let onImportLRC {
                            Button {
                                onImportLRC()
                            } label: {
                                Label("导入本地 .lrc", systemImage: "doc.badge.plus")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(AppTheme.surfacePill, in: Capsule())
                                    .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                            }
                            .buttonStyle(.plain)
                        }
                        if let track {
                            Button {
                                showSpeechToLyricsSheet = true
                            } label: {
                                Label("语音转歌词", systemImage: "waveform.badge.mic")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentSecondary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(AppTheme.surfacePill, in: Capsule())
                                    .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                            }
                            .buttonStyle(.plain)

                            Button {
                                editingTarget = EditingTarget(track: track, document: document)
                            } label: {
                                Label("制作歌词", systemImage: "timeline.selection")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(AppTheme.surfacePill, in: Capsule())
                                    .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 4)
                    Text("轻点屏幕返回封面")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { onTapBackground() }
            }
        }
        .modifier(
            LyricAutoTranslateModifier(
                document: document,
                triggerToken: $translateTriggerToken,
                isTranslating: $isTranslatingLyrics,
                translationError: $translationErrorMessage,
                onTranslated: { merged in
                    lyricDisplayModeRaw = LyricDisplayMode.bilingual.rawValue
                    onLyricsTranslated?(merged)
                }
            )
        )
        .sheet(item: $editingTarget) { target in
            LyricTimelineEditorSheet(track: target.track, document: target.document)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
                .tint(AppTheme.accentInk)
        }
        .sheet(isPresented: $showPhoneticSettingsSheet) {
            LyricPhoneticSettingsSheet(store: phoneticStore, document: document, track: track)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
                .tint(AppTheme.accentInk)
        }
        .sheet(isPresented: $showSpeechToLyricsSheet) {
            SpeechToLyricsSheet(track: track)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
                .tint(AppTheme.accentInk)
        }
    }

    private func lyricRow(
        line: LyricLine,
        nextLineTime: TimeInterval?,
        isActive: Bool,
        isSynced: Bool,
        distanceFromActive: Int
    ) -> some View {
        let clampedScale = min(1.35, max(0.8, fontScale))
        let baseMainSize: CGFloat = (isSynced && isActive) ? 21 : 16
        let baseSubSize: CGFloat = (isSynced && isActive) ? 14 : 12
        let formatted = lyricDisplayMode.formattedLines(for: line)
        let karaokeSegments = (isSynced && isActive && lyricDisplayMode != .translationOnly)
            ? (line.segments.isEmpty ? LRCParser.buildKaraokeSegments(for: line, nextLineTime: nextLineTime) : line.segments)
            : []
        let showKaraoke = isSynced && isActive && !karaokeSegments.isEmpty && lyricDisplayMode != .translationOnly
        let phoneticLine = phoneticStore.mode != .off ? phoneticAnnotations[line.id] : nil
        let pronunciation = phoneticLine ?? (pronunciationMode != .off ? pronunciationCache[line.id] : nil)
        let phoneticScaleFactor = phoneticStore.mode != .off ? CGFloat(phoneticStore.fontScale) : 1.0
        let phoneticOpacityFactor = phoneticStore.mode != .off ? phoneticStore.opacity : 0.88
        let hAlign: HorizontalAlignment = switch line.alignment {
        case .leading: .leading
        case .trailing: .trailing
        case .center: .center
        }
        let frameAlign: Alignment = switch line.alignment {
        case .leading: .leading
        case .trailing: .trailing
        case .center: .center
        }
        let textAlign: TextAlignment = switch line.alignment {
        case .leading: .leading
        case .trailing: .trailing
        case .center: .center
        }
        let depthBlurRadius: CGFloat = (!isSynced || isActive || isUserDraggingLyrics)
            ? 0
            : min(3.0, CGFloat(max(0, distanceFromActive - 1)) * 0.85)
        let inactiveOpacity: Double = isUserDraggingLyrics
            ? 0.72
            : max(0.24, 0.50 - Double(min(distanceFromActive, 4)) * 0.06)

        let lyricAccent = effectiveLyricAccentColor
        let fontChoice = effectiveLyricFont

        return VStack(alignment: hAlign, spacing: 4) {
            if let pronunciation, !pronunciation.isEmpty, lyricDisplayMode != .translationOnly {
                Text(pronunciation)
                    .font(fontChoice.font(size: max(10, (isActive ? 12 : 10.5) * clampedScale * phoneticScaleFactor), weight: .medium))
                    .foregroundStyle(
                        isActive
                            ? lyricAccent.opacity(phoneticOpacityFactor)
                            : AppTheme.textTertiary.opacity(min(0.75, phoneticOpacityFactor * 0.72))
                    )
                    .multilineTextAlignment(textAlign)
            }

            if showKaraoke {
                KaraokeText(
                    player: player,
                    segments: karaokeSegments,
                    offset: lyricOffsetSeconds,
                    highlightColor: lyricAccent
                )
                .font(fontChoice.font(size: baseMainSize * clampedScale, weight: .bold))
                .multilineTextAlignment(textAlign)
            } else {
                Text(formatted.primary)
                    .font(fontChoice.font(size: baseMainSize * clampedScale, weight: (isSynced && isActive) ? .bold : .medium))
                    .foregroundStyle(isActive ? lyricAccent : AppTheme.textPrimary.opacity(inactiveOpacity))
                    .multilineTextAlignment(textAlign)
            }

            if let trans = formatted.secondary, !trans.isEmpty {
                Text(trans)
                    .font(fontChoice.font(size: baseSubSize * clampedScale, weight: isActive ? .medium : .regular))
                    .foregroundStyle(isActive ? AppTheme.textSecondary : AppTheme.textTertiary.opacity(0.65))
                    .multilineTextAlignment(textAlign)
            }
        }
        .frame(maxWidth: .infinity, alignment: frameAlign)
        .padding(.horizontal, 28)
        .blur(radius: depthBlurRadius)
        .scaleEffect((isSynced && isActive) ? 1.03 : 1.0)
        .animation(.easeInOut(duration: 0.22), value: isActive)
        .animation(.easeOut(duration: 0.2), value: isUserDraggingLyrics)
    }

    private func scheduleDragGuideAutoDismiss() {
        dragResetTask?.cancel()
        dragResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                isUserDraggingLyrics = false
                centerSeekLine = nil
            }
        }
    }

    private func formatLyricTimestamp(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func pronunciationTaskId(document: LyricDocument?) -> String {
        guard let document, (pronunciationMode != .off || phoneticStore.mode != .off) else {
            return "off"
        }
        return "\(phoneticStore.mode.rawValue)|\(pronunciationModeRaw)|\(document.lines.count)|\(document.lines.first?.text ?? "")|\(document.lines.last?.text ?? "")"
    }

    private func rebuildPronunciationCacheOffMain(document: LyricDocument?) async {
        let phoneticMode = phoneticStore.mode
        let legacyMode = pronunciationMode
        guard let document, (phoneticMode != .off || legacyMode != .off) else {
            pronunciationCache = [:]
            phoneticAnnotations = [:]
            return
        }
        let lines = document.lines
        let (nextPhonetic, nextLegacy): ([Int: String], [Int: String]) = await Task.detached(priority: .userInitiated) {
            var phoneticById: [Int: String] = [:]
            if phoneticMode != .off {
                let byIndex = LyricPhoneticAnnotator.annotate(document: document, mode: phoneticMode)
                phoneticById.reserveCapacity(byIndex.count)
                for (idx, text) in byIndex where idx < lines.count {
                    phoneticById[lines[idx].id] = text
                }
            }
            var legacyById: [Int: String] = [:]
            if legacyMode != .off {
                legacyById.reserveCapacity(lines.count)
                for line in lines {
                    if Task.isCancelled { return ([:], [:]) }
                    if let romanized = LyricPronunciationEngine.pronunciation(for: line.text, mode: legacyMode) {
                        legacyById[line.id] = romanized
                    }
                }
            }
            return (phoneticById, legacyById)
        }.value
        guard !Task.isCancelled else { return }
        phoneticAnnotations = nextPhonetic
        pronunciationCache = nextLegacy
    }

    private var hasActiveLyricCustomization: Bool {
        phoneticStore.mode != .off
            || pronunciationMode != .off
            || isPiPActive
            || showSearchBar
            || abs(lyricOffsetSeconds) >= 0.05
            || hasCustomLyric
    }

    private func lyricControlsBar(showOffset: Bool, canShare: Bool, hasTranslation: Bool) -> some View {
        VStack(spacing: 8) {
            if showToolsExpanded {
                VStack(spacing: 8) {
                    lyricToolRow {
                        if hasTranslation {
                            lyricToolChip(
                                title: "译·\(lyricDisplayMode.displayName)",
                                systemImage: "character.book.closed",
                                isActive: lyricDisplayMode != .originalOnly
                            ) {
                                lyricDisplayModeRaw = lyricDisplayMode.next.rawValue
                            }
                        } else if onLyricsTranslated != nil, LyricTranslationHelper.needsChineseTranslation(document) {
                            lyricToolChip(
                                title: isTranslatingLyrics ? "翻译中…" : "AI 补译",
                                systemImage: "translate",
                                isActive: isTranslatingLyrics
                            ) {
                                guard !isTranslatingLyrics else { return }
                                translateTriggerToken += 1
                            }
                        }

                        lyricToolChip(
                            title: phoneticStore.mode == .off ? "外语注音" : phoneticStore.mode.displayName,
                            systemImage: "textformat.abc",
                            isActive: phoneticStore.mode != .off || pronunciationMode != .off
                        ) {
                            showPhoneticSettingsSheet = true
                        }

                        if isPiPSupported, let onTogglePiP {
                            lyricToolChip(
                                title: isPiPActive ? "关悬浮" : "悬浮词",
                                systemImage: isPiPActive ? "pip.exit" : "pip.enter",
                                isActive: isPiPActive
                            ) {
                                onTogglePiP()
                            }
                        }

                        lyricToolChip(
                            title: "搜词",
                            systemImage: "magnifyingglass",
                            isActive: showSearchBar
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showSearchBar.toggle()
                                if !showSearchBar { searchQuery = "" }
                            }
                        }

                        if let onPickLyricSource {
                            lyricToolChip(
                                title: "换词源",
                                systemImage: "arrow.triangle.2.circlepath",
                                isActive: false
                            ) {
                                onPickLyricSource()
                            }
                        }

                        if canShare {
                            lyricToolChip(
                                title: "海报",
                                systemImage: "square.and.arrow.up",
                                isActive: false
                            ) {
                                showShareCard = true
                            }
                        }
                    }

                    lyricToolRow {
                        if showOffset {
                            HStack(spacing: 6) {
                                Button("推迟0.2s") {
                                    lyricOffsetSeconds = max(-15, (lyricOffsetSeconds - 0.2).rounded(toPlaces: 2))
                                }
                                Button {
                                    lyricOffsetSeconds = 0
                                } label: {
                                    Text(String(format: "%+.1fs", lyricOffsetSeconds))
                                        .monospacedDigit()
                                        .foregroundStyle(abs(lyricOffsetSeconds) >= 0.05 ? AppTheme.accentPrimary : AppTheme.textSecondary)
                                        .frame(minWidth: 38)
                                }
                                Button("提前0.2s") {
                                    lyricOffsetSeconds = min(15, (lyricOffsetSeconds + 0.2).rounded(toPlaces: 2))
                                }
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(AppTheme.surfaceRow, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.6))
                        }

                        HStack(spacing: 8) {
                            Button("A-") {
                                fontScale = max(0.8, (fontScale - 0.1).rounded(toPlaces: 2))
                            }
                            Button("A+") {
                                fontScale = min(1.35, (fontScale + 0.1).rounded(toPlaces: 2))
                            }
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppTheme.surfaceRow, in: Capsule())
                        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.6))
                    }

                    lyricToolRow {
                        if let onImportLRC {
                            Button(hasCustomLyric ? "换词" : ".lrc") {
                                onImportLRC()
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(AppTheme.surfaceRow, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.6))
                        }

                        if let track {
                            lyricToolChip(
                                title: "语音转歌词",
                                systemImage: "waveform.badge.mic",
                                isActive: false
                            ) {
                                showSpeechToLyricsSheet = true
                            }

                            lyricToolChip(
                                title: "时间轴编辑",
                                systemImage: "timeline.selection",
                                isActive: false
                            ) {
                                editingTarget = EditingTarget(track: track, document: document)
                            }
                        }

                        if hasCustomLyric, let onRemoveCustomLRC {
                            Button("还原") {
                                onRemoveCustomLRC()
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.accentRose)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(AppTheme.surfaceRow, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.6))
                        }
                    }
                    if let translationErrorMessage {
                        Text(translationErrorMessage)
                            .font(.caption2)
                            .foregroundStyle(AppTheme.accentRose)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(AppTheme.borderHairline, lineWidth: 0.7)
                )
                .padding(.horizontal, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            HStack(spacing: 0) {
                Button {
                    onTapBackground()
                } label: {
                    Label("封面", systemImage: "photo")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                }

                Rectangle()
                    .fill(AppTheme.borderHairline)
                    .frame(width: 0.7, height: 14)

                Button {
                    showStyleSheet = true
                } label: {
                    Label("字/色", systemImage: "textformat")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(effectiveLyricAccentColor)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                }

                Rectangle()
                    .fill(AppTheme.borderHairline)
                    .frame(width: 0.7, height: 14)

                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                        showToolsExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption.weight(.semibold))
                        Text("歌词工具")
                            .font(.caption.weight(.semibold))
                        if hasActiveLyricCustomization && !showToolsExpanded {
                            Circle()
                                .fill(AppTheme.accentPrimary)
                                .frame(width: 5, height: 5)
                        }
                        Image(systemName: showToolsExpanded ? "chevron.down" : "chevron.up")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                    .foregroundStyle(showToolsExpanded ? AppTheme.accentPrimary : AppTheme.textSecondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
            }
            .background(AppTheme.surfacePill, in: Capsule())
            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showStyleSheet) {
            FontAndLyricStyleSheet(initialSection: .lyrics)
                .environment(env)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    private func lyricToolRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6, content: content).fixedSize()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6, content: content).fixedSize()
            }
        }
    }

    private func lyricToolChip(
        title: String,
        systemImage: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isActive ? AppTheme.accentPrimary : AppTheme.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                isActive ? AppTheme.accentPrimary.opacity(0.12) : AppTheme.surfaceRow,
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    isActive ? AppTheme.accentPrimary.opacity(0.35) : AppTheme.borderHairline,
                    lineWidth: 0.6
                )
            )
        }
        .buttonStyle(.plain)
    }
}

private struct LyricRowMidYPreferenceKey: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Animated 3-dot breathing indicator shown during >=5s intros or instrumental interludes.
private struct InterludeBreathingDots: View {
    let player: AudioPlayerService
    let startTime: TimeInterval
    let endTime: TimeInterval
    let offset: TimeInterval

    var body: some View {
        let current = player.lyricPlaybackTime() + offset
        let span = max(0.5, endTime - startTime)
        let visible = current >= startTime && current < endTime - 0.15
        let progress = max(0, min(1, (current - startTime) / span))

        if visible {
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { idx in
                    let dotStart = Double(idx) / 3.0
                    let dotEnd = Double(idx + 1) / 3.0
                    let local = max(0, min(1, (progress - dotStart) / max(0.01, dotEnd - dotStart)))
                    let scale = 0.72 + 0.48 * sin(local * .pi)
                    let opacity = 0.25 + 0.75 * local
                    Circle()
                        .fill(AppTheme.accentPrimary.opacity(opacity))
                        .frame(width: 8, height: 8)
                        .scaleEffect(scale)
                }
            }
            .padding(.vertical, 6)
            .transition(.opacity.combined(with: .scale(scale: 0.85)))
        }
    }
}

// Only this modifier and the active karaoke text observe every playback tick.
private struct LyricFollower: ViewModifier {
    let player: AudioPlayerService
    let document: LyricDocument
    let offset: TimeInterval
    let isFiltering: Bool
    let isUserDragging: Bool
    @Binding var activeLineID: Int?
    let proxy: ScrollViewProxy

    func body(content: Content) -> some View {
        let _ = player.currentTime
        let index = document.isSynced && !isFiltering
            ? document.activeLineIndex(at: player.lyricPlaybackTime(), extraOffsetSeconds: offset) : nil
        let lineID = index.map { document.lines[$0].id }
        content.onChange(of: lineID, initial: true) { previous, next in
            activeLineID = next
            guard document.isSynced, !isFiltering, !isUserDragging else { return }
            guard let next else {
                if let first = document.lines.first { proxy.scrollTo(first.id, anchor: .center) }
                return
            }
            let animate = previous != nil && previous != next
            withAnimation(animate ? .spring(response: 0.35, dampingFraction: 0.85) : nil) {
                proxy.scrollTo(next, anchor: .center)
            }
        }
    }
}

/// Smooth character-level sweep karaoke text supporting multi-line wrapping and long-tone peak glow.
private struct KaraokeText: View {
    let player: AudioPlayerService
    let segments: [LyricWordSegment]
    let offset: TimeInterval
    let highlightColor: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: player.status != .playing)) { timeline in
            let _ = player.currentTime
            let time = player.lyricPlaybackTime(at: timeline.date) + offset
            renderKaraoke(at: time)
        }
    }

    private func renderKaraoke(at time: TimeInterval) -> some View {
        var result = AttributedString()
        var maxGlow: Double = 0
        for seg in segments {
            let segProgress = seg.revealProgress(at: time)
            maxGlow = max(maxGlow, seg.peakGlowIntensity(at: time))
            let chars = Array(seg.text)
            if chars.count <= 1 {
                var piece = AttributedString(seg.text)
                piece.foregroundColor = colorForProgress(segProgress)
                result.append(piece)
            } else {
                let totalChars = Double(chars.count)
                for (idx, ch) in chars.enumerated() {
                    let charStart = Double(idx) / totalChars
                    let charEnd = Double(idx + 1) / totalChars
                    let localP = max(0, min(1, (segProgress - charStart) / max(0.001, charEnd - charStart)))
                    var piece = AttributedString(String(ch))
                    piece.foregroundColor = colorForProgress(localP)
                    result.append(piece)
                }
            }
        }
        return Text(result)
            .shadow(color: highlightColor.opacity(maxGlow * 0.45), radius: maxGlow > 0 ? 8 : 0)
    }

    private func colorForProgress(_ p: Double) -> Color {
        if p >= 0.92 {
            return highlightColor
        } else if p > 0.02 {
            return highlightColor.opacity(0.45 + p * 0.55)
        } else {
            return AppTheme.textPrimary.opacity(0.40)
        }
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10.0, Double(places))
        return (self * factor).rounded() / factor
    }
}
