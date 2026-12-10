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
                    LazyVStack(spacing: 14) {
                        ForEach(Array(document.lines.enumerated()), id: \.element.id) { idx, line in
                            lyricRow(line: line, isActive: idx == activeIndex)
                                .id(line.id)
                                .onTapGesture {
                                    onSeek(line.time)
                                }
                        }
                    }
                    .padding(.vertical, 80)
                }
                .onChange(of: activeIndex) { _, newIndex in
                    guard let newIndex, document.lines.indices.contains(newIndex) else { return }
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(document.lines[newIndex].id, anchor: .center)
                    }
                }
            }
        } else {
            ContentUnavailableView("暂无歌词", systemImage: "quote.bubble")
        }
    }

    private func lyricRow(line: LyricLine, isActive: Bool) -> some View {
        VStack(spacing: 4) {
            Text(line.text)
                .font(isActive ? Font.title3.bold() : Font.body)
                .foregroundStyle(isActive ? Color.primary : Color.secondary)
                .multilineTextAlignment(.center)
            if let trans = line.translation, !trans.isEmpty {
                Text(trans)
                    .font(isActive ? Font.subheadline : Font.caption)
                    .foregroundStyle(isActive ? Color.primary.opacity(0.85) : Color.secondary.opacity(0.7))
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
    }
}
