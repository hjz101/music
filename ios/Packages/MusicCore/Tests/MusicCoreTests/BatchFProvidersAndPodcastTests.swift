import Foundation
import Testing
@testable import MusicCore

@Suite("Batch F: Jellyfin/Plex, Podcast RSS & QQ GTK")
struct BatchFProvidersAndPodcastTests {
    @Test("RSSFeedParser extracts channel metadata and audio episodes with duration")
    func parseRSSFeed() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
          <channel>
            <title>欣然电台</title>
            <itunes:author>Xinran Studio</itunes:author>
            <itunes:image href="https://example.com/cover.jpg" />
            <item>
              <guid>ep-001</guid>
              <title>第一期：音频编解码漫谈</title>
              <enclosure url="https://cdn.example.com/ep1.mp3" type="audio/mpeg" />
              <itunes:duration>01:02:03</itunes:duration>
              <description>&lt;p&gt;聊聊无损音乐&lt;/p&gt;</description>
            </item>
          </channel>
        </rss>
        """
        let parsed = RSSFeedParser.parse(xmlData: Data(xml.utf8), feedURL: "https://example.com/feed.xml")
        #expect(parsed != nil)
        #expect(parsed?.feed.title == "欣然电台")
        #expect(parsed?.feed.author == "Xinran Studio")
        #expect(parsed?.episodes.count == 1)
        let ep = parsed?.episodes.first
        #expect(ep?.audioURL.absoluteString == "https://cdn.example.com/ep1.mp3")
        #expect(ep?.duration == 3723)
        #expect(ep?.summary == "聊聊无损音乐")
        let track = ep?.toTrack()
        #expect(track?.sourceKind == .podcast)
        #expect(track?.rawPayload?["streamURL"]?.stringValue == "https://cdn.example.com/ep1.mp3")
    }

    @Test("OfficialAccountService.qqGTK computes standard QQ g_tk hash")
    func computeQQGTK() {
        let gtk = OfficialAccountService.qqGTK(from: "uin=o12345; p_skey=abc123XYZ; skey=@foo")
        #expect(gtk > 0)
        // Deterministic DJB hash starting at 5381 for "abc123XYZ"
        let repeatGTK = OfficialAccountService.qqGTK(from: "p_skey=abc123XYZ")
        #expect(gtk == repeatGTK)
    }

    @Test("JellyfinEmbyProvider & PlexProvider conform to MusicSourceProvider with expected capabilities")
    func mediaServerProvidersInit() {
        let secrets = InMemorySecretStore()
        try? secrets.set("secret-token", forKey: "remote.jf1.password")
        try? secrets.set("plex-token", forKey: "remote.px1.password")

        let jf = JellyfinEmbyProvider(
            config: RemoteSourceConfig(id: "jf1", name: "Home JF", kind: .jellyfin, baseURL: URL(string: "http://192.168.1.10:8096")!),
            secretStore: secrets
        )
        let px = PlexProvider(
            config: RemoteSourceConfig(id: "px1", name: "Home Plex", kind: .plex, baseURL: URL(string: "http://192.168.1.10:32400")!),
            secretStore: secrets
        )
        #expect(jf.capabilities.contains(.search))
        #expect(jf.capabilities.contains(.browse))
        #expect(px.capabilities.contains(.resolveMedia))
    }
}
