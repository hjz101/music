import MusicCore
import SwiftUI

struct StorageHealthCleanerSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var onStorageChanged: (() -> Void)? = nil

    @State private var report: StorageHealthReport?
    @State private var isScanning = false
    @State private var cleaningBucket: StorageBucketKind?
    @State private var isCleaningAll = false
    @State private var freedSummaryBanner: String?

    private var scanner: StorageHealthScanner {
        StorageHealthScanner(
            configuration: .live(
                streamCacheDirectory: env.streamCacheManager.directory,
                downloadsDirectory: env.downloadManager.downloadsDirectory
            )
        )
    }

    private var isBusy: Bool {
        isScanning || isCleaningAll || cleaningBucket != nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SettingsBackdropView()

                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if let freedSummaryBanner {
                            SettingsFeedbackBanner(isLoading: false, message: freedSummaryBanner) {
                                self.freedSummaryBanner = nil
                            }
                        }

                        summaryAndBreakdownCard

                        oneTapCleanButton

                        bucketsDetailCard

                        safetyNoticeCard
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 36)
                }
            }
            .navigationTitle("存储空间体检与清理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await refreshScan() }
                    } label: {
                        if isScanning {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(isBusy)
                    .accessibilityLabel("重新扫描")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task {
                await refreshScan()
            }
        }
    }

    // MARK: - Summary & Stacked Breakdown Bar

    private var summaryAndBreakdownCard: some View {
        let totalBytes = report?.totalBytes ?? 0
        let reclaimableBytes = report?.reclaimableBytes ?? 0
        let buckets = report?.buckets ?? []

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("已扫描存储总计")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                    if isScanning && report == nil {
                        ProgressView()
                            .padding(.top, 4)
                    } else {
                        Text(SettingsFormatters.formatByteSize(totalBytes))
                            .font(.title2.weight(.bold).monospacedDigit())
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    GlassBadge(
                        text: reclaimableBytes > 0
                            ? "可回收 \(SettingsFormatters.formatByteSize(reclaimableBytes))"
                            : "空间很干净",
                        tint: reclaimableBytes > 0 ? AppTheme.accentPrimary : AppTheme.accentMint
                    )
                    if let scannedAt = report?.scannedAt {
                        Text("扫描于 \(scannedAt.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                }
            }

            // Visual stacked horizontal breakdown bar
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let denominator = max(Int64(1), totalBytes)
                let nonEmpty = buckets.filter { $0.bytes > 0 }

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(AppTheme.surfaceSubtle)

                    if !nonEmpty.isEmpty {
                        HStack(spacing: 2) {
                            ForEach(nonEmpty) { stat in
                                let fraction = CGFloat(stat.bytes) / CGFloat(denominator)
                                Rectangle()
                                    .fill(bucketColor(for: stat.kind))
                                    .frame(width: max(6, (width - CGFloat(max(0, nonEmpty.count - 1)) * 2) * fraction))
                            }
                        }
                        .clipShape(Capsule())
                    }
                }
            }
            .frame(height: 12)

            // Compact color legend
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 112), spacing: 8)],
                alignment: .leading,
                spacing: 6
            ) {
                ForEach(StorageBucketKind.allCases) { kind in
                    let stat = report?.stat(for: kind)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(bucketColor(for: kind))
                            .frame(width: 7, height: 7)
                        Text(shortLegendTitle(for: kind))
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                        Text(SettingsFormatters.formatByteSize(stat?.bytes ?? 0))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22, tint: AppTheme.accentSecondary)
    }

    // MARK: - One-Tap Clean CTA

    private var oneTapCleanButton: some View {
        let reclaimable = report?.reclaimableBytes ?? 0
        return Button {
            Task { await cleanAllReclaimable() }
        } label: {
            HStack(spacing: 10) {
                if isCleaningAll {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: "sparkles")
                        .font(.subheadline.weight(.bold))
                }
                Text(
                    isCleaningAll
                        ? "正在安全清理可回收缓存..."
                        : (reclaimable > 0
                            ? "一键清理可回收空间（\(SettingsFormatters.formatByteSize(reclaimable))）"
                            : "一键清理可回收空间（暂无可清理项）")
                )
                .font(.subheadline.weight(.bold))
            }
            .foregroundStyle(reclaimable > 0 ? Color.white : AppTheme.textTertiary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                reclaimable > 0
                    ? AnyShapeStyle(AppTheme.primaryGradient)
                    : AnyShapeStyle(AppTheme.surfaceRow),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(AppTheme.borderHairline, lineWidth: reclaimable > 0 ? 0 : 0.8)
            )
        }
        .buttonStyle(TactileScaleButtonStyle())
        .disabled(isBusy || reclaimable == 0)
    }

    // MARK: - Per-Bucket Breakdown List

    private var bucketsDetailCard: some View {
        let stats = report?.buckets ?? StorageBucketKind.allCases.map {
            StorageBucketStat(kind: $0, bytes: 0, fileCount: 0)
        }

        return VStack(spacing: 14) {
            ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                bucketRow(stat)
                if index < stats.count - 1 {
                    Divider().overlay(AppTheme.surfaceSubtle)
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    private func bucketRow(_ stat: StorageBucketStat) -> some View {
        let tint = bucketColor(for: stat.kind)
        let isCleaningThis = cleaningBucket == stat.kind

        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(tint.opacity(0.16))
                    .frame(width: 38, height: 38)
                Image(systemName: stat.kind.systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(stat.kind.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    if !stat.isReclaimable {
                        GlassBadge(text: "受保护", tint: AppTheme.accentMint)
                    }
                }
                Text(stat.kind.subtitle)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Text(SettingsFormatters.formatByteSize(stat.bytes))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("· \(stat.fileCount) 个文件")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppTheme.textTertiary)
                }
            }

            Spacer(minLength: 6)

            if stat.isReclaimable {
                Button {
                    Task { await cleanSingleBucket(stat.kind) }
                } label: {
                    HStack(spacing: 4) {
                        if isCleaningThis {
                            ProgressView().controlSize(.mini)
                        } else {
                            Text("清理")
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(stat.bytes > 0 ? AppTheme.accentPrimary : AppTheme.textTertiary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(AppTheme.surfacePill, in: Capsule())
                    .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .disabled(isBusy || stat.bytes == 0)
            } else {
                Image(systemName: "lock.shield.fill")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.accentMint.opacity(0.85))
                    .padding(.trailing, 4)
            }
        }
    }

    private var safetyNoticeCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.shield.fill")
                .font(.subheadline)
                .foregroundStyle(AppTheme.accentMint)
                .padding(.top, 2)
            Text("安全清理策略：仅清理可再生的播放缓存、Ogg/Opus 孤儿 .caf 解码文件、封面缩略图缓存及临时导出残留；绝不会删除数据库、本地导入原曲、离线下载曲库或用户歌单。")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .glassCard(cornerRadius: 18, fillOpacity: 0.7)
    }

    // MARK: - Actions

    private func refreshScan() async {
        isScanning = true
        defer { isScanning = false }
        report = await scanner.scan()
    }

    private func cleanSingleBucket(_ kind: StorageBucketKind) async {
        guard kind.isReclaimable, !isBusy else { return }
        cleaningBucket = kind
        defer { cleaningBucket = nil }

        if kind == .streamCache {
            try? env.streamCacheManager.clearAll()
        }
        let result = await scanner.cleanBucket(kind)
        if kind == .streamCache {
            try? env.streamCacheManager.clearAll()
        }
        report = await scanner.scan()
        onStorageChanged?()

        if result.freedBytes > 0 || result.removedFileCount > 0 {
            freedSummaryBanner = "已清理「\(kind.displayName)」，释放 \(SettingsFormatters.formatByteSize(result.freedBytes))（移除 \(result.removedFileCount) 个文件）"
        } else {
            freedSummaryBanner = "「\(kind.displayName)」当前已无可清理缓存"
        }
    }

    private func cleanAllReclaimable() async {
        guard !isBusy else { return }
        isCleaningAll = true
        defer { isCleaningAll = false }

        let preStreamBytes = report?.stat(for: .streamCache)?.bytes ?? 0
        try? env.streamCacheManager.clearAll()
        let bulk = await scanner.cleanAllReclaimable()
        try? env.streamCacheManager.clearAll()

        let effectiveFreed = max(bulk.freedBytes, bulk.freedBytes + (bulk.freedBytes == 0 ? preStreamBytes : 0))
        report = bulk.report
        onStorageChanged?()

        if effectiveFreed > 0 || bulk.removedFileCount > 0 {
            freedSummaryBanner = "一键清理完成：共释放 \(SettingsFormatters.formatByteSize(effectiveFreed))（清理 \(bulk.removedFileCount) 个缓存与临时文件）"
        } else {
            freedSummaryBanner = "当前可回收空间已清空，无需清理"
        }
    }

    private func bucketColor(for kind: StorageBucketKind) -> Color {
        switch kind {
        case .streamCache: return AppTheme.accentSecondary
        case .downloads: return AppTheme.accentMint
        case .transcodedCAF: return AppTheme.accentLavender
        case .artworkThumbnails: return AppTheme.accentRose
        case .temporaryExports: return Color.orange
        }
    }

    private func shortLegendTitle(for kind: StorageBucketKind) -> String {
        switch kind {
        case .streamCache: return "流缓存"
        case .downloads: return "离线下载"
        case .transcodedCAF: return "CAF 解码"
        case .artworkThumbnails: return "封面缓存"
        case .temporaryExports: return "临时导出"
        }
    }
}
