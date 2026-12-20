import MusicCore
import SwiftUI
import UIKit
import WebKit

/// Account center for logging into official music platforms via embedded WKWebView or Cookie,
/// enabling official-API playback and one-tap personal playlist import.
struct PlatformAccountsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    var showsDismissButton: Bool = true

    @State private var webLoginPlatform: PlatformCode?
    @State private var manualCookiePlatform: PlatformCode?
    @State private var manualCookieDraft: String = ""
    @State private var syncPlaylistsPlatform: PlatformCode?
    @State private var statusBanner: String?

    private let accountService = OfficialAccountService()

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.14
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        if let statusBanner {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(AppTheme.accentMint)
                                Text(statusBanner)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Spacer()
                                Button {
                                    self.statusBanner = nil
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption2.bold())
                                        .foregroundStyle(AppTheme.textTertiary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(12)
                            .glassCard(cornerRadius: 16, tint: AppTheme.accentMint)
                        }

                        // Priority toggle
                        Toggle(
                            isOn: Binding(
                                get: { env.platformAccountStore.preferOfficialAccountPlayback },
                                set: { env.platformAccountStore.preferOfficialAccountPlayback = $0 }
                            )
                        ) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("优先使用已登录官方账号 API 播放")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("网易云 / QQ 登录后直连官方接口播歌与同步个人歌单；加密或受限曲目自动回退解析插件")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.accentPrimary)
                        .padding(14)
                        .glassCard(cornerRadius: 20)

                        VStack(spacing: 12) {
                            ForEach(PlatformAccountStore.supportedPlatforms, id: \.code) { platform in
                                platformAccountCard(platform)
                            }
                        }

                        Text("说明：登录凭证仅加密保存在本机系统 Keychain，不上传任何第三方服务器，也不会包含在 JSON 备份中。")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textTertiary)
                            .padding(.horizontal, 4)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle("平台账号与官方播放")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showsDismissButton {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") { dismiss() }
                            .fontWeight(.semibold)
                    }
                }
            }
            .sheet(item: $webLoginPlatform) { platform in
                PlatformWebLoginSheet(platform: platform) { cookieHeader in
                    Task { await saveVerifiedCookie(cookieHeader, for: platform) }
                }
                .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(item: $syncPlaylistsPlatform) { platform in
                if let session = env.platformAccountStore.session(for: platform) {
                    PlatformAccountPlaylistsSheet(platform: platform, session: session) { importedMsg in
                        statusBanner = importedMsg
                    }
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
                }
            }
            .alert(
                "粘贴 \(manualCookiePlatform?.displayName ?? "") Cookie",
                isPresented: Binding(
                    get: { manualCookiePlatform != nil },
                    set: { if !$0 { manualCookiePlatform = nil } }
                )
            ) {
                TextField("粘贴完整 Cookie 字符串", text: $manualCookieDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("取消", role: .cancel) {
                    manualCookiePlatform = nil
                    manualCookieDraft = ""
                }
                Button("保存验证") {
                    if let platform = manualCookiePlatform {
                        let raw = manualCookieDraft
                        manualCookiePlatform = nil
                        manualCookieDraft = ""
                        Task { await saveVerifiedCookie(raw, for: platform) }
                    }
                }
            } message: {
                Text("Cookie 仅保存在本机系统 Keychain，用于调用官方歌单与播放接口。")
            }
        }
    }

    private func platformAccountCard(_ platform: PlatformCode) -> some View {
        let session = env.platformAccountStore.session(for: platform)
        let choice = DiscoverPlatformChoice.all.first(where: { $0.code == platform })
        let gradient = choice?.gradient ?? [AppTheme.accentPrimary, AppTheme.accentSecondary]
        let shortMark = choice?.shortMark ?? platform.code.uppercased()
        let supportsDirectAPI = (platform == .wy || platform == .tx)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 42, height: 42)
                    if let avatar = session?.avatarURL {
                        ArtworkView(url: avatar, seed: platform.code, cornerRadius: 21, iconSize: 18)
                            .frame(width: 42, height: 42)
                            .clipShape(Circle())
                    } else {
                        Text(shortMark)
                            .font(.system(size: 16, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(platform.displayName)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        if let session {
                            GlassBadge(
                                text: session.isVIPHint ? "已登录 · VIP" : "已登录",
                                tint: AppTheme.accentMint
                            )
                        } else if supportsDirectAPI {
                            GlassBadge(text: "支持官方播歌+歌单", tint: AppTheme.accentPrimary)
                        }
                    }

                    if let session {
                        Text(session.nickname)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    } else {
                        Text(supportsDirectAPI ? "登录后可同步个人歌单与官方高音质直链" : "可网页绑定会话并配合公开链接导入歌单")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textTertiary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)
            }

            HStack(spacing: 8) {
                if session != nil {
                    if supportsDirectAPI {
                        Button {
                            syncPlaylistsPlatform = platform
                        } label: {
                            Label("导入账号歌单", systemImage: "music.note.list")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.accentInkForeground)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(AppTheme.accentInk, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        webLoginPlatform = platform
                    } label: {
                        Text("重新登录")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(AppTheme.surfaceSubtle, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button(role: .destructive) {
                        env.platformAccountStore.logout(platform: platform)
                        clearWebCookies(for: platform)
                        statusBanner = "已退出「\(platform.displayName)」账号并清除本地 Cookie"
                    } label: {
                        Text("退出")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentRose)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(AppTheme.accentRose.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        webLoginPlatform = platform
                    } label: {
                        Label("官方网页登录", systemImage: "person.crop.circle.badge.checkmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(AppTheme.accentInk, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        manualCookieDraft = ""
                        manualCookiePlatform = platform
                    } label: {
                        Text("粘贴 Cookie")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppTheme.textSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(AppTheme.surfaceSubtle, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    private func saveVerifiedCookie(_ rawCookie: String, for platform: PlatformCode) async {
        let cleaned = rawCookie.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let session = await accountService.verifySession(platform: platform, cookieHeader: cleaned)
        do {
            try env.platformAccountStore.saveAccount(session: session, cookieHeader: cleaned)
            statusBanner = "已登录「\(platform.displayName)」：\(session.nickname)"
        } catch {
            statusBanner = "保存登录态失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    private func clearWebCookies(for platform: PlatformCode) {
        let domains = PlatformWebLoginSheet.cookieDomains(for: platform)
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            for cookie in cookies where domains.contains(where: { cookie.domain.lowercased().contains($0) }) {
                store.delete(cookie)
            }
        }
    }
}

extension PlatformCode: Identifiable {
    public var id: String { code }
}

// MARK: - Embedded Official Web Login Sheet (WKWebView)

private struct PlatformWebLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    let platform: PlatformCode
    let onCapturedCookie: (String) -> Void

    @State private var hintMessage: String = "请在下方完成官方账号登录，登录成功后点击右上角「完成导入」"
    @State private var isCapturing = false

    static func loginURL(for platform: PlatformCode) -> URL {
        switch platform {
        case .wy: return URL(string: "https://music.163.com/m/login")!
        case .tx: return URL(string: "https://y.qq.com/")!
        case .kg: return URL(string: "https://m.kugou.com/")!
        case .kw: return URL(string: "https://m.kuwo.cn/")!
        case .mg: return URL(string: "https://music.migu.cn/")!
        case .qs: return URL(string: "https://music.douyin.com/")!
        case .custom: return URL(string: "https://music.163.com/")!
        }
    }

    static func cookieDomains(for platform: PlatformCode) -> [String] {
        switch platform {
        case .wy: return ["163.com", "music.163.com"]
        case .tx: return ["qq.com", "y.qq.com"]
        case .kg: return ["kugou.com"]
        case .kw: return ["kuwo.cn"]
        case .mg: return ["migu.cn"]
        case .qs: return ["douyin.com", "qishui"]
        case .custom: return []
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .font(.caption)
                        .foregroundStyle(AppTheme.accentPrimary)
                    Text(hintMessage)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)

                PlatformLoginWebView(url: Self.loginURL(for: platform))
            }
            .navigationTitle("登录 \(platform.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        captureCookies()
                    } label: {
                        if isCapturing {
                            ProgressView()
                        } else {
                            Text("完成导入")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(isCapturing)
                }
            }
        }
    }

    private func captureCookies() {
        isCapturing = true
        let domains = Self.cookieDomains(for: platform)
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            let matched = cookies.filter { cookie in
                domains.contains { cookie.domain.lowercased().contains($0) }
            }
            let header = matched.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            Task { @MainActor in
                isCapturing = false
                guard !header.isEmpty else {
                    hintMessage = "暂未检测到登录 Cookie，请先在页面中完成登录后再点「完成导入」"
                    return
                }
                onCapturedCookie(header)
                dismiss()
            }
        }
    }
}

private struct PlatformLoginWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - Logged-In Account Personal Playlists Import Sheet

private struct PlatformAccountPlaylistsSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let platform: PlatformCode
    let session: PlatformAccountSession
    let onImported: (String) -> Void

    @State private var playlists: [RemotePlaylist] = []
    @State private var isLoading = false
    @State private var importingId: String?
    @State private var importedIds: Set<String> = []
    @State private var errorMessage: String?

    private let accountService = OfficialAccountService()

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                if isLoading && playlists.isEmpty {
                    ProgressView("正在同步「\(session.nickname)」的歌单...")
                } else if playlists.isEmpty {
                    ContentUnavailableView(
                        "未读取到账号歌单",
                        systemImage: "music.note.list",
                        description: Text(errorMessage ?? "请确认登录态未过期，或改用歌单分享链接导入。")
                    )
                } else {
                    List {
                        ForEach(playlists, id: \.self) { sheet in
                            HStack(spacing: 12) {
                                ArtworkView(
                                    url: sheet.artworkURL,
                                    seed: sheet.title,
                                    cornerRadius: 10,
                                    icon: "music.note.list",
                                    iconSize: 20
                                )
                                .frame(width: 48, height: 48)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(sheet.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                    Text(sheet.description ?? sheet.artist ?? platform.displayName)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                if importingId == sheet.id {
                                    ProgressView().controlSize(.small)
                                } else if importedIds.contains(sheet.id) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(AppTheme.accentMint)
                                } else {
                                    Button("导入") {
                                        Task { await importSinglePlaylist(sheet) }
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentInkForeground)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(AppTheme.accentInk, in: Capsule())
                                    .buttonStyle(.plain)
                                }
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("\(platform.displayName) · 我的歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await loadPlaylists()
            }
        }
    }

    private func loadPlaylists() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            playlists = try await accountService.fetchUserPlaylists(platform: platform, session: session)
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func importSinglePlaylist(_ sheet: RemotePlaylist) async {
        importingId = sheet.id
        defer { importingId = nil }
        let providers = env.pluginManager.catalogProviders(forPlatform: platform, preferredSourceId: nil)
        var allTracks: [Track] = []
        var seen = Set<String>()
        for page in 1...5 {
            guard let res = await OfficialCatalogService.shared.fetchPlaylistDetail(
                platform: platform,
                sheet: sheet,
                page: page,
                pluginProviders: providers
            ) else { break }
            var added = 0
            for t in res.value.tracks {
                let k = "\(t.sourceId)::\(t.id)"
                if seen.insert(k).inserted {
                    allTracks.append(t)
                    added += 1
                }
            }
            if res.value.isEnd || added == 0 { break }
        }
        guard !allTracks.isEmpty else {
            errorMessage = "未获取到「\(sheet.title)」的歌曲列表"
            return
        }
        env.libraryStore.importPlaylist(name: sheet.title, tracks: allTracks)
        importedIds.insert(sheet.id)
        onImported("已导入「\(sheet.title)」（共 \(allTracks.count) 首）")
    }
}
