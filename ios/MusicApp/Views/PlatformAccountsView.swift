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
    @State private var neteaseFeedKind: NeteaseAccountFeedKind?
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

                        // Priority & reverse sync toggles
                        VStack(spacing: 12) {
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

                            Divider().opacity(0.35)

                            Toggle(
                                isOn: Binding(
                                    get: { env.platformAccountStore.syncLikesBackToOfficialAccount },
                                    set: { env.platformAccountStore.syncLikesBackToOfficialAccount = $0 }
                                )
                            ) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("红心收藏同步回官方账号（网易云）")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("在本 App 点击红心/取消收藏网易云曲目时，自动同步到已登录的网易云账号")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            .tint(AppTheme.accentPrimary)
                        }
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
            .sheet(item: $neteaseFeedKind) { feedKind in
                NeteasePersonalFeedSheet(kind: feedKind)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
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

            if session != nil && platform == .wy {
                HStack(spacing: 8) {
                    ForEach([NeteaseAccountFeedKind.dailyRecommend, .personalFM, .cloudDrive]) { kind in
                        Button {
                            neteaseFeedKind = kind
                        } label: {
                            Label(kind.shortTitle, systemImage: kind.systemImage)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.accentPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(AppTheme.accentPrimary.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            } else if session != nil && platform == .tx {
                HStack(spacing: 8) {
                    Button {
                        neteaseFeedKind = .qqDailyRecommend
                    } label: {
                        Label("QQ 官方日推", systemImage: "sparkles")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.accentMint)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(AppTheme.accentMint.opacity(0.14), in: Capsule())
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
        let domains = PlatformCookieVault.cookieDomains(for: platform)
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            for cookie in cookies where domains.contains(where: { cookie.domain.lowercased().contains($0) }) {
                store.delete(cookie)
            }
        }
    }
}

// MARK: - Embedded Official Web Login Sheet (WKWebView)

private struct PlatformLoginOption: Identifiable, Equatable {
    let id: String
    let title: String
    let url: URL
    let desktopMode: Bool
    let autoTriggerLoginJS: String?
}

@Observable
@MainActor
private final class PlatformLoginWebController: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let desktopUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    static let mobileUA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    let platform: PlatformCode
    weak var webView: WKWebView?

    var isDesktopMode: Bool
    var isLoading: Bool = false
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var detectedLoggedIn: Bool = false
    var statusNotice: String?

    private var currentAutoTriggerJS: String?
    private var didAutoTriggerOnCurrentPage = false

    init(platform: PlatformCode, initialOption: PlatformLoginOption) {
        self.platform = platform
        self.isDesktopMode = initialOption.desktopMode
        self.currentAutoTriggerJS = initialOption.autoTriggerLoginJS
        super.init()
    }

    func load(option: PlatformLoginOption) {
        isDesktopMode = option.desktopMode
        currentAutoTriggerJS = option.autoTriggerLoginJS
        didAutoTriggerOnCurrentPage = false
        statusNotice = nil
        applyUserAgent()
        webView?.load(URLRequest(url: option.url))
    }

    func toggleDesktopMode() {
        isDesktopMode.toggle()
        didAutoTriggerOnCurrentPage = false
        applyUserAgent()
        if let currentURL = webView?.url {
            webView?.load(URLRequest(url: currentURL))
        } else {
            webView?.reload()
        }
    }

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() {
        didAutoTriggerOnCurrentPage = false
        webView?.reload()
    }

    func triggerLoginModalNow() {
        guard let js = currentAutoTriggerJS, let webView else { return }
        Task { @MainActor in
            _ = try? await webView.evaluateJavaScript(js)
        }
    }

    func applyUserAgent() {
        webView?.customUserAgent = isDesktopMode ? Self.desktopUA : Self.mobileUA
    }

    func refreshAuthCookieStatus() {
        let domains = PlatformCookieVault.cookieDomains(for: platform)
        let platform = self.platform
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
            let matched = cookies.filter { cookie in
                domains.contains { cookie.domain.lowercased().contains($0) }
            }
            let header = matched.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            let authed = PlatformCookieVault.hasAuthenticatedCookie(in: header, for: platform)
            Task { @MainActor [weak self] in
                self?.detectedLoggedIn = authed
            }
        }
    }

    // MARK: WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences
    ) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        preferences.preferredContentMode = isDesktopMode ? .desktop : .mobile

        guard let url = navigationAction.request.url else {
            return (.allow, preferences)
        }
        let scheme = (url.scheme ?? "").lowercased()
        let host = (url.host ?? "").lowercased()

        // Block App Store download redirects so music sites cannot hijack the login flow.
        if scheme == "itms-apps" || scheme == "itms-appss" || host.contains("apps.apple.com") || host.contains("itunes.apple.com") {
            statusNotice = "已拦截跳往 App Store 下载页，请直接在当前网页完成登录"
            return (.cancel, preferences)
        }

        if scheme == "http" || scheme == "https" || scheme == "about" || scheme == "blob" || scheme == "data" {
            return (.allow, preferences)
        }

        // Allow only explicit QQ/WeChat OAuth quick-login schemes; block generic music-app download deeplinks.
        let allowedAuthSchemes: Set<String> = ["wtloginmqq", "mqq", "mqqapi", "mqqopensdkapi", "tim", "weixin"]
        if allowedAuthSchemes.contains(scheme) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
        return (.cancel, preferences)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        refreshAuthCookieStatus()

        if !didAutoTriggerOnCurrentPage, let js = currentAutoTriggerJS {
            didAutoTriggerOnCurrentPage = true
            // Wait briefly for SPA hydration, then pop open the site's native login modal if not logged in yet.
            Task { @MainActor [weak self, weak webView] in
                try? await Task.sleep(for: .milliseconds(900))
                guard let self, let webView, !self.detectedLoggedIn else { return }
                _ = try? await webView.evaluateJavaScript(js)
                try? await Task.sleep(for: .milliseconds(1200))
                self.refreshAuthCookieStatus()
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
    }

    // MARK: WKUIDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Keep OAuth / target="_blank" login popups inside the same sheet instead of silently dropping them.
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }
}

private struct PlatformWebLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    let platform: PlatformCode
    let onCapturedCookie: (String) -> Void

    @State private var selectedOptionId: String
    @State private var controller: PlatformLoginWebController
    @State private var hintMessage: String
    @State private var isWarningHint = false
    @State private var allowForceImportOnce = false
    @State private var isCapturing = false

    private let options: [PlatformLoginOption]

    init(platform: PlatformCode, onCapturedCookie: @escaping (String) -> Void) {
        self.platform = platform
        self.onCapturedCookie = onCapturedCookie
        let opts = Self.loginOptions(for: platform)
        self.options = opts
        let first = opts[0]
        _selectedOptionId = State(initialValue: first.id)
        _controller = State(initialValue: PlatformLoginWebController(platform: platform, initialOption: first))
        _hintMessage = State(initialValue: Self.defaultHint(for: platform))
    }

    static func defaultHint(for platform: PlatformCode) -> String {
        switch platform {
        case .tx:
            return "支持 QQ 账号直登或切换「微信扫码 / 桌面官网」；登录成功后点右上角「完成导入」"
        case .kg, .kw, .qs:
            return "已切换桌面版网页并尝试弹出登录窗；如未弹出可点底部「弹出登录」或右上角登录按钮"
        case .mg:
            return "请在下方咪咕官方登录页使用短信验证码或账密登录，完成后点「完成导入」"
        default:
            return "请在下方完成官方账号登录，登录成功后点击右上角「完成导入」"
        }
    }

    private static let genericClickLoginJS = """
    (function() {
      var selectors = [
        '._login', '.cmhead1_d5', '.top_login__link', '.mod_top_login a',
        '.login-btn', '.login_btn', '[data-testid*="login"]', '[class*="login"]'
      ];
      for (var i = 0; i < selectors.length; i++) {
        var nodes = document.querySelectorAll(selectors[i]);
        for (var j = 0; j < nodes.length; j++) {
          var el = nodes[j];
          var txt = (el.innerText || el.textContent || '').trim();
          if (txt.length > 0 && txt.length <= 10 && (txt.indexOf('登录') !== -1 || txt.indexOf('登陆') !== -1)) {
            el.click();
            return true;
          }
        }
      }
      var all = document.querySelectorAll('a, button, div, span');
      for (var k = 0; k < all.length; k++) {
        var t = (all[k].innerText || '').trim();
        if (t === '登录' || t === '立即登录' || t === '登录/注册' || t === '登录 / 注册') {
          all[k].click();
          return true;
        }
      }
      return false;
    })();
    """

    static func loginOptions(for platform: PlatformCode) -> [PlatformLoginOption] {
        switch platform {
        case .wy:
            return [
                PlatformLoginOption(
                    id: "wy-mobile",
                    title: "移动登录页",
                    url: URL(string: "https://music.163.com/m/login")!,
                    desktopMode: false,
                    autoTriggerLoginJS: nil
                ),
                PlatformLoginOption(
                    id: "wy-desktop",
                    title: "桌面官网",
                    url: URL(string: "https://music.163.com/")!,
                    desktopMode: true,
                    autoTriggerLoginJS: genericClickLoginJS
                )
            ]
        case .tx:
            return [
                PlatformLoginOption(
                    id: "tx-qq",
                    title: "QQ 登录",
                    url: URL(
                        string: "https://graph.qq.com/oauth2.0/authorize?response_type=code&client_id=100497308&redirect_uri=https%3A%2F%2Fy.qq.com%2Fportal%2Fwx_redirect.html%3Flogin_type%3D1%26surl%3Dhttps%253A%252F%252Fy.qq.com%252F&state=state&display=mobile"
                    )!,
                    desktopMode: false,
                    autoTriggerLoginJS: nil
                ),
                PlatformLoginOption(
                    id: "tx-wx",
                    title: "微信扫码",
                    url: URL(
                        string: "https://open.weixin.qq.com/connect/qrconnect?appid=wx48db31d50e334801&redirect_uri=https%3A%2F%2Fy.qq.com%2Fportal%2Fwx_redirect.html%3Flogin_type%3D2%26surl%3Dhttps%253A%252F%252Fy.qq.com%252F&response_type=code&scope=snsapi_login&state=STATE"
                    )!,
                    desktopMode: true,
                    autoTriggerLoginJS: nil
                ),
                PlatformLoginOption(
                    id: "tx-desktop",
                    title: "桌面官网",
                    url: URL(string: "https://y.qq.com/")!,
                    desktopMode: true,
                    autoTriggerLoginJS: genericClickLoginJS
                )
            ]
        case .kg:
            return [
                PlatformLoginOption(
                    id: "kg-desktop",
                    title: "酷狗桌面登录",
                    url: URL(string: "https://www.kugou.com/")!,
                    desktopMode: true,
                    autoTriggerLoginJS: """
                    (function() {
                      var btn = document.querySelector('._login') || document.querySelector('.cmhead1_d5');
                      if (btn) { btn.click(); return true; }
                      return false;
                    })();
                    """
                )
            ]
        case .kw:
            return [
                PlatformLoginOption(
                    id: "kw-desktop",
                    title: "酷我桌面登录",
                    url: URL(string: "https://www.kuwo.cn/")!,
                    desktopMode: true,
                    autoTriggerLoginJS: genericClickLoginJS
                )
            ]
        case .mg:
            return [
                PlatformLoginOption(
                    id: "mg-passport",
                    title: "咪咕登录页",
                    url: URL(
                        string: "https://passport.migu.cn/login?sourceid=220001&apptype=0&forceAuthn=false&isPassive=false&authType=MiguPassport&display=web&callbackURL=https%3A%2F%2Fmusic.migu.cn%2Fv3"
                    )!,
                    desktopMode: false,
                    autoTriggerLoginJS: nil
                ),
                PlatformLoginOption(
                    id: "mg-desktop",
                    title: "桌面官网",
                    url: URL(string: "https://music.migu.cn/v5/")!,
                    desktopMode: true,
                    autoTriggerLoginJS: genericClickLoginJS
                )
            ]
        case .qs:
            return [
                PlatformLoginOption(
                    id: "qs-web",
                    title: "汽水网页版",
                    url: URL(string: "https://www.qishui.com/")!,
                    desktopMode: true,
                    autoTriggerLoginJS: genericClickLoginJS
                ),
                PlatformLoginOption(
                    id: "qs-douyin",
                    title: "抖音网页登录",
                    url: URL(string: "https://www.douyin.com/")!,
                    desktopMode: true,
                    autoTriggerLoginJS: genericClickLoginJS
                )
            ]
        case .custom:
            return [
                PlatformLoginOption(
                    id: "default",
                    title: "网页登录",
                    url: URL(string: "https://music.163.com/m/login")!,
                    desktopMode: false,
                    autoTriggerLoginJS: nil
                )
            ]
        }
    }

    private var activeOption: PlatformLoginOption {
        options.first(where: { $0.id == selectedOptionId }) ?? options[0]
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: controller.detectedLoggedIn ? "checkmark.shield.fill" : (isWarningHint ? "exclamationmark.triangle.fill" : "lock.shield.fill"))
                        .font(.caption)
                        .foregroundStyle(
                            controller.detectedLoggedIn
                                ? AppTheme.accentMint
                                : (isWarningHint ? Color.orange : AppTheme.accentPrimary)
                        )
                    Text(
                        controller.detectedLoggedIn
                            ? "已检测到「\(platform.displayName)」登录态，点击右上角「完成导入」即可"
                            : (controller.statusNotice ?? hintMessage)
                    )
                    .font(.caption)
                    .foregroundStyle(controller.detectedLoggedIn ? AppTheme.textPrimary : AppTheme.textSecondary)
                    .lineLimit(2)
                    Spacer()
                    if controller.isLoading {
                        ProgressView().controlSize(.mini)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)

                if options.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(options) { option in
                                let selected = option.id == selectedOptionId
                                Button {
                                    selectedOptionId = option.id
                                    isWarningHint = false
                                    allowForceImportOnce = false
                                    hintMessage = Self.defaultHint(for: platform)
                                    controller.load(option: option)
                                } label: {
                                    Text(option.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(selected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(
                                            selected ? AppTheme.accentInk : AppTheme.surfaceSubtle,
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                    }
                    .background(AppTheme.surfaceSubtle.opacity(0.45))
                }

                PlatformLoginWebView(
                    initialURL: activeOption.url,
                    controller: controller
                )

                // Compact browser toolbar: back / forward / reload / desktop-mobile toggle / trigger login modal
                HStack(spacing: 16) {
                    Button { controller.goBack() } label: {
                        Image(systemName: "chevron.backward")
                            .font(.subheadline.weight(.semibold))
                    }
                    .disabled(!controller.canGoBack)

                    Button { controller.goForward() } label: {
                        Image(systemName: "chevron.forward")
                            .font(.subheadline.weight(.semibold))
                    }
                    .disabled(!controller.canGoForward)

                    Button { controller.reload() } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                    }

                    Spacer()

                    if activeOption.autoTriggerLoginJS != nil {
                        Button {
                            controller.triggerLoginModalNow()
                        } label: {
                            Label("弹出登录", systemImage: "person.badge.key")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(AppTheme.accentPrimary.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        controller.toggleDesktopMode()
                    } label: {
                        Label(
                            controller.isDesktopMode ? "桌面版" : "移动版",
                            systemImage: controller.isDesktopMode ? "desktopcomputer" : "iphone"
                        )
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(AppTheme.surfaceSubtle, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .foregroundStyle(AppTheme.textPrimary)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(.ultraThinMaterial)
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
        let domains = PlatformCookieVault.cookieDomains(for: platform)
        let targetPlatform = platform
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            let matched = cookies.filter { cookie in
                domains.contains { cookie.domain.lowercased().contains($0) }
            }
            let header = matched.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            let hasAuth = PlatformCookieVault.hasAuthenticatedCookie(in: header, for: targetPlatform)
            Task { @MainActor in
                isCapturing = false
                guard !header.isEmpty else {
                    isWarningHint = true
                    allowForceImportOnce = false
                    hintMessage = "暂未读取到任何平台 Cookie，请等待页面加载并完成登录"
                    return
                }
                if !hasAuth && !allowForceImportOnce {
                    isWarningHint = true
                    allowForceImportOnce = true
                    hintMessage = "尚未检测到标准登录凭证（可能仍未登录）。如页面已显示你的账号，请再点一次「完成导入」强制保存"
                    return
                }
                allowForceImportOnce = false
                onCapturedCookie(header)
                dismiss()
            }
        }
    }
}

private struct PlatformLoginWebView: UIViewRepresentable {
    let initialURL: URL
    let controller: PlatformLoginWebController

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.preferredContentMode = controller.isDesktopMode ? .desktop : .mobile
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = controller
        webView.uiDelegate = controller
        webView.allowsBackForwardNavigationGestures = true
        controller.webView = webView
        controller.applyUserAgent()
        webView.load(URLRequest(url: initialURL))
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
                                    let existsLocally = env.libraryStore.playlists.contains(where: { $0.name == sheet.title })
                                    Button(existsLocally ? "增量同步" : "导入") {
                                        Task { await importSinglePlaylist(sheet) }
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentInkForeground)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(existsLocally ? AppTheme.accentMint : AppTheme.accentInk, in: Capsule())
                                    .buttonStyle(.plain)
                                }
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .libraryWriteFeedback(env.libraryStore)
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
        if let existing = env.libraryStore.playlists.first(where: { $0.name == sheet.title }) {
            let existingTracks = existing.decodedTracks()
            let existingKeys = Set(existingTracks.map { "\($0.sourceId)::\($0.id)" })
            let existingNames = Set(existingTracks.map {
                "\(TrackNormalization.normalizeTitle($0.title))|\($0.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
            })
            let newTracks = allTracks.filter { t in
                let k = "\(t.sourceId)::\(t.id)"
                let n = "\(TrackNormalization.normalizeTitle(t.title))|\(t.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
                return !existingKeys.contains(k) && !existingNames.contains(n)
            }
            if !newTracks.isEmpty {
                guard env.libraryStore.addTracks(newTracks, toPlaylist: existing.playlistId) else { return }
            }
            importedIds.insert(sheet.id)
            onImported("增量同步「\(sheet.title)」：新增 \(newTracks.count) 首（跳过 \(allTracks.count - newTracks.count) 首已存在）")
        } else {
            guard env.libraryStore.importPlaylist(name: sheet.title, tracks: allTracks) != nil else { return }
            importedIds.insert(sheet.id)
            onImported("已导入「\(sheet.title)」（共 \(allTracks.count) 首）")
        }
    }
}

// MARK: - NetEase Account Exclusive Feeds (Daily Recommend / Personal FM / Cloud Drive)

private enum NeteaseAccountFeedKind: String, CaseIterable, Identifiable {
    case dailyRecommend
    case personalFM
    case cloudDrive
    case qqDailyRecommend

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .dailyRecommend: return "官方日推"
        case .personalFM: return "私人 FM"
        case .cloudDrive: return "音乐云盘"
        case .qqDailyRecommend: return "QQ 官方日推"
        }
    }

    var systemImage: String {
        switch self {
        case .dailyRecommend, .qqDailyRecommend: return "sparkles"
        case .personalFM: return "dot.radiowaves.left.and.right"
        case .cloudDrive: return "icloud.and.arrow.down"
        }
    }
}

private struct NeteasePersonalFeedSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let kind: NeteaseAccountFeedKind

    @State private var tracks: [Track] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let accountService = OfficialAccountService()

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: tracks.first?.artworkURL, artworkOpacity: 0.16)

                if isLoading && tracks.isEmpty {
                    ProgressView("正在拉取网易云「\(kind.shortTitle)」...")
                } else if tracks.isEmpty {
                    ContentUnavailableView(
                        "暂无内容",
                        systemImage: kind.systemImage,
                        description: Text(errorMessage ?? "请确认网易云账号登录态未过期后重试。")
                    )
                } else {
                    List {
                        Section {
                            Button {
                                env.playerService.play(tracks: tracks, startIndex: 0)
                                dismiss()
                            } label: {
                                Label("播放全部（\(tracks.count) 首）", systemImage: "play.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.accentPrimary)
                            .listRowBackground(Color.clear)
                        }

                        Section {
                            ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
                                Button {
                                    env.playerService.play(tracks: tracks, startIndex: idx)
                                    dismiss()
                                } label: {
                                    TrackRowContent(
                                        track: track,
                                        isPlaying: env.playerService.currentTrack?.id == track.id,
                                        isDownloaded: env.downloadManager.isDownloaded(track)
                                    )
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("网易云 · \(kind.shortTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await loadTracks()
            }
        }
    }

    private func loadTracks() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            switch kind {
            case .dailyRecommend:
                tracks = try await accountService.fetchNeteaseDailyRecommend()
            case .personalFM:
                tracks = try await accountService.fetchNeteasePersonalFM()
            case .cloudDrive:
                tracks = try await accountService.fetchNeteaseCloudDrive()
            case .qqDailyRecommend:
                tracks = try await accountService.fetchQQDailyRecommend()
            }
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }
}
