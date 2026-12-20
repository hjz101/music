import MusicCore
import SwiftUI
import UIKit

/// Half-to-full Liquid Glass sheet displaying hot and recent comments for a track.
struct TrackCommentsSheet: View {
    @Environment(\.dismiss) private var dismiss

    let track: Track

    @State private var sourcePlatform: PlatformCode = .wy
    @State private var hotComments: [TrackComment] = []
    @State private var recentComments: [TrackComment] = []
    @State private var totalCount: Int = 0
    @State private var currentPage: Int = 0
    @State private var hasMore: Bool = false
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var copiedToast: String?

    private let service = TrackCommentsAndMVService()

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: track.artworkURL, artworkOpacity: 0.14)

                if isLoading && hotComments.isEmpty && recentComments.isEmpty {
                    ProgressView("正在加载精彩评论...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if hotComments.isEmpty && recentComments.isEmpty {
                    ContentUnavailableView(
                        "暂无评论",
                        systemImage: "text.bubble",
                        description: Text(errorMessage ?? "暂未拉取到该曲目的热门评论，可稍后下拉重试。")
                    )
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            headerTrackCard

                            if !hotComments.isEmpty {
                                sectionHeader("精彩热评", icon: "flame.fill", tint: AppTheme.accentRose, count: hotComments.count)
                                ForEach(hotComments) { comment in
                                    commentCard(comment)
                                }
                            }

                            if !recentComments.isEmpty {
                                sectionHeader("最新评论", icon: "clock.fill", tint: AppTheme.accentPrimary, count: totalCount)
                                ForEach(recentComments) { comment in
                                    commentCard(comment)
                                }
                            }

                            if hasMore {
                                Button {
                                    Task { await loadMore() }
                                } label: {
                                    HStack(spacing: 8) {
                                        if isLoadingMore {
                                            ProgressView().controlSize(.small)
                                        }
                                        Text(isLoadingMore ? "加载中..." : "加载更多评论")
                                            .font(.subheadline.weight(.semibold))
                                    }
                                    .foregroundStyle(AppTheme.accentPrimary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .glassCard(cornerRadius: 16)
                                }
                                .buttonStyle(.plain)
                                .disabled(isLoadingMore)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 32)
                    }
                    .refreshable {
                        await loadInitial()
                    }
                }

                if let copiedToast {
                    VStack {
                        Spacer()
                        Text(copiedToast)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.72), in: Capsule())
                            .padding(.bottom, 22)
                    }
                    .transition(.opacity)
                }
            }
            .navigationTitle(totalCount > 0 ? "评论 (\(formatCount(totalCount)))" : "歌曲评论")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task {
                await loadInitial()
            }
        }
    }

    private var headerTrackCard: some View {
        HStack(spacing: 12) {
            ArtworkView(url: track.artworkURL, seed: track.title, cornerRadius: 12, iconSize: 18)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            GlassBadge(text: "\(sourcePlatform.displayName)评论", tint: AppTheme.accentPrimary)
        }
        .padding(12)
        .glassCard(cornerRadius: 18)
    }

    private func sectionHeader(_ title: String, icon: String, tint: Color, count: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(AppTheme.textPrimary)
            if count > 0 {
                Text("(\(formatCount(count)))")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textTertiary)
            }
            Spacer()
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }

    private func commentCard(_ comment: TrackComment) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ArtworkView(
                    url: comment.avatarURL,
                    seed: comment.author,
                    cornerRadius: 16,
                    icon: "person.fill",
                    iconSize: 14
                )
                .frame(width: 32, height: 32)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(comment.author)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if comment.timeMillis > 0 {
                            Text(formatDate(comment.timeMillis))
                        }
                        if let loc = comment.location, !loc.isEmpty {
                            Text("· \(loc)")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textTertiary)
                }

                Spacer()

                HStack(spacing: 3) {
                    Image(systemName: "hand.thumbsup.fill")
                        .font(.system(size: 10))
                    Text(formatCount(comment.likedCount))
                        .font(.caption2.monospacedDigit().weight(.medium))
                }
                .foregroundStyle(comment.isHot ? AppTheme.accentRose : AppTheme.textTertiary)
            }

            Text(comment.content)
                .font(.subheadline)
                .foregroundStyle(AppTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(3)

            if let replied = comment.repliedContent, !replied.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    if let repliedAuthor = comment.repliedAuthor, !repliedAuthor.isEmpty {
                        Text("@\(repliedAuthor)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                    }
                    Text(replied)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(3)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 18)
        .contextMenu {
            Button {
                UIPasteboard.general.string = comment.content
                showCopiedToast("已复制评论内容")
            } label: {
                Label("复制评论", systemImage: "doc.on.doc")
            }
        }
    }

    private func loadInitial() async {
        isLoading = true
        errorMessage = nil
        currentPage = 0
        defer { isLoading = false }
        do {
            let page = try await service.fetchComments(for: track, page: 0, pageSize: 20)
            sourcePlatform = page.sourcePlatform
            hotComments = page.hotComments
            recentComments = page.recentComments
            totalCount = page.totalCount
            hasMore = page.hasMore
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func loadMore() async {
        guard !isLoadingMore, hasMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let nextPage = currentPage + 1
        do {
            let page = try await service.fetchComments(for: track, page: nextPage, pageSize: 20)
            let existing = Set(recentComments.map(\.id))
            let appended = page.recentComments.filter { !existing.contains($0.id) }
            recentComments.append(contentsOf: appended)
            currentPage = nextPage
            hasMore = page.hasMore && !appended.isEmpty
        } catch {
            hasMore = false
        }
    }

    private func showCopiedToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.2)) { copiedToast = text }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(.easeOut(duration: 0.2)) { copiedToast = nil }
        }
    }

    private func formatCount(_ count: Int) -> String {
        if count >= 100_000_000 {
            return String(format: "%.1f亿", Double(count) / 100_000_000.0)
        }
        if count >= 10_000 {
            return String(format: "%.1f万", Double(count) / 10_000.0)
        }
        return "\(count)"
    }

    private func formatDate(_ millis: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}
