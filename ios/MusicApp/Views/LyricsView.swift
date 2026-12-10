import MusicCore
import SwiftUI

struct LyricsView: View {
    let document: LyricDocument?
    let currentTime: TimeInterval
    let onSeek: (TimeInterval) -> Void

    var body: some View {
        if let document, !document.lines.isEmpty {
            let activeIndex = document.activeLineIndex(at: currentTime)
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 18) {
                        ForEach(Array(document.lines.enumerated()), id: \.element.id) { idx, line in
                            lyricRow(line: line, isActive: idx == activeIndex)
                                .id(line.id)
                                .onTapGesture {
                                    onSeek(line.time)
                                }
                        }
                    }
                    .padding(.vertical, 96)
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.14),
                            .init(color: .black, location: 0.86),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .onChange(of: activeIndex) { _, newIndex in
                    guard let newIndex, document.lines.indices.contains(newIndex) else { return }
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        proxy.scrollTo(document.lines[newIndex].id, anchor: .center)
                    }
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
                Text("轻点屏幕返回封面")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textTertiary)
            }
        }
    }

    private func lyricRow(line: LyricLine, isActive: Bool) -> some View {
        VStack(spacing: 5) {
            Text(line.text)
                .font(isActive ? Font.title2.bold() : Font.body.weight(.medium))
                .foregroundStyle(isActive ? AppTheme.textPrimary : AppTheme.textPrimary.opacity(0.32))
                .multilineTextAlignment(.center)
            if let trans = line.translation, !trans.isEmpty {
                Text(trans)
                    .font(isActive ? Font.subheadline.weight(.medium) : Font.caption)
                    .foregroundStyle(isActive ? AppTheme.textSecondary : AppTheme.textTertiary.opacity(0.65))
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 28)
        .scaleEffect(isActive ? 1.03 : 1.0)
        .animation(.easeInOut(duration: 0.22), value: isActive)
    }
}
