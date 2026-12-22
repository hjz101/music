import CoreImage.CIFilterBuiltins
import MusicCore
import SwiftUI
import UIKit

/// NFC physical vinyl tag reader/writer & printable QR vinyl card studio (#15).
struct NFCVinylSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var nfcService = NFCVinylTagService.shared
    @State private var selectedKind: NFCVinylKind = .track
    @State private var selectedPlaylistId: String = ""
    @State private var playbackToast: String?
    @State private var copiedURI: Bool = false

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: selectedArtworkURL, artworkOpacity: 0.20)

                ScrollView {
                    VStack(spacing: 16) {
                        targetPickerCard
                        nfcActionCard
                        if let playbackToast {
                            toastBanner(playbackToast)
                        }
                        qrVinylFallbackCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("NFC 黑胶贴纸与二维码卡")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                if selectedPlaylistId.isEmpty, let first = env.libraryStore.playlists.first {
                    selectedPlaylistId = first.playlistId
                }
                if env.playerService.currentTrack == nil && !env.libraryStore.playlists.isEmpty {
                    selectedKind = .playlist
                }
                nfcService.onPayloadScanned = { payload in
                    playDecodedPayload(payload)
                }
            }
            .onDisappear {
                nfcService.onPayloadScanned = nil
            }
        }
    }

    // MARK: - Current Target Resolution

    private var selectedTrack: Track? {
        env.playerService.currentTrack ?? env.libraryStore.favorites.first ?? env.localLibraryManager.allTracks.first
    }

    private var selectedPlaylist: UserPlaylistRecord? {
        if let match = env.libraryStore.playlists.first(where: { $0.playlistId == selectedPlaylistId }) {
            return match
        }
        return env.libraryStore.playlists.first
    }

    private var currentPayload: NFCVinylPayload? {
        switch selectedKind {
        case .track:
            guard let track = selectedTrack else { return nil }
            return NFCVinylLinkCodec.payload(for: track)
        case .playlist:
            guard let playlist = selectedPlaylist else { return nil }
            return NFCVinylLinkCodec.payload(forPlaylistId: playlist.playlistId, name: playlist.name)
        }
    }

    private var encodedURIString: String? {
        guard let payload = currentPayload else { return nil }
        return try? NFCVinylLinkCodec.encodeString(payload)
    }

    private var selectedArtworkURL: URL? {
        switch selectedKind {
        case .track:
            return selectedTrack?.artworkURL
        case .playlist:
            return selectedPlaylist?.decodedTracks().first?.artworkURL
        }
    }

    private var selectedTitle: String {
        switch selectedKind {
        case .track:
            return selectedTrack?.title ?? "暂无可绑定曲目"
        case .playlist:
            return selectedPlaylist?.name ?? "暂无可绑定歌单"
        }
    }

    private var selectedSubtitle: String {
        switch selectedKind {
        case .track:
            return selectedTrack?.artist ?? "请先播放或收藏一首歌曲"
        case .playlist:
            let count = selectedPlaylist?.decodedTracks().count ?? 0
            return "共 \(count) 首曲目 · 碰触立即顺序播放"
        }
    }

    // MARK: - Cards

    private var targetPickerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("绑定对象", selection: $selectedKind) {
                Text("当前曲目").tag(NFCVinylKind.track)
                Text("自建歌单").tag(NFCVinylKind.playlist)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 12) {
                ArtworkView(
                    url: selectedArtworkURL,
                    seed: selectedTitle,
                    cornerRadius: 14,
                    icon: selectedKind == .track ? "opticaldisc.fill" : "music.note.list",
                    iconSize: 24
                )
                .frame(width: 58, height: 58)

                VStack(alignment: .leading, spacing: 3) {
                    Text(selectedTitle)
                        .font(.headline)
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    Text(selectedSubtitle)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer()
            }

            if selectedKind == .playlist && !env.libraryStore.playlists.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(env.libraryStore.playlists, id: \.playlistId) { playlist in
                            let active = playlist.playlistId == selectedPlaylist?.playlistId
                            Button {
                                selectedPlaylistId = playlist.playlistId
                            } label: {
                                Text(playlist.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(active ? .white : AppTheme.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        active ? AnyShapeStyle(AppTheme.primaryGradient) : AnyShapeStyle(AppTheme.surfaceSubtle),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private var nfcActionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "wave.3.right.circle.fill")
                    .font(.title2)
                    .foregroundStyle(nfcService.isHardwareNFCAvailable ? AppTheme.accentPrimary : AppTheme.textTertiary)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("实体 NFC 黑胶贴纸")
                            .font(.headline)
                            .foregroundStyle(AppTheme.textPrimary)
                        GlassBadge(
                            text: nfcService.isHardwareNFCAvailable ? "NFC 就绪" : "降级模式",
                            tint: nfcService.isHardwareNFCAvailable ? AppTheme.accentMint : AppTheme.accentRose
                        )
                    }
                    Text(nfcService.availabilityNote)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                Button {
                    guard let payload = currentPayload else { return }
                    nfcService.beginWriteSession(payload: payload)
                } label: {
                    Label("写入 NFC 标签", systemImage: "square.and.arrow.down.on.square.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            currentPayload != nil ? AnyShapeStyle(AppTheme.primaryGradient) : AnyShapeStyle(Color.gray.opacity(0.4)),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                }
                .disabled(currentPayload == nil)
                .buttonStyle(TactileScaleButtonStyle())

                Button {
                    nfcService.beginReadSession()
                } label: {
                    Label("轻触读取", systemImage: "wave.3.left")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(AppTheme.borderHairline, lineWidth: 0.7)
                        )
                }
                .buttonStyle(TactileScaleButtonStyle())
            }

            nfcStatusRow
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    @ViewBuilder
    private var nfcStatusRow: some View {
        switch nfcService.state {
        case .idle:
            EmptyView()
        case .reading:
            Label("正在等待 NFC 黑胶标签靠近…", systemImage: "antenna.radiowaves.left.and.right")
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.accentPrimary)
        case .writing:
            Label("请将标签贴近手机顶部完成写入…", systemImage: "arrow.down.doc.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.accentPrimary)
        case .succeeded(let msg):
            Label(msg, systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.accentMint)
        case .failed(let msg):
            Label(msg, systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.accentRose)
        }
    }

    // MARK: - QR Code Vinyl Card Fallback

    private var qrVinylFallbackCard: some View {
        let uri = encodedURIString
        let qrImage = uri.flatMap(generateQRCodeImage(from:))

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("黑胶二维码实体卡（免 NFC 权限通用）")
                        .font(.headline)
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("无需 NFC 签名权限，打印或贴在桌面摆件上扫码即可唤起欣然播放")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
            }

            if let uri, let qrImage {
                VStack(spacing: 14) {
                    HStack(spacing: 16) {
                        Image(uiImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 126, height: 126)
                            .padding(10)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .shadow(color: AppTheme.softShadow, radius: 10, y: 4)

                        VStack(alignment: .leading, spacing: 6) {
                            GlassBadge(
                                text: selectedKind == .track ? "XINRAN VINYL TRACK" : "XINRAN VINYL PLAYLIST",
                                tint: AppTheme.accentLavender
                            )
                            Text(selectedTitle)
                                .font(.headline)
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(2)
                            Text(selectedSubtitle)
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(2)

                            Text(uri)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(AppTheme.textTertiary)
                                .lineLimit(2)
                                .padding(.top, 2)
                        }
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 10) {
                        Button {
                            UIPasteboard.general.string = uri
                            copiedURI = true
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 1_800_000_000)
                                copiedURI = false
                            }
                        } label: {
                            Label(copiedURI ? "已复制链接" : "复制 URI", systemImage: copiedURI ? "checkmark" : "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(AppTheme.surfacePill, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        ShareLink(
                            item: Image(uiImage: qrImage),
                            preview: SharePreview("欣然黑胶卡 · \(selectedTitle)", image: Image(uiImage: qrImage))
                        ) {
                            Label("分享 / 打印二维码", systemImage: "square.and.arrow.up")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(AppTheme.lavenderGradient, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        if let payload = currentPayload {
                            Button {
                                playDecodedPayload(payload)
                            } label: {
                                Label("模拟碰触", systemImage: "play.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentMint)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(AppTheme.accentMint.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else {
                Text("请先选择一首歌曲或创建一个歌单，以生成专属黑胶 URI 与二维码。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .padding(.vertical, 8)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private func toastBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "opticaldisc.fill")
                .foregroundStyle(AppTheme.accentMint)
            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassCard(cornerRadius: 14)
    }

    // MARK: - Playback Dispatch & QR Generation

    private func playDecodedPayload(_ payload: NFCVinylPayload) {
        switch payload.kind {
        case .playlist:
            if let playlist = env.libraryStore.playlists.first(where: { $0.playlistId == payload.id }) {
                let tracks = playlist.decodedTracks()
                if !tracks.isEmpty {
                    env.playerService.play(tracks: tracks, startIndex: 0)
                    showToast("黑胶触发播放歌单：「\(playlist.name)」")
                    return
                }
            }
            showToast("未在本地曲库找到对应歌单（ID: \(payload.id)）。")

        case .track:
            let candidates = env.playerService.queue
                + env.libraryStore.favorites
                + env.localLibraryManager.allTracks
                + env.allCuratableTracks
            if let matched = candidates.first(where: { track in
                if let src = payload.sourceId, !src.isEmpty {
                    return track.id == payload.id && track.sourceId == src
                }
                return track.id == payload.id
            }) ?? candidates.first(where: { $0.id == payload.id }) {
                env.playerService.play(tracks: [matched], startIndex: 0)
                showToast("黑胶触发播放：「\(matched.title)」")
            } else {
                showToast("曲库中暂未找到「\(payload.title ?? payload.id)」，可先搜索收藏后再碰触。")
            }
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            playbackToast = text
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if playbackToast == text {
                withAnimation(.easeOut(duration: 0.25)) {
                    playbackToast = nil
                }
            }
        }
    }

    private func generateQRCodeImage(from string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
