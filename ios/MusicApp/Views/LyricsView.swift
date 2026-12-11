import MusicCore
import SwiftUI

struct LyricsView: View {
    let document: LyricDocument?
    let currentTime: TimeInterval
    @Binding var lyricOffsetSeconds: Double
    var hasCustomLyric: Bool = false
    let onSeek: (TimeInterval) -> Void
    let onTapBackground: () -> Void
    var onImportLRC: (() -> Void)? = nil
    var onRemoveCustomLRC: (() -> Void)? = nil

    @AppStorage("com.hjz101.music.lyricFontScale") private var fontScale: Double = 1.0

    var body: some View {
        VStack(spacing: 10) {
            if let document, !document.lines.isEmpty {
                if !document.isSynced {
                    Text("纯文本歌词（无时间轴）")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(AppTheme.surfacePill, in: Capsule())
                }

                let activeIndex = document.activeLineIndex(at: currentTime, extraOffsetSeconds: lyricOffsetSeconds)
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 18) {
                            ForEach(Array(document.lines.enumerated()), id: \.element.id) { idx, line in
                                lyricRow(
                                    line: line,
                                    isActive: document.isSynced ? (idx == activeIndex) : true,
                                    isSynced: document.isSynced
                                )
                                .id(line.id)
                                .onTapGesture {
                                    if document.isSynced {
                                        onSeek(max(0, line.time - lyricOffsetSeconds))
                                    } else {
                                        onTapBackground()
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 72)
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
                    .onAppear {
                        guard document.isSynced, let activeIndex, document.lines.indices.contains(activeIndex) else { return }
                        proxy.scrollTo(document.lines[activeIndex].id, anchor: .center)
                    }
                    .onChange(of: activeIndex) { _, newIndex in
                        guard document.isSynced, let newIndex, document.lines.indices.contains(newIndex) else { return }
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            proxy.scrollTo(document.lines[newIndex].id, anchor: .center)
                        }
                    }
                }

                lyricControlsBar(showOffset: document.isSynced)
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

    private func lyricRow(line: LyricLine, isActive: Bool, isSynced: Bool) -> some View {
        let clampedScale = min(1.35, max(0.8, fontScale))
        let baseMainSize: CGFloat = (isSynced && isActive) ? 21 : 16
        let baseSubSize: CGFloat = (isSynced && isActive) ? 14 : 12
        return VStack(spacing: 5) {
            Text(line.text)
                .font(.system(size: baseMainSize * clampedScale, weight: (isSynced && isActive) ? .bold : .medium))
                .foregroundStyle(isActive ? AppTheme.textPrimary : AppTheme.textPrimary.opacity(0.32))
                .multilineTextAlignment(.center)
            if let trans = line.translation, !trans.isEmpty {
                Text(trans)
                    .font(.system(size: baseSubSize * clampedScale, weight: isActive ? .medium : .regular))
                    .foregroundStyle(isActive ? AppTheme.textSecondary : AppTheme.textTertiary.opacity(0.65))
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 28)
        .scaleEffect((isSynced && isActive) ? 1.03 : 1.0)
        .animation(.easeInOut(duration: 0.22), value: isActive)
    }

    private func lyricControlsBar(showOffset: Bool) -> some View {
        HStack(spacing: 12) {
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
                            .frame(minWidth: 44)
                    }
                    Button("+0.5s") {
                        lyricOffsetSeconds = min(10, lyricOffsetSeconds + 0.5)
                    }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AppTheme.surfacePill, in: Capsule())
                .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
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
            .background(AppTheme.surfacePill, in: Capsule())
            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))

            if let onImportLRC {
                Button(hasCustomLyric ? "换词" : ".lrc") {
                    onImportLRC()
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.accentPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AppTheme.surfacePill, in: Capsule())
                .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
            }

            if hasCustomLyric, let onRemoveCustomLRC {
                Button("还原") {
                    onRemoveCustomLRC()
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.accentRose)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AppTheme.surfacePill, in: Capsule())
                .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
            }

            Button("封面") {
                onTapBackground()
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(AppTheme.accentPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(AppTheme.surfacePill, in: Capsule())
            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10.0, Double(places))
        return (self * factor).rounded() / factor
    }
}
