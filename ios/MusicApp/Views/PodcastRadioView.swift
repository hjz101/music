import SwiftUI
import MusicCore

struct PodcastRadioView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab = 0
    @State private var feeds: [PodcastFeed] = []
    @State private var stations: [RadioStation] = []
    @State private var rssInput = ""
    @State private var isLoadingFeed = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    @State private var selectedFeed: PodcastFeed?
    @State private var feedEpisodes: [PodcastEpisode] = []
    @State private var isLoadingEpisodes = false

    @State private var showAddRadioSheet = false
    @State private var radioName = ""
    @State private var radioSubtitle = ""
    @State private var radioURL = ""

    private let service = PodcastAndRadioService()

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                VStack(spacing: 12) {
                    Picker("分类", selection: $selectedTab) {
                        Text("播客 RSS").tag(0)
                        Text("网络广播电台").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    if selectedTab == 0 {
                        podcastTabContent
                    } else {
                        radioTabContent
                    }
                }
            }
            .navigationTitle("播客与网络广播")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                if selectedTab == 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showAddRadioSheet = true
                        } label: {
                            Image(systemName: "plus")
                        }
                    }
                }
            }
            .onAppear {
                feeds = service.loadFeeds()
                stations = service.allStations()
            }
            .sheet(item: $selectedFeed) { feed in
                NavigationStack {
                    ZStack {
                        PastelMeshBackground()
                        if isLoadingEpisodes {
                            ProgressView("正在拉取节目列表…")
                        } else if feedEpisodes.isEmpty {
                            ContentUnavailableView("暂无可播放音频单集", systemImage: "mic.slash")
                        } else {
                            List(feedEpisodes) { ep in
                                Button {
                                    let tracks = feedEpisodes.map { $0.toTrack() }
                                    if let idx = feedEpisodes.firstIndex(where: { $0.id == ep.id }) {
                                        env.playerService.play(tracks: tracks, startIndex: idx)
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        ArtworkView(url: ep.artworkURL, seed: ep.id, cornerRadius: 8)
                                            .frame(width: 44, height: 44)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(ep.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(AppTheme.textPrimary)
                                                .lineLimit(2)
                                            HStack(spacing: 8) {
                                                if let dur = ep.duration {
                                                    Text("\(Int(dur / 60)) 分钟")
                                                }
                                                if let pub = ep.publishedDate {
                                                    Text(pub).lineLimit(1)
                                                }
                                            }
                                            .font(.caption2)
                                            .foregroundStyle(AppTheme.textSecondary)
                                        }
                                        Spacer()
                                        Image(systemName: "play.circle.fill")
                                            .foregroundStyle(AppTheme.accentPrimary)
                                    }
                                    .padding(.vertical, 2)
                                }
                                .buttonStyle(.plain)
                            }
                            .scrollContentBackground(.hidden)
                        }
                    }
                    .navigationTitle(feed.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { selectedFeed = nil }
                        }
                    }
                    .task {
                        isLoadingEpisodes = true
                        feedEpisodes = (try? await service.fetchFeed(urlString: feed.feedURL).episodes) ?? []
                        isLoadingEpisodes = false
                    }
                }
            }
            .sheet(isPresented: $showAddRadioSheet) {
                NavigationStack {
                    Form {
                        Section("自定义广播流") {
                            TextField("电台名称（如：城市流行音乐台）", text: $radioName)
                            TextField("简介 / 风格（可选）", text: $radioSubtitle)
                            TextField("流地址（M3U8 / MP3 / AAC / Icecast URL）", text: $radioURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                        }
                    }
                    .navigationTitle("添加网络电台")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { showAddRadioSheet = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("添加") {
                                let cleanURL = radioURL.trimmingCharacters(in: .whitespacesAndNewlines)
                                let cleanName = radioName.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !cleanURL.isEmpty else { return }
                                let station = RadioStation(
                                    name: cleanName.isEmpty ? (URL(string: cleanURL)?.host ?? "自定义电台") : cleanName,
                                    subtitle: radioSubtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "自定义广播流" : radioSubtitle,
                                    streamURL: cleanURL,
                                    isCustom: true
                                )
                                service.addCustomStation(station)
                                stations = service.allStations()
                                radioName = ""
                                radioSubtitle = ""
                                radioURL = ""
                                showAddRadioSheet = false
                            }
                            .disabled(radioURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .presentationDetents([.medium])
            }
        }
    }

    private var podcastTabContent: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    TextField("粘贴播客 RSS 订阅链接（https://...）", text: $rssInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.subheadline)
                    Button(isLoadingFeed ? "订阅中" : "订阅") {
                        subscribeRSS()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(rssInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoadingFeed)
                }
            } header: {
                Text("订阅播客 RSS")
            } footer: {
                Text("播放播客单集时自动继承倍速播放与长音频断点记忆。")
            }

            if let statusMessage {
                Section {
                    Text(statusMessage).font(.caption).foregroundStyle(AppTheme.accentMint)
                }
            }
            if let errorMessage {
                Section {
                    Text(errorMessage).font(.caption).foregroundStyle(AppTheme.accentRose)
                }
            }

            Section("已订阅节目（\(feeds.count)）") {
                if feeds.isEmpty {
                    Text("尚未订阅播客，粘贴任意 RSS 2.0 链接即可收听")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                } else {
                    ForEach(feeds) { feed in
                        Button {
                            selectedFeed = feed
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkView(url: feed.artworkURL, seed: feed.id, cornerRadius: 10)
                                    .frame(width: 48, height: 48)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(feed.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                    Text(feed.author)
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                service.removeFeed(feedURL: feed.feedURL)
                                feeds = service.loadFeeds()
                            } label: {
                                Label("退订", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var radioTabContent: some View {
        List {
            Section("精选与自定义网络广播（\(stations.count)）") {
                ForEach(stations) { station in
                    Button {
                        let tracks = stations.map { $0.toTrack() }
                        if let idx = stations.firstIndex(where: { $0.id == station.id }) {
                            env.playerService.play(tracks: tracks, startIndex: idx)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(AppTheme.accentPrimary.opacity(0.16))
                                    .frame(width: 44, height: 44)
                                Image(systemName: "antenna.radiowaves.left.and.right")
                                    .foregroundStyle(AppTheme.accentPrimary)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(station.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    if station.isCustom {
                                        GlassBadge(text: "自建", tint: AppTheme.accentMint)
                                    }
                                }
                                Text(station.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "play.fill")
                                .font(.caption)
                                .foregroundStyle(AppTheme.accentPrimary)
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        if station.isCustom {
                            Button(role: .destructive) {
                                service.removeCustomStation(id: station.id)
                                stations = service.allStations()
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func subscribeRSS() {
        let raw = rssInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        isLoadingFeed = true
        errorMessage = nil
        statusMessage = nil
        Task {
            defer { isLoadingFeed = false }
            do {
                let parsed = try await service.fetchFeed(urlString: raw)
                service.saveFeed(parsed.feed)
                feeds = service.loadFeeds()
                rssInput = ""
                statusMessage = "已订阅「\(parsed.feed.title)」（共 \(parsed.episodes.count) 期）"
            } catch {
                errorMessage = "订阅失败：\(error.localizedDescription)"
            }
        }
    }
}
