import Foundation

public struct PodcastFeed: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let feedURL: String
    public let title: String
    public let author: String
    public let artworkURL: URL?
    public let description: String?
    public let addedAt: Date

    public init(
        id: String = UUID().uuidString,
        feedURL: String,
        title: String,
        author: String,
        artworkURL: URL? = nil,
        description: String? = nil,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.feedURL = feedURL
        self.title = title
        self.author = author
        self.artworkURL = artworkURL
        self.description = description
        self.addedAt = addedAt
    }
}

public struct PodcastEpisode: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let feedTitle: String
    public let title: String
    public let author: String
    public let audioURL: URL
    public let artworkURL: URL?
    public let duration: TimeInterval?
    public let publishedDate: String?
    public let summary: String?

    public func toTrack() -> Track {
        Track(
            id: id,
            sourceId: PodcastAndRadioService.sourceId,
            sourceKind: .podcast,
            platformCode: nil,
            title: title,
            artist: author.isEmpty ? feedTitle : author,
            album: feedTitle,
            artworkURL: artworkURL,
            duration: duration,
            rawPayload: [
                "streamURL": .string(audioURL.absoluteString),
                "isLive": .bool(false)
            ]
        )
    }
}

public struct RadioStation: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let subtitle: String
    public let streamURL: String
    public let artworkURL: URL?
    public let isCustom: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        subtitle: String = "网络广播",
        streamURL: String,
        artworkURL: URL? = nil,
        isCustom: Bool = true
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.streamURL = streamURL
        self.artworkURL = artworkURL
        self.isCustom = isCustom
    }

    public func toTrack() -> Track {
        Track(
            id: "radio-\(id)",
            sourceId: PodcastAndRadioService.sourceId,
            sourceKind: .podcast,
            platformCode: nil,
            title: name,
            artist: subtitle,
            album: "网络电台",
            artworkURL: artworkURL,
            duration: nil,
            rawPayload: [
                "streamURL": .string(streamURL),
                "isLive": .bool(true)
            ]
        )
    }
}

public enum RSSFeedParser {
    public static func parse(xmlData: Data, feedURL: String) -> (feed: PodcastFeed, episodes: [PodcastEpisode])? {
        let delegate = RSSXMLDelegate(feedURL: feedURL)
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse(), !delegate.channelTitle.isEmpty || !delegate.episodes.isEmpty else {
            return nil
        }
        let title = delegate.channelTitle.isEmpty ? (URL(string: feedURL)?.host ?? "未命名播客") : delegate.channelTitle
        let feed = PodcastFeed(
            id: feedURL,
            feedURL: feedURL,
            title: title,
            author: delegate.channelAuthor.isEmpty ? title : delegate.channelAuthor,
            artworkURL: delegate.channelArtworkURL,
            description: delegate.channelDescription.isEmpty ? nil : delegate.channelDescription
        )
        let episodes = delegate.episodes.map { ep in
            PodcastEpisode(
                id: ep.guid.isEmpty ? ep.audioURL.absoluteString : ep.guid,
                feedTitle: title,
                title: ep.title.isEmpty ? "未命名单集" : ep.title,
                author: ep.author.isEmpty ? feed.author : ep.author,
                audioURL: ep.audioURL,
                artworkURL: ep.artworkURL ?? feed.artworkURL,
                duration: ep.duration,
                publishedDate: ep.pubDate.isEmpty ? nil : ep.pubDate,
                summary: ep.summary.isEmpty ? nil : ep.summary
            )
        }
        return (feed, episodes)
    }

    public static func parseDuration(_ raw: String) -> TimeInterval? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let secs = Double(trimmed), secs.isFinite, secs > 0 {
            return secs
        }
        let parts = trimmed.split(separator: ":").compactMap { Double($0) }
        if parts.count == 3 {
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        }
        if parts.count == 2 {
            return parts[0] * 60 + parts[1]
        }
        return nil
    }

    private final class RSSXMLDelegate: NSObject, XMLParserDelegate {
        struct RawEpisode {
            var guid = ""
            var title = ""
            var author = ""
            var audioURL: URL
            var artworkURL: URL?
            var duration: TimeInterval?
            var pubDate = ""
            var summary = ""
        }

        let feedURL: String
        var channelTitle = ""
        var channelAuthor = ""
        var channelDescription = ""
        var channelArtworkURL: URL?
        var episodes: [RawEpisode] = []

        private var inItem = false
        private var inChannelImage = false
        private var currentElement = ""
        private var buffer = ""

        private var itemGuid = ""
        private var itemTitle = ""
        private var itemAuthor = ""
        private var itemAudioURL: URL?
        private var itemArtworkURL: URL?
        private var itemDuration: TimeInterval?
        private var itemPubDate = ""
        private var itemSummary = ""

        init(feedURL: String) {
            self.feedURL = feedURL
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let name = (qName ?? elementName).lowercased()
            currentElement = name
            buffer = ""
            if name == "item" {
                inItem = true
                itemGuid = ""
                itemTitle = ""
                itemAuthor = ""
                itemAudioURL = nil
                itemArtworkURL = nil
                itemDuration = nil
                itemPubDate = ""
                itemSummary = ""
            } else if name == "image" && !inItem {
                inChannelImage = true
            } else if name == "itunes:image", let href = attributeDict["href"], let url = URL(string: href) {
                if inItem {
                    itemArtworkURL = url
                } else if channelArtworkURL == nil {
                    channelArtworkURL = url
                }
            } else if name == "enclosure", inItem,
                      let urlStr = attributeDict["url"],
                      let url = URL(string: urlStr) {
                let type = (attributeDict["type"] ?? "").lowercased()
                if type.isEmpty || type.hasPrefix("audio") || urlStr.lowercased().hasSuffix(".mp3") || urlStr.lowercased().hasSuffix(".m4a") {
                    itemAudioURL = url
                }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            buffer += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let name = (qName ?? elementName).lowercased()
            let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)

            if inItem {
                switch name {
                case "title": if itemTitle.isEmpty { itemTitle = text }
                case "guid": if itemGuid.isEmpty { itemGuid = text }
                case "itunes:author", "author": if itemAuthor.isEmpty { itemAuthor = text }
                case "itunes:duration": if itemDuration == nil { itemDuration = RSSFeedParser.parseDuration(text) }
                case "pubdate": if itemPubDate.isEmpty { itemPubDate = text }
                case "description", "itunes:summary": if itemSummary.isEmpty { itemSummary = stripHTML(text) }
                case "item":
                    if let audioURL = itemAudioURL {
                        episodes.append(RawEpisode(
                            guid: itemGuid,
                            title: itemTitle,
                            author: itemAuthor,
                            audioURL: audioURL,
                            artworkURL: itemArtworkURL,
                            duration: itemDuration,
                            pubDate: itemPubDate,
                            summary: itemSummary
                        ))
                    }
                    inItem = false
                default: break
                }
            } else if inChannelImage {
                if name == "url", channelArtworkURL == nil, let u = URL(string: text) {
                    channelArtworkURL = u
                } else if name == "image" {
                    inChannelImage = false
                }
            } else {
                switch name {
                case "title": if channelTitle.isEmpty { channelTitle = text }
                case "itunes:author", "author": if channelAuthor.isEmpty { channelAuthor = text }
                case "description", "itunes:summary": if channelDescription.isEmpty { channelDescription = stripHTML(text) }
                default: break
                }
            }
            buffer = ""
        }

        private func stripHTML(_ raw: String) -> String {
            raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

public final class PodcastAndRadioService: @unchecked Sendable {
    public static let sourceId = "builtin.podcast_radio"

    private let defaults: UserDefaults
    private let feedsKey = "musicapp.podcasts.feeds.v1"
    private let stationsKey = "musicapp.radio.stations.v1"

    public static let builtInStations: [RadioStation] = [
        RadioStation(id: "somafm-groove", name: "SomaFM · Groove Salad", subtitle: "Ambient / Chillout · 256k", streamURL: "https://ice1.somafm.com/groovesalad-256-mp3", isCustom: false),
        RadioStation(id: "somafm-lush", name: "SomaFM · Lush", subtitle: "女声电子 / 迷幻舒缓", streamURL: "https://ice1.somafm.com/lush-128-mp3", isCustom: false),
        RadioStation(id: "somafm-drone", name: "SomaFM · Drone Zone", subtitle: "深度专注 / 氛围环境音", streamURL: "https://ice1.somafm.com/dronezone-128-mp3", isCustom: false),
        RadioStation(id: "radioparadise-main", name: "Radio Paradise · Main Mix", subtitle: "精选独立 / 摇滚 / 民谣 320k", streamURL: "https://stream.radioparadise.com/aac-320", isCustom: false),
        RadioStation(id: "radioparadise-mellow", name: "Radio Paradise · Mellow Mix", subtitle: "轻柔晚间陪伴 320k", streamURL: "https://stream.radioparadise.com/mellow-320", isCustom: false),
        RadioStation(id: "jazz24", name: "Jazz24 · 24h 爵士电台", subtitle: "经典与当代爵士", streamURL: "https://live.amperwave.net/direct/ppm-jazz24aac-ibc1", isCustom: false),
    ]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func loadFeeds() -> [PodcastFeed] {
        guard let data = defaults.data(forKey: feedsKey),
              let decoded = try? JSONDecoder().decode([PodcastFeed].self, from: data) else {
            return []
        }
        return decoded
    }

    public func saveFeed(_ feed: PodcastFeed) {
        var list = loadFeeds().filter { $0.feedURL != feed.feedURL }
        list.insert(feed, at: 0)
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: feedsKey)
        }
    }

    public func removeFeed(feedURL: String) {
        let list = loadFeeds().filter { $0.feedURL != feedURL }
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: feedsKey)
        }
    }

    public func loadCustomStations() -> [RadioStation] {
        guard let data = defaults.data(forKey: stationsKey),
              let decoded = try? JSONDecoder().decode([RadioStation].self, from: data) else {
            return []
        }
        return decoded
    }

    public func allStations() -> [RadioStation] {
        loadCustomStations() + Self.builtInStations
    }

    public func addCustomStation(_ station: RadioStation) {
        var list = loadCustomStations().filter { $0.id != station.id }
        list.insert(station, at: 0)
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: stationsKey)
        }
    }

    public func removeCustomStation(id: String) {
        let list = loadCustomStations().filter { $0.id != id }
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: stationsKey)
        }
    }

    public func fetchFeed(urlString: String) async throws -> (feed: PodcastFeed, episodes: [PodcastEpisode]) {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw URLError(.badURL)
        }
        guard !AppExperienceModesStore.isOffline else { throw URLError(.notConnectedToInternet) }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("XinranMusic/1.0 PodcastClient", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard let parsed = RSSFeedParser.parse(xmlData: data, feedURL: url.absoluteString) else {
            throw URLError(.cannotParseResponse)
        }
        return parsed
    }
}

/// Origin source provider resolving direct stream URLs for Podcast episodes and Internet Radio stations.
public struct PodcastRadioSourceProvider: MusicSourceProvider, Sendable {
    public let sourceId: String = PodcastAndRadioService.sourceId
    public let displayName: String = "播客与网络电台"
    public let capabilities: SourceCapabilities = [.resolveMedia]

    public init() {}

    public func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
        SearchPage(tracks: [], isEnd: true)
    }

    public func fetchLyric(track: Track) async throws -> LyricPayload? {
        nil
    }

    public func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        guard !AppExperienceModesStore.isOffline else { throw URLError(.notConnectedToInternet) }
        guard track.sourceKind == .podcast,
              let urlStr = track.rawPayload?["streamURL"]?.stringValue,
              let url = URL(string: urlStr) else {
            throw URLError(.badURL)
        }
        return ResolvedMediaSource(
            url: url,
            headers: [:],
            quality: quality,
            isLocalFile: false,
            resolverId: sourceId
        )
    }
}
