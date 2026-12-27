import MusicCore
import SwiftUI

struct QuickCommandPaletteSheet: View {
    @Environment(\.dismiss) private var dismiss

    var store: AppExperienceModesStore = .shared
    let onSelect: (QuickCommandID) -> Void

    @State private var query: String = ""
    @FocusState private var isSearchFocused: Bool

    private var matchedCommands: [QuickCommandItem] {
        QuickCommandCatalog.search(query)
    }

    private var recentItems: [QuickCommandItem] {
        store.recentCommandIDs.compactMap { QuickCommandCatalog.item(for: $0) }
    }

    private var groupedCategories: [(category: String, items: [QuickCommandItem])] {
        let grouped = Dictionary(grouping: matchedCommands, by: \.category)
        var ordered: [(String, [QuickCommandItem])] = []
        var used = Set<String>()
        for category in QuickCommandCatalog.categoryOrder {
            if let items = grouped[category], !items.isEmpty {
                ordered.append((category, items))
                used.insert(category)
            }
        }
        for (category, items) in grouped where !used.contains(category) && !items.isEmpty {
            ordered.append((category, items))
        }
        return ordered
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                VStack(spacing: 12) {
                    searchBar
                    offlineModeBanner

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !recentItems.isEmpty {
                                recentSection
                            }

                            if groupedCategories.isEmpty {
                                emptyStateCard
                            } else {
                                ForEach(groupedCategories, id: \.category) { section in
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(section.category)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(AppTheme.textSecondary)
                                            .padding(.horizontal, 6)

                                        VStack(spacing: 0) {
                                            ForEach(Array(section.items.enumerated()), id: \.element.id) { idx, item in
                                                commandRow(item)
                                                if idx < section.items.count - 1 {
                                                    Divider()
                                                        .opacity(0.28)
                                                        .padding(.leading, 56)
                                                }
                                            }
                                        }
                                        .glassCard(cornerRadius: 18, fillOpacity: 0.62)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 28)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
                .padding(.top, 8)
            }
            .navigationTitle("快捷指令面板")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                isSearchFocused = true
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.semibold))
                .foregroundStyle(AppTheme.accentPrimary)

            TextField("搜索设置与功能（如 PEQ / SMB / LUFS / 离线 / 歌词）", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isSearchFocused)
                .submitLabel(.search)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AppTheme.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glassCard(cornerRadius: 16, fillOpacity: 0.72)
        .padding(.horizontal, 16)
    }

    private var offlineModeBanner: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        store.pureOfflineModeEnabled
                            ? AppTheme.accentMint.opacity(0.22)
                            : AppTheme.accentPrimary.opacity(0.16)
                    )
                    .frame(width: 36, height: 36)
                Image(systemName: store.pureOfflineModeEnabled ? "airplane.circle.fill" : "antenna.radiowaves.left.and.right")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(store.pureOfflineModeEnabled ? AppTheme.accentMint : AppTheme.accentPrimary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("纯离线本地模式")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text(store.pureOfflineModeEnabled ? "已开启：仅聚焦本地与已下载曲目" : "已关闭：在线发现与本地曲库均可使用")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            Spacer(minLength: 8)

            Toggle(
                "",
                isOn: Binding(
                    get: { store.pureOfflineModeEnabled },
                    set: { store.pureOfflineModeEnabled = $0 }
                )
            )
            .labelsHidden()
            .tint(AppTheme.accentMint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassCard(
            cornerRadius: 16,
            fillOpacity: 0.65,
            tint: store.pureOfflineModeEnabled ? AppTheme.accentMint.opacity(0.08) : .clear
        )
        .padding(.horizontal, 16)
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("最近使用")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                Button("清空") {
                    store.clearRecentCommands()
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.horizontal, 6)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(recentItems) { item in
                        Button {
                            trigger(item.id)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: item.systemImage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                                Text(item.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .glassCard(cornerRadius: 12, fillOpacity: 0.70)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func commandRow(_ item: QuickCommandItem) -> some View {
        Button {
            trigger(item.id)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(AppTheme.accentPrimary.opacity(0.14))
                        .frame(width: 34, height: 34)
                    Image(systemName: item.systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        if item.id == .toggleOfflineMode && store.pureOfflineModeEnabled {
                            Text("已开启")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(AppTheme.accentMint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AppTheme.accentMint.opacity(0.16), in: Capsule())
                        }
                    }
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var emptyStateCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.title2)
                .foregroundStyle(AppTheme.textTertiary)
            Text("未找到匹配的设置或功能")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
            Text("试试搜索 PEQ、SMB、LUFS、BPM、离线、歌词、歌单或闹钟")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 16)
        .glassCard(cornerRadius: 18, fillOpacity: 0.6)
    }

    private func trigger(_ id: QuickCommandID) {
        store.recordRecentCommand(id)
        onSelect(id)
        dismiss()
    }
}

extension View {
    func quickCommandTools(palette: Binding<Bool>, destination: Binding<QuickCommandID?>) -> some View {
        modifier(QuickCommandTools(palette: palette, destination: destination))
    }
}

private struct QuickCommandTools: ViewModifier {
    @Environment(AppEnvironment.self) private var env
    @Binding var palette: Bool
    @Binding var destination: QuickCommandID?
    @State private var selection: QuickCommandID?
    @State private var bedside = false

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $palette, onDismiss: {
                guard let selection else { return }
                self.selection = nil
                switch selection {
                case .toggleOfflineMode: AppExperienceModesStore.shared.togglePureOfflineMode()
                case .bedsideClock: bedside = true
                default: destination = selection
                }
            }) {
                QuickCommandPaletteSheet(store: .shared) { selection = $0 }
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .fullScreenCover(isPresented: $bedside) {
                BedsideVinylClockView().environment(env).preferredColorScheme(.dark)
            }
            .sheet(item: $destination) { command in
                tool(for: command)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
                    .tint(AppTheme.accentInk)
            }
    }

    @ViewBuilder
    private func tool(for command: QuickCommandID) -> some View {
        switch command {
        case .toggleOfflineMode, .bedsideClock: EmptyView() // Handled when the palette dismisses.
        case .wifiTransfer:
            NavigationStack {
                WiFiTransferView().toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { destination = nil } }
                }
            }
        case .equalizer: EqualizerSheet()
        case .parametricEQ: ParametricEQEditorSheet()
        case .batchLUFS: BatchLoudnessScannerSheet()
        case .smartDJ: SmartDJCrossfadeSheet()
        case .deviceAudioProfiles: DeviceAudioProfileSheet()
        case .pitchAndAB: PitchAndABControlSheet()
        case .sleepEnhancement: SleepEnhancementSheet()
        case .musicAlarm: MusicAlarmSheet(store: env.musicAlarmStore)
        case .ambientMixer: AmbientMixerSheet()
        case .creativeVisuals: CreativeVisualHubView()
        case .playlistFolders: PlaylistFoldersSheet(folderStore: .shared)
        case .smartRulePlaylists: SmartRulePlaylistsSheet(store: env.smartRuleStore)
        case .deduplicateLibrary: LibraryDeduplicateSheet()
        case .offlineBundleExport: OfflineBundleExportSheet()
        case .encryptedBackup: EncryptedBackupSyncSheet(smartRuleStore: env.smartRuleStore)
        case .remoteTranscode: RemoteTranscodeAndSyncSheet()
        case .networkProxy: NetworkProxyRoutingSheet()
        case .lanWebRemote: LANWebRemoteSheet(server: env.lanWebRemoteServer)
        case .lanHandoff: LANDeviceHandoffSheet()
        case .nfcVinyl: NFCVinylSheet()
        case .urlAutomation: URLSchemeAutomationSheet()
        case .speechToLyrics: SpeechToLyricsSheet()
        case .lyricPhonetics: LyricPhoneticSettingsSheet(store: .shared)
        case .autoQueueRadio: AutoQueueRadioSheet()
        case .addRemoteSource: AddRemoteSourceSheet()
        case .pluginHub: PluginSubscriptionHubSheet()
        }
    }
}
