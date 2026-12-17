import MusicCore
import SwiftUI

struct LyricsView: View {
    let track: Track?
    let document: LyricDocument?
    let player: AudioPlayerService
    @Binding var lyricOffsetSeconds: Double
    var hasCustomLyric: Bool = false
    let onTapBackground: () -> Void
    var onImportLRC: (() -> Void)? = nil
    var onRemoveCustomLRC: (() -> Void)? = nil
    var isPiPSupported: Bool = false
    var isPiPActive: Bool = false
    var pipErrorMessage: String? = nil
    var onTogglePiP: (() -> Void)? = nil

    @AppStorage("com.hjz101.music.lyricFontScale") private var fontScale: Double = 1.0
    @AppStorage("com.hjz101.music.lyricDisplayMode") private var lyricDisplayModeRaw: String = LyricDisplayMode.bilingual.rawValue
    @AppStorage("com.hjz101.music.lyricPronunciationMode") private var pronunciationModeRaw: String = LyricPronunciationMode.off.rawValue
    @State private var showSearchBar = false
    @State private var searchQuery = ""
    @State private var showShareCard = false
    @State private var showToolsExpanded = false
    @State private var activeLineID: Int?
    @State private var pronunciationCache: [Int: String] = [:]

    private var lyricDisplayMode: LyricDisplayMode {
        LyricDisplayMode(rawValue: lyricDisplayModeRaw) ?? .bilingual
    }

    private var pronunciationMode: LyricPronunciationMode {
        LyricPronunciationMode(rawValue: pronunciationModeRaw) ?? .off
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
                    ScrollViewReader { proxy in
                        ScrollView(showsIndicators: false) {
                            LazyVStack(spacing: 18) {
                                ForEach(Array(visibleLines.enumerated()), id: \.element.id) { idx, line in
                                    let nextLineTime: TimeInterval? = (idx + 1 < visibleLines.count)
                                        ? visibleLines[idx + 1].time
                                        : nil
                                    lyricRow(
                                        line: line,
                                        nextLineTime: nextLineTime,
                                        isActive: isFiltering || !document.isSynced || line.id == activeLineID,
                                        isSynced: document.isSynced && !isFiltering
                                    )
                                    .id(line.id)
                                    .onTapGesture {
                                        if document.isSynced {
                                            player.seek(to: max(0, line.time - lyricOffsetSeconds))
                                            if isFiltering {
                                                searchQuery = ""
                                                showSearchBar = false
                                            }
                                        } else {
                                            onTapBackground()
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, isFiltering ? 20 : 72)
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
                            isFiltering: isFiltering, activeLineID: $activeLineID, proxy: proxy
                        ))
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
                    if let onImportLRC {
                        Button {
                            onImportLRC()
                        } label: {
                            Label("导入本地 .lrc 歌词", systemImage: "doc.badge.plus")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.accentPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(AppTheme.surfacePill, in: Capsule())
                                .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                    Text("轻点屏幕返回封面")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { onTapBackground() }
            }
        }
    }

    private func lyricRow(line: LyricLine, nextLineTime: TimeInterval?, isActive: Bool, isSynced: Bool) -> some View {
        let clampedScale = min(1.35, max(0.8, fontScale))
        let baseMainSize: CGFloat = (isSynced && isActive) ? 21 : 16
        let baseSubSize: CGFloat = (isSynced && isActive) ? 14 : 12
        let formatted = lyricDisplayMode.formattedLines(for: line)
        let karaokeSegments = (isSynced && isActive && lyricDisplayMode != .translationOnly)
            ? (line.segments.isEmpty ? LRCParser.buildKaraokeSegments(for: line, nextLineTime: nextLineTime) : line.segments)
            : []
        let showKaraoke = isSynced && isActive && !karaokeSegments.isEmpty && lyricDisplayMode != .translationOnly
        let pronunciation = pronunciationMode != .off ? pronunciationCache[line.id] : nil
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

        return VStack(alignment: hAlign, spacing: 4) {
            if let pronunciation, !pronunciation.isEmpty, lyricDisplayMode != .translationOnly {
                Text(pronunciation)
                    .font(.system(size: max(10, (isActive ? 12 : 10.5) * clampedScale), weight: .medium))
                    .foregroundStyle(isActive ? AppTheme.accentPrimary.opacity(0.88) : AppTheme.textTertiary.opacity(0.6))
                    .multilineTextAlignment(textAlign)
            }

            if showKaraoke {
                KaraokeText(player: player, segments: karaokeSegments, offset: lyricOffsetSeconds)
                    .font(.system(size: baseMainSize * clampedScale, weight: .bold))
                    .multilineTextAlignment(textAlign)
            } else {
                Text(formatted.primary)
                    .font(.system(size: baseMainSize * clampedScale, weight: (isSynced && isActive) ? .bold : .medium))
                    .foregroundStyle(isActive ? AppTheme.textPrimary : AppTheme.textPrimary.opacity(0.32))
                    .multilineTextAlignment(textAlign)
            }

            if let trans = formatted.secondary, !trans.isEmpty {
                Text(trans)
                    .font(.system(size: baseSubSize * clampedScale, weight: isActive ? .medium : .regular))
                    .foregroundStyle(isActive ? AppTheme.textSecondary : AppTheme.textTertiary.opacity(0.65))
                    .multilineTextAlignment(textAlign)
            }
        }
        .frame(maxWidth: .infinity, alignment: frameAlign)
        .padding(.horizontal, 28)
        .scaleEffect((isSynced && isActive) ? 1.03 : 1.0)
        .animation(.easeInOut(duration: 0.22), value: isActive)
    }

    private func pronunciationTaskId(document: LyricDocument?) -> String {
        guard let document, pronunciationMode != .off else {
            return "off"
        }
        return "\(pronunciationModeRaw)|\(document.lines.count)|\(document.lines.first?.text ?? "")|\(document.lines.last?.text ?? "")"
    }

    private func rebuildPronunciationCacheOffMain(document: LyricDocument?) async {
        let mode = pronunciationMode
        guard mode != .off, let document else {
            pronunciationCache = [:]
            return
        }
        let lines = document.lines
        let computed: [Int: String] = await Task.detached(priority: .userInitiated) {
            var next: [Int: String] = [:]
            next.reserveCapacity(lines.count)
            for line in lines {
                if Task.isCancelled { return [:] }
                if let romanized = LyricPronunciationEngine.pronunciation(for: line.text, mode: mode) {
                    next[line.id] = romanized
                }
            }
            return next
        }.value
        guard !Task.isCancelled else { return }
        pronunciationCache = computed
    }

    private var hasActiveLyricCustomization: Bool {
        pronunciationMode != .off
            || isPiPActive
            || showSearchBar
            || abs(lyricOffsetSeconds) >= 0.05
            || hasCustomLyric
    }

    private func lyricControlsBar(showOffset: Bool, canShare: Bool, hasTranslation: Bool) -> some View {
        VStack(spacing: 8) {
            if showToolsExpanded {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        if hasTranslation {
                            lyricToolChip(
                                title: "译·\(lyricDisplayMode.displayName)",
                                systemImage: "character.book.closed",
                                isActive: lyricDisplayMode != .originalOnly
                            ) {
                                lyricDisplayModeRaw = lyricDisplayMode.next.rawValue
                            }
                        }

                        lyricToolChip(
                            title: pronunciationMode == .off ? "注音" : pronunciationMode.displayName,
                            systemImage: "textformat.abc",
                            isActive: pronunciationMode != .off
                        ) {
                            pronunciationModeRaw = pronunciationMode.next.rawValue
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

                    HStack(spacing: 6) {
                        if showOffset {
                            HStack(spacing: 6) {
                                Button("-0.5s") {
                                    lyricOffsetSeconds = max(-10, lyricOffsetSeconds - 0.5)
                                }
                                Button {
                                    lyricOffsetSeconds = 0
                                } label: {
                                    Text(String(format: "%+.1fs", lyricOffsetSeconds))
                                        .monospacedDigit()
                                        .foregroundStyle(abs(lyricOffsetSeconds) >= 0.05 ? AppTheme.accentPrimary : AppTheme.textSecondary)
                                        .frame(minWidth: 38)
                                }
                                Button("+0.5s") {
                                    lyricOffsetSeconds = min(10, lyricOffsetSeconds + 0.5)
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
                        .padding(.horizontal, 14)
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
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
            }
            .background(AppTheme.surfacePill, in: Capsule())
            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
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

// Only this modifier and the active karaoke text observe every playback tick.
private struct LyricFollower: ViewModifier {
    let player: AudioPlayerService
    let document: LyricDocument
    let offset: TimeInterval
    let isFiltering: Bool
    @Binding var activeLineID: Int?
    let proxy: ScrollViewProxy

    func body(content: Content) -> some View {
        let index = document.isSynced && !isFiltering
            ? document.activeLineIndex(at: player.currentTime, extraOffsetSeconds: offset) : nil
        let lineID = index.map { document.lines[$0].id }
        content.onChange(of: lineID, initial: true) { previous, next in
            activeLineID = next
            guard document.isSynced, !isFiltering else { return }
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

private struct KaraokeText: View {
    let player: AudioPlayerService
    let segments: [LyricWordSegment]
    let offset: TimeInterval

    var body: some View {
        let time = player.currentTime + offset
        var result = AttributedString()
        var maxGlow: Double = 0
        for seg in segments {
            var piece = AttributedString(seg.text)
            let p = seg.revealProgress(at: time)
            maxGlow = max(maxGlow, seg.peakGlowIntensity(at: time))
            if p >= 0.65 {
                piece.foregroundColor = AppTheme.accentPrimary
            } else if p > 0.05 {
                piece.foregroundColor = AppTheme.accentPrimary.opacity(0.55 + p * 0.45)
            } else {
                piece.foregroundColor = AppTheme.textPrimary.opacity(0.42)
            }
            result.append(piece)
        }
        return Text(result)
            .shadow(color: AppTheme.accentPrimary.opacity(maxGlow * 0.45), radius: maxGlow > 0 ? 8 : 0)
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10.0, Double(places))
        return (self * factor).rounded() / factor
    }
}
