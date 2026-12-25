import AVFoundation
import MusicCore
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PluginStudioSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var initialPluginId: String?

    private enum StudioTab: String, CaseIterable, Identifiable {
        case editor = "代码与校验"
        case debugger = "单步调试"
        case inspector = "网络抓包"
        var id: String { rawValue }
    }

    @State private var selectedTab: StudioTab = .editor
    @State private var scriptCode: String = PluginStarterTemplates.musicFree.code
    @State private var activeSourceLabel: String = PluginStarterTemplates.musicFree.title
    @State private var activeEditingPluginId: String?
    @State private var activeSourceURL: URL?

    // Tab 1: Validation, Hot Install, Export
    @State private var validationReport: PluginValidationReport?
    @State private var isInstalling = false
    @State private var showExporter = false
    @State private var exportDocument = JSPluginScriptDocument(text: "")
    @State private var exportFilename = "custom-plugin.js"
    @State private var bannerMessage: String?
    @State private var bannerIsError = false

    // Tab 2: Step Debugger
    @State private var searchQuery: String = "周杰伦"
    @State private var searchPage: Int = 1
    @State private var isRunningSearch = false
    @State private var searchResult: PluginStepTestResult<[Track]>?
    @State private var selectedTrack: Track?

    @State private var showManualTrackCard = false
    @State private var manualTrackId: String = "0039MnYb0qxYhV"
    @State private var manualTrackTitle: String = "晴天"
    @State private var manualTrackArtist: String = "周杰伦"
    @State private var manualTrackPlatform: PlatformCode = .tx

    @State private var selectedQuality: AudioQuality = .q320k
    @State private var isRunningMedia = false
    @State private var mediaResult: PluginStepTestResult<ResolvedMediaSource>?

    @State private var isRunningLyric = false
    @State private var lyricResult: PluginStepTestResult<LyricPayload>?
    @State private var consoleLogs: [PluginLogEntry] = []

    @State private var previewPlayer = StudioAudioPreviewPlayer()

    // Tab 3: HTTP Inspector (shared across all step runs)
    @State private var inspectingClient = InspectingHTTPBridgeClient()
    @State private var httpTraces: [PluginHTTPTraceEntry] = []
    @State private var expandedTraceIds: Set<UUID> = []

    private var detectedProtocol: PluginProtocolKind? {
        try? PluginFormatDetector.detect(code: scriptCode)
    }

    private var lineCount: Int {
        max(1, scriptCode.components(separatedBy: .newlines).count)
    }

    private var selectableQualities: [AudioQuality] {
        [.q128k, .q320k, .flac, .flac24bit, .hires, .master]
    }

    private var selectablePlatforms: [PlatformCode] {
        [.tx, .wy, .kg, .kw, .mg, .qs]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                VStack(spacing: 10) {
                    tabBarHeader

                    if let bannerMessage {
                        feedbackBanner(message: bannerMessage, isError: bannerIsError)
                            .padding(.horizontal, 16)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    Group {
                        switch selectedTab {
                        case .editor:
                            editorAndValidatorTab
                        case .debugger:
                            stepDebuggerTab
                        case .inspector:
                            httpInspectorTab
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Plugin Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    sourceLoaderMenu
                }
            }
            .fileExporter(
                isPresented: $showExporter,
                document: exportDocument,
                contentType: .javaScript,
                defaultFilename: exportFilename
            ) { result in
                switch result {
                case .success:
                    showBanner("已导出 \(exportFilename)", isError: false)
                case .failure(let error):
                    showBanner("导出失败：\(error.localizedDescription)", isError: true)
                }
            }
            .onAppear {
                if let initialPluginId,
                   let record = env.pluginManager.installedPlugins.first(where: { $0.pluginId == initialPluginId }) {
                    loadInstalledPlugin(record)
                }
            }
            .onDisappear {
                previewPlayer.stop()
            }
        }
    }

    // MARK: - Top Tab Bar & Source Loader

    private var tabBarHeader: some View {
        HStack(spacing: 8) {
            ForEach(StudioTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(tab.rawValue)
                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                        if tab == .inspector && !httpTraces.isEmpty {
                            Text("\(httpTraces.count)")
                                .font(.caption2.monospacedDigit().bold())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    isSelected ? Color.white.opacity(0.24) : AppTheme.accentPrimary.opacity(0.16),
                                    in: Capsule()
                                )
                        }
                    }
                    .foregroundStyle(isSelected ? AppTheme.accentInkForeground : AppTheme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        isSelected ? AppTheme.accentInk : AppTheme.surfacePill,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private var sourceLoaderMenu: some View {
        Menu {
            Section("入门模板") {
                ForEach(PluginStarterTemplates.all) { template in
                    Button {
                        loadStarterTemplate(template)
                    } label: {
                        Label("\(template.title) (\(template.protocolKind.displayBadge))", systemImage: "doc.badge.plus")
                    }
                }
            }

            if !env.pluginManager.installedPlugins.isEmpty {
                Section("已安装插件脚本") {
                    ForEach(env.pluginManager.installedPlugins, id: \.pluginId) { plugin in
                        Button {
                            loadInstalledPlugin(plugin)
                        } label: {
                            Label(
                                "\(plugin.name) · \(plugin.protocolKind.displayBadge) v\(plugin.version)",
                                systemImage: "puzzlepiece.extension"
                            )
                        }
                    }
                }
            }
        } label: {
            Label("载入脚本", systemImage: "folder.badge.gearshape")
                .font(.subheadline.weight(.medium))
        }
    }

    // MARK: - Tab 1: Editor & Validator

    private var editorAndValidatorTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Status & Metadata bar
                studioCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.left.forwardslash.chevron.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.accentPrimary)
                            Text(activeSourceLabel)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            protocolBadge(for: detectedProtocol)
                        }

                        HStack(spacing: 12) {
                            Label("\(lineCount) 行", systemImage: "list.number")
                            Label("\(scriptCode.count) 字符", systemImage: "character.cursor.ibeam")
                            Spacer()
                            Button {
                                UIPasteboard.general.string = scriptCode
                                showBanner("已复制脚本到剪贴板", isError: false)
                            } label: {
                                Label("复制", systemImage: "doc.on.doc")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            Button {
                                exportDocument = JSPluginScriptDocument(text: scriptCode)
                                exportFilename = suggestedExportFilename()
                                showExporter = true
                            } label: {
                                Label("导出 .js", systemImage: "square.and.arrow.up")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                    }
                }

                // Monospace Code Editor
                studioCard(padding: 0) {
                    TextEditor(text: $scriptCode)
                        .font(.system(size: 13, weight: .regular, design: .monospaced))
                        .foregroundStyle(AppTheme.textPrimary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 280, maxHeight: 380)
                        .padding(10)
                        .onChange(of: scriptCode) { _, _ in
                            validationReport = nil
                        }
                }

                // Primary Actions: Validate + Hot Install
                HStack(spacing: 10) {
                    Button {
                        runValidation()
                    } label: {
                        Label("校验协议", systemImage: "checkmark.shield")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(AppTheme.surfaceRowActive, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(AppTheme.accentPrimary.opacity(0.35), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task { await hotInstallScript() }
                    } label: {
                        HStack(spacing: 6) {
                            if isInstalling {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            } else {
                                Image(systemName: "bolt.fill")
                            }
                            Text(isInstalling ? "安装中..." : "热安装到音源库")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(AppTheme.primaryGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isInstalling || scriptCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                // Validation Diagnostics Card
                if let report = validationReport {
                    validationReportCard(report)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
    }

    private func validationReportCard(_ report: PluginValidationReport) -> some View {
        studioCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: report.isInstallable ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(report.isInstallable ? .green : .red)
                        .font(.title3)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(report.isInstallable ? "协议校验通过，可热安装" : "协议校验未通过")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        HStack(spacing: 6) {
                            if let name = report.pluginName {
                                Text(name)
                            }
                            if let version = report.version {
                                Text("v\(version)")
                            }
                            if !report.declaredCapabilities.isEmpty {
                                Text("· \(report.declaredCapabilities.joined(separator: ", "))")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(2)
                    }

                    Spacer(minLength: 4)

                    GlassBadge(
                        text: "\(report.errorCount) 错 / \(report.warningCount) 警",
                        tint: report.errorCount > 0 ? .red : (report.warningCount > 0 ? .orange : .green)
                    )
                }

                if report.diagnostics.isEmpty {
                    Text("语法、元数据和必需导出均正常，未发现安全隐患。")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else {
                    Divider()
                    ForEach(report.diagnostics) { diag in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: severityIcon(diag.severity))
                                .foregroundStyle(severityColor(diag.severity))
                                .font(.caption)
                                .padding(.top, 2)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(diag.code)
                                        .font(.caption2.monospaced().bold())
                                        .foregroundStyle(severityColor(diag.severity))
                                    if let line = diag.line {
                                        Text("L\(line)")
                                            .font(.caption2.monospacedDigit().bold())
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(AppTheme.surfaceSubtle, in: Capsule())
                                    }
                                }
                                Text(diag.message)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: Step Debugger

    private var stepDebuggerTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Step 1: Search
                studioCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("步骤 1 · 搜索调试 (search)", systemImage: "magnifyingglass")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            protocolBadge(for: detectedProtocol)
                        }

                        HStack(spacing: 8) {
                            TextField("输入搜索关键词", text: $searchQuery)
                                .textFieldStyle(.roundedBorder)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()

                            Stepper("P\(searchPage)", value: $searchPage, in: 1...20)
                                .labelsHidden()
                                .fixedSize()

                            Text("P\(searchPage)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(AppTheme.textSecondary)
                        }

                        HStack(spacing: 10) {
                            Button {
                                Task { await runSearchStep() }
                            } label: {
                                HStack(spacing: 6) {
                                    if isRunningSearch {
                                        ProgressView().controlSize(.small).tint(.white)
                                    } else {
                                        Image(systemName: "play.fill")
                                    }
                                    Text(isRunningSearch ? "搜索中..." : "测试 search")
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(AppTheme.primaryGradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(isRunningSearch || searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Button {
                                withAnimation { showManualTrackCard.toggle() }
                            } label: {
                                Label("手动曲目", systemImage: "slider.horizontal.3")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 9)
                                    .background(AppTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }

                        if let searchResult {
                            stepMetricsRow(
                                latencyMs: searchResult.latencyMs,
                                traceCount: searchResult.httpTraces.count,
                                errorMessage: searchResult.errorMessage,
                                successLabel: searchResult.value.map { "返回 \($0.count) 首曲目（点击任一曲目进入步骤 2）" }
                            )
                        }

                        if let tracks = searchResult?.value, !tracks.isEmpty {
                            Divider()
                            VStack(spacing: 6) {
                                ForEach(tracks.prefix(15)) { track in
                                    let isSelected = selectedTrack?.id == track.id
                                    Button {
                                        selectedTrack = track
                                        mediaResult = nil
                                        lyricResult = nil
                                    } label: {
                                        HStack(spacing: 8) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(track.title)
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(AppTheme.textPrimary)
                                                    .lineLimit(1)
                                                Text("\(track.artist) · ID: \(track.resolverSongId)")
                                                    .font(.caption2.monospaced())
                                                    .foregroundStyle(AppTheme.textSecondary)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            if isSelected {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .foregroundStyle(AppTheme.accentPrimary)
                                            } else {
                                                Image(systemName: "chevron.right")
                                                    .font(.caption2)
                                                    .foregroundStyle(AppTheme.textTertiary)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .background(
                                            isSelected ? AppTheme.accentPrimary.opacity(0.14) : AppTheme.surfaceSubtle.opacity(0.6),
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                // Optional Manual Track Builder (essential for LX / QT resolver-only plugins)
                if showManualTrackCard || detectedProtocol == .lxMusic || detectedProtocol == .qtPlugin {
                    studioCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("自定义测试曲目（LX / QT 音源直连测试）", systemImage: "music.note.list")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textSecondary)

                            HStack(spacing: 8) {
                                TextField("Song ID / songmid / hash", text: $manualTrackId)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption.monospaced())
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()

                                Picker("平台", selection: $manualTrackPlatform) {
                                    ForEach(selectablePlatforms) { plat in
                                        Text("\(plat.code.uppercased()) · \(plat.displayName)").tag(plat)
                                    }
                                }
                                .pickerStyle(.menu)
                            }

                            HStack(spacing: 8) {
                                TextField("歌名", text: $manualTrackTitle)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)
                                TextField("歌手", text: $manualTrackArtist)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)
                                Button("选中曲目") {
                                    selectedTrack = Track(
                                        id: manualTrackId.trimmingCharacters(in: .whitespacesAndNewlines),
                                        sourceId: "studio.manual",
                                        sourceKind: .plugin,
                                        platformCode: manualTrackPlatform,
                                        title: manualTrackTitle.isEmpty ? "测试曲目" : manualTrackTitle,
                                        artist: manualTrackArtist.isEmpty ? "未知歌手" : manualTrackArtist,
                                        rawPayload: [
                                            "id": .string(manualTrackId),
                                            "songmid": .string(manualTrackId),
                                            "hash": .string(manualTrackId)
                                        ]
                                    )
                                    mediaResult = nil
                                    lyricResult = nil
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        }
                    }
                }

                // Step 2: Media Source & Lyric Debugger
                studioCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("步骤 2 · 音频直链与歌词调试", systemImage: "waveform.path.ecg")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)

                        if let track = selectedTrack {
                            HStack(spacing: 8) {
                                Image(systemName: "music.note")
                                    .foregroundStyle(AppTheme.accentPrimary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Text("\(track.artist) · ID: \(track.resolverSongId)")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if let plat = track.platformCode {
                                    GlassBadge(text: plat.code.uppercased(), tint: AppTheme.accentSecondary)
                                }
                            }
                            .padding(10)
                            .background(AppTheme.surfaceSubtle.opacity(0.7), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            // Quality Picker
                            HStack {
                                Text("测试音质")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.textSecondary)
                                Spacer()
                                Picker("音质", selection: $selectedQuality) {
                                    ForEach(selectableQualities, id: \.self) { q in
                                        Text(q.displayName).tag(q)
                                    }
                                }
                                .pickerStyle(.menu)
                            }

                            HStack(spacing: 10) {
                                Button {
                                    Task { await runResolveMediaStep(track: track) }
                                } label: {
                                    HStack(spacing: 6) {
                                        if isRunningMedia {
                                            ProgressView().controlSize(.small).tint(.white)
                                        } else {
                                            Image(systemName: "link")
                                        }
                                        Text(isRunningMedia ? "解析中..." : "测试 getMediaSource")
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(AppTheme.primaryGradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .disabled(isRunningMedia)

                                Button {
                                    Task { await runLyricStep(track: track) }
                                } label: {
                                    HStack(spacing: 6) {
                                        if isRunningLyric {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Image(systemName: "text.quote")
                                        }
                                        Text(isRunningLyric ? "获取中..." : "测试 getLyric")
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(AppTheme.surfaceRowActive, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(AppTheme.accentPrimary.opacity(0.3), lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(isRunningLyric)
                            }

                            // Resolved Media Result
                            if let mediaResult {
                                Divider()
                                stepMetricsRow(
                                    latencyMs: mediaResult.latencyMs,
                                    traceCount: mediaResult.httpTraces.count,
                                    errorMessage: mediaResult.errorMessage,
                                    successLabel: mediaResult.value.map { "解析成功 · \($0.quality.displayName)" }
                                )

                                if let resolved = mediaResult.value {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(resolved.url.absoluteString)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .textSelection(.enabled)
                                            .padding(8)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(AppTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                                        if !resolved.headers.isEmpty {
                                            let redacted = LogRedactor.redactHeaders(resolved.headers)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text("返回请求头 (已脱敏)")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(AppTheme.textSecondary)
                                                ForEach(redacted.keys.sorted(), id: \.self) { key in
                                                    Text("\(key): \(redacted[key] ?? "")")
                                                        .font(.caption2.monospaced())
                                                        .foregroundStyle(AppTheme.textSecondary)
                                                        .textSelection(.enabled)
                                                }
                                            }
                                        }

                                        HStack(spacing: 8) {
                                            Button {
                                                togglePreviewPlayback(for: resolved)
                                            } label: {
                                                Label(
                                                    previewPlayer.isPlaying(url: resolved.url) ? "停止试播" : "一键试播",
                                                    systemImage: previewPlayer.isPlaying(url: resolved.url) ? "stop.circle.fill" : "play.circle.fill"
                                                )
                                                .font(.caption.weight(.semibold))
                                            }
                                            .buttonStyle(.borderedProminent)
                                            .tint(previewPlayer.isPlaying(url: resolved.url) ? .red : AppTheme.accentPrimary)
                                            .controlSize(.small)

                                            Button {
                                                UIPasteboard.general.string = resolved.url.absoluteString
                                                showBanner("已复制音频直链 URL", isError: false)
                                            } label: {
                                                Label("复制直链", systemImage: "doc.on.doc")
                                                    .font(.caption.weight(.medium))
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)

                                            if let status = previewPlayer.statusText {
                                                Text(status)
                                                    .font(.caption2)
                                                    .foregroundStyle(AppTheme.textSecondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                    }
                                }
                            }

                            // Lyric Result
                            if let lyricResult {
                                Divider()
                                stepMetricsRow(
                                    latencyMs: lyricResult.latencyMs,
                                    traceCount: lyricResult.httpTraces.count,
                                    errorMessage: lyricResult.errorMessage,
                                    successLabel: lyricResult.value.map { payload in
                                        payload.translation?.isEmpty == false ? "已获取原词 + 翻译歌词" : "已获取歌词"
                                    }
                                )

                                if let payload = lyricResult.value {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("原始歌词 (rawLyric)")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(AppTheme.textSecondary)
                                        ScrollView {
                                            Text(payload.rawLyric)
                                                .font(.caption2.monospaced())
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .textSelection(.enabled)
                                        }
                                        .frame(maxHeight: 140)
                                        .padding(8)
                                        .background(AppTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                                        if let trans = payload.translation, !trans.isEmpty {
                                            Text("翻译歌词 (translation)")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(AppTheme.textSecondary)
                                            ScrollView {
                                                Text(trans)
                                                    .font(.caption2.monospaced())
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                                    .textSelection(.enabled)
                                            }
                                            .frame(maxHeight: 110)
                                            .padding(8)
                                            .background(AppTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        }
                                    }
                                }
                            }
                        } else {
                            Text("请先运行「测试 search」并点击一条曲目，或使用上方「手动曲目」选中待测歌曲。")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                }

                // Runtime Console Logs
                if !consoleLogs.isEmpty {
                    studioCard {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label("JS 控制台输出 (\(consoleLogs.count))", systemImage: "terminal")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textSecondary)
                                Spacer()
                                Button("清空") { consoleLogs.removeAll() }
                                    .font(.caption2)
                            }
                            ForEach(consoleLogs.suffix(20)) { entry in
                                Text("[\(entry.level.uppercased())] \(entry.message)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(entry.level == "error" ? .red : AppTheme.textPrimary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
    }

    // MARK: - Tab 3: HTTP Inspector

    private var httpInspectorTab: some View {
        VStack(spacing: 10) {
            HStack {
                let errorCount = httpTraces.filter { $0.errorDescription != nil || ($0.statusCode ?? 500) >= 400 }.count
                Text("共捕获 \(httpTraces.count) 条请求 · 异常 \(errorCount) 条")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                Button(role: .destructive) {
                    inspectingClient.clearTraces()
                    httpTraces.removeAll()
                    expandedTraceIds.removeAll()
                } label: {
                    Label("清空抓包", systemImage: "trash")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(httpTraces.isEmpty)
            }
            .padding(.horizontal, 16)

            if httpTraces.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "network.badge.shield.half.filled")
                        .font(.system(size: 40))
                        .foregroundStyle(AppTheme.textTertiary)
                    Text("尚未捕获网络请求")
                        .font(.headline)
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("在「单步调试」中执行 search / getMediaSource / getLyric 后，所有经由沙箱发出的 HTTP 请求将按时间顺序实时展示于此，敏感鉴权头会自动脱敏。")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(Array(httpTraces.enumerated()), id: \.element.id) { index, entry in
                            httpTraceRow(index: index + 1, entry: entry)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 28)
                }
            }
        }
    }

    private func httpTraceRow(index: Int, entry: PluginHTTPTraceEntry) -> some View {
        let isExpanded = expandedTraceIds.contains(entry.id)
        return studioCard {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        if isExpanded {
                            expandedTraceIds.remove(entry.id)
                        } else {
                            expandedTraceIds.insert(entry.id)
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text("#\(index)")
                            .font(.caption2.monospacedDigit().bold())
                            .foregroundStyle(AppTheme.textTertiary)

                        Text(entry.method)
                            .font(.caption2.monospaced().bold())
                            .foregroundStyle(methodColor(entry.method))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(methodColor(entry.method).opacity(0.14), in: Capsule())

                        statusBadge(statusCode: entry.statusCode, hasError: entry.errorDescription != nil)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.hostAndPath)
                                .font(.caption.monospaced())
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            Text(entry.timestamp.formatted(date: .omitted, time: .standard))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AppTheme.textTertiary)
                        }

                        Spacer(minLength: 4)

                        Text("\(entry.latencyMs) ms")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(AppTheme.textSecondary)

                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                }
                .buttonStyle(.plain)

                if isExpanded {
                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        traceSectionTitle("请求 URL (已脱敏)")
                        Text(entry.urlString)
                            .font(.caption2.monospaced())
                            .foregroundStyle(AppTheme.textPrimary)
                            .textSelection(.enabled)

                        if !entry.requestHeaders.isEmpty {
                            traceSectionTitle("请求头 (Authorization / Cookie / X-API-Key 已脱敏)")
                            headersBlock(entry.requestHeaders)
                        }

                        if !entry.responseHeaders.isEmpty {
                            traceSectionTitle("响应头")
                            headersBlock(entry.responseHeaders)
                        }

                        if let err = entry.errorDescription {
                            traceSectionTitle("错误信息")
                            Text(err)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.red)
                                .textSelection(.enabled)
                        }

                        if !entry.responseBodyPreview.isEmpty {
                            traceSectionTitle("响应体预览 (\(entry.responseByteCount) B)")
                            ScrollView {
                                Text(prettyFormattedBody(entry.responseBodyPreview))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .frame(maxHeight: 200)
                            .padding(8)
                            .background(AppTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }

                        HStack(spacing: 8) {
                            Button {
                                UIPasteboard.general.string = entry.curlCommand
                                showBanner("已复制脱敏 cURL 命令", isError: false)
                            } label: {
                                Label("复制 cURL", systemImage: "terminal")
                                    .font(.caption2.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            if !entry.responseBodyPreview.isEmpty {
                                Button {
                                    UIPasteboard.general.string = entry.responseBodyPreview
                                    showBanner("已复制响应体预览", isError: false)
                                } label: {
                                    Label("复制响应体", systemImage: "doc.on.doc")
                                        .font(.caption2.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func loadStarterTemplate(_ template: PluginStarterTemplate) {
        scriptCode = template.code
        activeSourceLabel = template.title
        activeEditingPluginId = nil
        activeSourceURL = nil
        validationReport = nil
        showBanner("已加载模板：\(template.title)", isError: false)
    }

    private func loadInstalledPlugin(_ record: InstalledPluginRecord) {
        let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let fileURL = supportDir
            .appendingPathComponent("Plugins", isDirectory: true)
            .appendingPathComponent("\(record.pluginId).js")

        do {
            let content = try String(contentsOf: fileURL, encoding: .utf8)
            scriptCode = content
            activeSourceLabel = "\(record.name) v\(record.version)"
            activeEditingPluginId = record.pluginId
            activeSourceURL = record.sourceURLString.flatMap(URL.init(string:))
            validationReport = nil
            showBanner("已载入插件源码：\(record.name)", isError: false)
        } catch {
            showBanner("无法读取插件脚本文件：\(error.localizedDescription)", isError: true)
        }
    }

    private func runValidation() {
        let report = PluginProtocolValidator.validate(script: scriptCode)
        withAnimation {
            validationReport = report
        }
        if report.isInstallable {
            showBanner("校验通过（\(report.detectedFormat?.displayBadge ?? "未知")）", isError: false)
        } else {
            showBanner("发现 \(report.errorCount) 项阻塞错误，请先修复", isError: true)
        }
    }

    private func hotInstallScript() async {
        let report = PluginProtocolValidator.validate(script: scriptCode)
        validationReport = report
        guard report.isInstallable else {
            showBanner("协议校验未通过，无法安装（\(report.errorCount) 项错误）", isError: true)
            return
        }

        isInstalling = true
        defer { isInstalling = false }
        do {
            let installed = try await env.pluginManager.importPlugin(
                code: scriptCode,
                sourceURL: activeSourceURL
            )
            activeEditingPluginId = installed.pluginId
            activeSourceLabel = "\(installed.name) v\(installed.version)"
            showBanner("已热安装到音源库：\(installed.name) (\(installed.protocolKind.displayBadge) v\(installed.version))", isError: false)
        } catch {
            showBanner("热安装失败：\(LogRedactor.redact(error.localizedDescription))", isError: true)
        }
    }

    private func activeUserVariables() -> [String: String] {
        guard let pluginId = activeEditingPluginId else { return [:] }
        return env.pluginManager.userVariables(forPluginId: pluginId)
    }

    private func runSearchStep() async {
        isRunningSearch = true
        defer { isRunningSearch = false }

        let result = await PluginStudioRunner.testSearch(
            script: scriptCode,
            query: searchQuery.trimmingCharacters(in: .whitespacesAndNewlines),
            page: searchPage,
            userVariables: activeUserVariables(),
            httpClient: inspectingClient
        )
        searchResult = result
        httpTraces = inspectingClient.snapshotTraces()
        if !result.logs.isEmpty {
            consoleLogs = result.logs
        }
        if let first = result.value?.first, selectedTrack == nil {
            selectedTrack = first
        }
    }

    private func runResolveMediaStep(track: Track) async {
        isRunningMedia = true
        defer { isRunningMedia = false }

        let result = await PluginStudioRunner.testResolveMedia(
            script: scriptCode,
            track: track,
            quality: selectedQuality,
            userVariables: activeUserVariables(),
            httpClient: inspectingClient
        )
        mediaResult = result
        httpTraces = inspectingClient.snapshotTraces()
        if !result.logs.isEmpty {
            consoleLogs = result.logs
        }
    }

    private func runLyricStep(track: Track) async {
        isRunningLyric = true
        defer { isRunningLyric = false }

        let result = await PluginStudioRunner.testLyric(
            script: scriptCode,
            track: track,
            userVariables: activeUserVariables(),
            httpClient: inspectingClient
        )
        lyricResult = result
        httpTraces = inspectingClient.snapshotTraces()
        if !result.logs.isEmpty {
            consoleLogs = result.logs
        }
    }

    private func togglePreviewPlayback(for source: ResolvedMediaSource) {
        if previewPlayer.isPlaying(url: source.url) {
            previewPlayer.stop()
        } else {
            env.playerService.pause()
            previewPlayer.play(url: source.url, headers: source.headers)
        }
    }

    private func suggestedExportFilename() -> String {
        let base = (validationReport?.pluginName ?? activeSourceLabel)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: " ", with: "_")
        let safe = base.isEmpty ? "plugin-draft" : base
        return safe.hasSuffix(".js") ? safe : "\(safe).js"
    }

    private func showBanner(_ message: String, isError: Bool) {
        withAnimation {
            bannerMessage = message
            bannerIsError = isError
        }
    }

    // MARK: - Small UI Helpers

    private func studioCard<Content: View>(padding: CGFloat = 14, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(AppTheme.borderHairline, lineWidth: 1)
            )
    }

    private func feedbackBanner(message: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .red : .green)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button {
                withAnimation { bannerMessage = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.bold())
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            (isError ? Color.red : Color.green).opacity(0.12),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }

    private func protocolBadge(for kind: PluginProtocolKind?) -> some View {
        let label = kind?.displayBadge ?? "未识别"
        let tint: Color = switch kind {
        case .musicFree: AppTheme.accentPrimary
        case .lxMusic: AppTheme.accentMint
        case .qtPlugin: AppTheme.accentLavender
        case .cr3: .orange
        case nil: .secondary
        }
        return GlassBadge(text: label, tint: tint)
    }

    private func stepMetricsRow(
        latencyMs: Int,
        traceCount: Int,
        errorMessage: String?,
        successLabel: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                GlassBadge(text: "\(latencyMs) ms", tint: AppTheme.accentSecondary)
                if traceCount > 0 {
                    Button {
                        withAnimation { selectedTab = .inspector }
                    } label: {
                        GlassBadge(text: "HTTP \(traceCount) 条 →", tint: AppTheme.accentMint)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            } else if let successLabel {
                Text(successLabel)
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
    }

    private func severityIcon(_ severity: PluginValidationSeverity) -> String {
        switch severity {
        case .error: return "xmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }

    private func severityColor(_ severity: PluginValidationSeverity) -> Color {
        switch severity {
        case .error: return .red
        case .warning: return .orange
        case .info: return AppTheme.accentSecondary
        }
    }

    private func methodColor(_ method: String) -> Color {
        switch method.uppercased() {
        case "GET": return .blue
        case "POST": return .green
        case "PUT", "PATCH": return .orange
        case "DELETE": return .red
        default: return AppTheme.accentPrimary
        }
    }

    private func statusBadge(statusCode: Int?, hasError: Bool) -> some View {
        let text: String
        let color: Color
        if let code = statusCode {
            text = "\(code)"
            switch code {
            case 200..<300: color = .green
            case 300..<400: color = .blue
            case 400..<500: color = .orange
            default: color = .red
            }
        } else {
            text = hasError ? "ERR" : "—"
            color = .red
        }
        return Text(text)
            .font(.caption2.monospacedDigit().bold())
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func traceSectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(AppTheme.textSecondary)
    }

    private func headersBlock(_ headers: [String: String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(headers.keys.sorted(), id: \.self) { key in
                Text("\(key): \(headers[key] ?? "")")
                    .font(.caption2.monospaced())
                    .foregroundStyle(AppTheme.textPrimary)
                    .textSelection(.enabled)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func prettyFormattedBody(_ raw: String) -> String {
        guard let data = raw.data(using: .utf8),
              let jsonObj = try? JSONSerialization.jsonObject(with: data),
              let prettyData = try? JSONSerialization.data(withJSONObject: jsonObj, options: [.prettyPrinted, .sortedKeys]),
              let prettyString = String(data: prettyData, encoding: .utf8) else {
            return raw
        }
        return prettyString
    }
}

// MARK: - Supporting Document & Lightweight Preview Player

private struct JSPluginScriptDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.javaScript, .plainText] }

    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents,
           let str = String(data: data, encoding: .utf8) {
            self.text = str
        } else {
            self.text = ""
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

@Observable
@MainActor
private final class StudioAudioPreviewPlayer {
    private var player: AVPlayer?
    private(set) var activeURL: URL?
    private(set) var statusText: String?

    func isPlaying(url: URL) -> Bool {
        activeURL == url && player != nil
    }

    func play(url: URL, headers: [String: String]) {
        stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            // Continue even if session is already active on Simulator
        }

        let options: [String: Any]? = headers.isEmpty
            ? nil
            : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        let avPlayer = AVPlayer(playerItem: item)
        self.player = avPlayer
        self.activeURL = url
        self.statusText = "正在试播..."
        avPlayer.play()
    }

    func stop() {
        player?.pause()
        player = nil
        activeURL = nil
        statusText = nil
    }
}
