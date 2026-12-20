import SwiftUI
import MusicCore

struct ListeningWrappedStoryView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPeriod: ListeningStatsPeriod
    @State private var currentPage = 0
    @State private var report: ListeningWrappedReport?
    @State private var showPosterSheet = false

    private let totalPages = 6

    init(initialPeriod: ListeningStatsPeriod = .last30Days) {
        _selectedPeriod = State(initialValue: initialPeriod)
    }

    var body: some View {
        ZStack {
            storyBackdrop(for: currentPage)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                // Top Story progress bar
                HStack(spacing: 5) {
                    ForEach(0..<totalPages, id: \.self) { idx in
                        Capsule()
                            .fill(idx <= currentPage ? Color.white : Color.white.opacity(0.28))
                            .frame(height: 3.5)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)

                HStack {
                    Picker("周期", selection: $selectedPeriod) {
                        Text("近 7 天").tag(ListeningStatsPeriod.last7Days)
                        Text("近 30 天").tag(ListeningStatsPeriod.last30Days)
                        Text("全部").tag(ListeningStatsPeriod.allTime)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 190)

                    Spacer()

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.82))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)

                if let report, report.totalPlays > 0 {
                    TabView(selection: $currentPage) {
                        introCard(report).tag(0)
                        topSongCard(report).tag(1)
                        topArtistCard(report).tag(2)
                        hourlyCard(report).tag(3)
                        personaCard(report).tag(4)
                        topFiveCard(report).tag(5)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "music.note.list")
                            .font(.system(size: 46))
                            .foregroundStyle(.white.opacity(0.7))
                        Text("该周期暂无听歌记录")
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text("多听几首歌，欣然会自动为你生成专属音乐故事")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                HStack {
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            currentPage = max(0, currentPage - 1)
                        }
                    } label: {
                        Label("上一页", systemImage: "chevron.left")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(currentPage > 0 ? 0.9 : 0.3))
                    }
                    .disabled(currentPage == 0)

                    Spacer()

                    Text("\(currentPage + 1) / \(totalPages)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))

                    Spacer()

                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            if currentPage < totalPages - 1 {
                                currentPage += 1
                            } else {
                                showPosterSheet = true
                            }
                        }
                    } label: {
                        Label(currentPage < totalPages - 1 ? "下一页" : "生成海报", systemImage: currentPage < totalPages - 1 ? "chevron.right" : "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
            }
        }
        .onAppear { rebuildReport() }
        .onChange(of: selectedPeriod) { _, _ in rebuildReport() }
        .sheet(isPresented: $showPosterSheet) {
            ListeningRecapPosterView(initialPeriod: selectedPeriod)
                .environment(env)
        }
    }

    private func rebuildReport() {
        let stats = env.libraryStore.computeListeningStats(period: selectedPeriod)
        let cutoff = selectedPeriod.cutoffDate()
        let meta = env.libraryStore.fetchPlayHistoryMetadata()
        let dates = meta.lastPlayedByKey.values.filter { cutoff == nil || $0 >= cutoff! }
        report = ListeningWrappedBuilder.build(
            periodLabel: selectedPeriod.displayName,
            stats: stats,
            playDates: Array(dates)
        )
    }

    private func storyBackdrop(for page: Int) -> some View {
        let palettes: [[Color]] = [
            [Color(red: 0.14, green: 0.18, blue: 0.42), Color(red: 0.06, green: 0.07, blue: 0.16)],
            [Color(red: 0.38, green: 0.12, blue: 0.28), Color(red: 0.08, green: 0.05, blue: 0.12)],
            [Color(red: 0.09, green: 0.32, blue: 0.30), Color(red: 0.05, green: 0.10, blue: 0.14)],
            [Color(red: 0.16, green: 0.14, blue: 0.38), Color(red: 0.05, green: 0.06, blue: 0.14)],
            [Color(red: 0.32, green: 0.18, blue: 0.42), Color(red: 0.09, green: 0.07, blue: 0.16)],
            [Color(red: 0.12, green: 0.22, blue: 0.36), Color(red: 0.05, green: 0.08, blue: 0.14)]
        ]
        let colors = palettes[page % palettes.count]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private func introCard(_ r: ListeningWrappedReport) -> some View {
        VStack(spacing: 18) {
            Text("欣然 · \(r.periodLabel)音乐故事")
                .font(.caption.weight(.bold))
                .tracking(2)
                .foregroundStyle(.white.opacity(0.75))
            Text("\(r.totalMinutes)")
                .font(.system(size: 76, weight: .black, design: .rounded))
                .foregroundStyle(.white)
            Text("分钟的音乐陪伴")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white.opacity(0.9))
            Text("累计播放 \(r.totalPlays) 次 · 跨越 \(r.uniqueTrackCount) 首不同曲目\n大约等于沉浸观看了 \(String(format: "%.1f", r.equivalentMovies)) 部电影")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.78))
                .padding(.top, 6)
        }
        .padding(28)
    }

    private func topSongCard(_ r: ListeningWrappedReport) -> some View {
        VStack(spacing: 18) {
            Text("你的\(r.periodLabel)单曲之王")
                .font(.caption.weight(.bold))
                .tracking(1.5)
                .foregroundStyle(.white.opacity(0.75))
            if let top = r.topTrack {
                ArtworkView(url: top.track.artworkURL, seed: top.track.id, cornerRadius: 24)
                    .frame(width: 210, height: 210)
                    .shadow(color: .black.opacity(0.4), radius: 18, y: 10)
                Text(top.track.title)
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                Text(top.track.artist)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.78))
                Text("你一共回味了它 \(top.playCount) 次")
                    .font(.headline)
                    .foregroundStyle(Color.yellow)
                    .padding(.top, 4)
            }
        }
        .padding(28)
    }

    private func topArtistCard(_ r: ListeningWrappedReport) -> some View {
        VStack(spacing: 18) {
            Text("陪伴你最久的本命歌手")
                .font(.caption.weight(.bold))
                .tracking(1.5)
                .foregroundStyle(.white.opacity(0.75))
            if let artist = r.topArtist {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 150, height: 150)
                    Text(String(artist.artist.prefix(1)))
                        .font(.system(size: 62, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                }
                Text(artist.artist)
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                Text("播放 \(artist.playCount) 次 · 约 \(max(1, Int(artist.listenSeconds / 60))) 分钟")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.82))
            }
        }
        .padding(28)
    }

    private func hourlyCard(_ r: ListeningWrappedReport) -> some View {
        let maxCount = max(1, r.hourlyPlays.max() ?? 1)
        return VStack(spacing: 18) {
            Text("你的 24 小时声景作息")
                .font(.caption.weight(.bold))
                .tracking(1.5)
                .foregroundStyle(.white.opacity(0.75))
            Text(r.peakHourPeriodLabel)
                .font(.title2.bold())
                .foregroundStyle(.white)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(0..<24, id: \.self) { hour in
                    let h = CGFloat(r.hourlyPlays[hour]) / CGFloat(maxCount)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(hour == r.peakHour ? Color.cyan : Color.white.opacity(0.45))
                        .frame(maxWidth: .infinity, minHeight: 4, maxHeight: max(6, h * 130))
                }
            }
            .frame(height: 140)
            .padding(.horizontal, 8)
            HStack {
                Text("0:00")
                Spacer()
                Text("06:00")
                Spacer()
                Text("12:00")
                Spacer()
                Text("18:00")
                Spacer()
                Text("23:00")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.white.opacity(0.65))
        }
        .padding(28)
    }

    private func personaCard(_ r: ListeningWrappedReport) -> some View {
        VStack(spacing: 18) {
            Text("你的专属音乐人格")
                .font(.caption.weight(.bold))
                .tracking(1.5)
                .foregroundStyle(.white.opacity(0.75))
            Text(r.personaTitle)
                .font(.largeTitle.bold())
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Text(r.personaSubtitle)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.82))
                .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                ForEach(r.personaBadges, id: \.self) { badge in
                    Text("# \(badge)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
            }
            .padding(.top, 6)
        }
        .padding(28)
    }

    private func topFiveCard(_ r: ListeningWrappedReport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(r.periodLabel) · Top 5 荣耀榜")
                .font(.title3.bold())
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .center)

            ForEach(Array(r.topFiveTracks.enumerated()), id: \.offset) { idx, item in
                HStack(spacing: 12) {
                    Text("#\(idx + 1)")
                        .font(.headline.monospacedDigit().bold())
                        .foregroundStyle(idx == 0 ? Color.yellow : Color.white.opacity(0.7))
                        .frame(width: 30)
                    ArtworkView(url: item.track.artworkURL, seed: item.track.id, cornerRadius: 8)
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.track.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(item.track.artist)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                    }
                    Spacer()
                    Text("\(item.playCount)次")
                        .font(.caption.monospacedDigit().bold())
                        .foregroundStyle(.white.opacity(0.85))
                }
                .padding(10)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .padding(24)
    }
}
