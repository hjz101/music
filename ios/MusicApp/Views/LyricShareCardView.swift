import MusicCore
import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct LyricPosterTransferable: Transferable {
    let image: UIImage
    let title: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            item.image.pngData() ?? Data()
        }
    }
}

struct LyricShareCardView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("com.hjz101.music.lyricDisplayMode") private var lyricDisplayModeRaw: String = LyricDisplayMode.bilingual.rawValue

    private var lyricDisplayMode: LyricDisplayMode {
        LyricDisplayMode(rawValue: lyricDisplayModeRaw) ?? .bilingual
    }

    let track: Track
    let lines: [LyricLine]
    let initialActiveIndex: Int?

    @State private var selectedIds: Set<Int> = []
    @State private var coverImage: UIImage?
    @State private var renderedPoster: UIImage?

    private let maxSelectedLines = 6

    private var selectedLines: [LyricLine] {
        lines.filter { selectedIds.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                VStack(spacing: 14) {
                    posterPreviewSection
                        .padding(.horizontal, 18)

                    HStack {
                        Text("轻点选择歌词（\(selectedLines.count)/\(maxSelectedLines) 行）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                        Spacer()
                        Button("重置选择") {
                            seedInitialSelection()
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                    }
                    .padding(.horizontal, 20)

                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 8) {
                            ForEach(lines) { line in
                                lyricSelectRow(line)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.bottom, 24)
                    }
                }
                .padding(.top, 8)
            }
            .navigationTitle("歌词海报")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if let previewImage = renderedPoster {
                        ShareLink(
                            item: LyricPosterTransferable(image: previewImage, title: track.title),
                            preview: SharePreview(
                                "\(track.title) - \(track.artist)",
                                image: Image(uiImage: previewImage)
                            )
                        ) {
                            Label("分享", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                }
            }
            .onAppear {
                if selectedIds.isEmpty {
                    seedInitialSelection()
                }
                rerenderPoster()
            }
            .task(id: "\(track.sourceId)::\(track.id)::\(track.artworkURL?.absoluteString ?? "")") {
                coverImage = nil
                let loaded = await loadCoverImage(from: track.artworkURL)
                guard !Task.isCancelled else { return }
                coverImage = loaded
                rerenderPoster()
            }
            .onChange(of: "\(track.sourceId)::\(track.id)") { _, _ in
                seedInitialSelection()
                rerenderPoster()
            }
            .onChange(of: lines.map(\.id)) { _, _ in
                seedInitialSelection()
                rerenderPoster()
            }
            .onChange(of: selectedIds) { _, _ in
                rerenderPoster()
            }
            .onChange(of: colorScheme) { _, _ in
                rerenderPoster()
            }
            .onChange(of: lyricDisplayModeRaw) { _, _ in
                rerenderPoster()
            }
        }
    }

    private func lyricSelectRow(_ line: LyricLine) -> some View {
        let isSelected = selectedIds.contains(line.id)
        let formatted = lyricDisplayMode.formattedLines(for: line)
        return Button {
            toggleSelection(line.id)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(isSelected ? AppTheme.accentPrimary : AppTheme.textTertiary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(formatted.primary)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textPrimary)
                        .multilineTextAlignment(.leading)
                    if let trans = formatted.secondary, !trans.isEmpty {
                        Text(trans)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                isSelected ? AppTheme.accentPrimary.opacity(0.12) : AppTheme.surfacePill,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isSelected ? AppTheme.accentPrimary.opacity(0.5) : AppTheme.borderHairline,
                        lineWidth: 0.8
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var posterPreviewSection: some View {
        Group {
            if let renderedPoster {
                Image(uiImage: renderedPoster)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: Color.black.opacity(0.12), radius: 14, y: 6)
            } else {
                LyricPosterCanvas(
                    track: track,
                    lines: selectedLines,
                    coverImage: coverImage,
                    isDark: colorScheme == .dark,
                    displayMode: lyricDisplayMode
                )
                .frame(maxHeight: 280)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
    }

    private func seedInitialSelection() {
        guard !lines.isEmpty else {
            selectedIds = []
            return
        }
        let anchor = initialActiveIndex ?? 0
        let start = max(0, min(anchor, max(0, lines.count - 1)))
        let end = min(lines.count - 1, start + 2)
        selectedIds = Set(lines[start...end].map(\.id))
    }

    private func toggleSelection(_ id: Int) {
        if selectedIds.contains(id) {
            if selectedIds.count > 1 {
                selectedIds.remove(id)
            }
        } else if selectedIds.count < maxSelectedLines {
            selectedIds.insert(id)
        }
    }

    @MainActor
    private func rerenderPoster() {
        let canvas = LyricPosterCanvas(
            track: track,
            lines: selectedLines.isEmpty ? Array(lines.prefix(2)) : selectedLines,
            coverImage: coverImage,
            isDark: colorScheme == .dark,
            displayMode: lyricDisplayMode
        )
        .frame(width: 360)

        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 3.0
        if let image = renderer.uiImage {
            renderedPoster = image
        }
    }

    private func loadCoverImage(from url: URL?) async -> UIImage? {
        guard let url else { return nil }
        if url.isFileURL {
            guard Self.isAllowedLocalCoverURL(url) else { return nil }
            return UIImage(contentsOfFile: url.path)
        }
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            return nil
        }
        guard !AppExperienceModesStore.isOffline else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(from: url)
            guard !Task.isCancelled else { return nil }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return nil
            }
            guard data.count <= 10 * 1024 * 1024 else { return nil }
            return UIImage(data: data)
        } catch {
            return nil
        }
    }

    private static func isAllowedLocalCoverURL(_ url: URL) -> Bool {
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath().path
        let allowedRoots: [URL] = [
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
            FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        ].compactMap { $0 }
        return allowedRoots.contains { root in
            let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
            return canonical == rootPath || canonical.hasPrefix(rootPath + "/")
        }
    }
}

private struct LyricPosterCanvas: View {
    let track: Track
    let lines: [LyricLine]
    let coverImage: UIImage?
    let isDark: Bool
    let displayMode: LyricDisplayMode

    var body: some View {
        let bgColors: [Color] = isDark
            ? [Color(red: 0.10, green: 0.12, blue: 0.22), Color(red: 0.16, green: 0.13, blue: 0.28)]
            : [Color(red: 0.94, green: 0.95, blue: 1.0), Color(red: 0.98, green: 0.93, blue: 0.97)]
        let primaryText: Color = isDark ? .white : Color(red: 0.11, green: 0.13, blue: 0.22)
        let secondaryText: Color = isDark ? Color.white.opacity(0.68) : Color(red: 0.36, green: 0.39, blue: 0.50)

        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Group {
                    if let coverImage {
                        Image(uiImage: coverImage)
                            .resizable()
                            .scaledToFill()
                    } else {
                        LinearGradient(
                            colors: [
                                Color(red: 0.55, green: 0.50, blue: 0.98),
                                Color(red: 0.35, green: 0.78, blue: 0.96)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .overlay {
                            Image(systemName: "music.note")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                    }
                }
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(.headline.bold())
                        .foregroundStyle(primaryText)
                        .lineLimit(2)
                    Text(track.artist)
                        .font(.subheadline)
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("“")
                    .font(.system(size: 36, weight: .bold, design: .serif))
                    .foregroundStyle(Color(red: 0.45, green: 0.46, blue: 0.95).opacity(0.65))
                    .padding(.bottom, -16)

                ForEach(lines) { line in
                    let formatted = displayMode.formattedLines(for: line)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(formatted.primary)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        if let trans = formatted.secondary, !trans.isEmpty {
                            Text(trans)
                                .font(.footnote)
                                .foregroundStyle(secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(.vertical, 4)

            HStack {
                Text(track.album?.isEmpty == false ? "《\(track.album!)》" : "欣然")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)
                Spacer()
                Text("欣然")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(secondaryText.opacity(0.75))
            }
            .padding(.top, 4)
        }
        .padding(24)
        .background(
            LinearGradient(
                colors: bgColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }
}
