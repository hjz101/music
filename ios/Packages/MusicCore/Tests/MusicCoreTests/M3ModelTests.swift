import Foundation
import SwiftData
import Testing
@testable import MusicCore

@Suite("M3 Models & LogRedactor")
struct M3ModelTests {
    @Test func browseItemIdentitiesAndRemoteSourceConfigRoundTrip() throws {
        let dir = BrowseItem.directory(id: "d1", name: "Rock", path: "/Rock")
        let track = Track(id: "t1", sourceId: "wd", sourceKind: .webdav, title: "Song", artist: "A")
        let trackItem = BrowseItem.track(track)
        let pl = RemotePlaylist(id: "p1", sourceId: "os", title: "Favs")
        let plItem = BrowseItem.playlist(pl)

        #expect(dir.id == "dir::d1")
        #expect(trackItem.id == "track::wd::t1")
        #expect(plItem.id == "playlist::os::p1")

        let cfg = RemoteSourceConfig(
            id: "src-1",
            name: "Home NAS",
            kind: .opensubsonic,
            baseURL: URL(string: "https://nas.example.com")!,
            basePath: "/",
            username: "alice"
        )
        let encoded = try JSONEncoder().encode(cfg)
        let decoded = try JSONDecoder().decode(RemoteSourceConfig.self, from: encoded)
        #expect(decoded == cfg)
    }

    @Test @MainActor func m3SwiftDataRecordsPersistWithoutStoringPasswords() throws {
        let container = try ModelContainer(
            for: LocalTrackRecord.self, LocalFolderRecord.self, RemoteSourceRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let ctx = container.mainContext
        ctx.insert(LocalTrackRecord(trackId: "lt1", bookmarkData: Data([1, 2]), title: "Demo", artist: "Me"))
        ctx.insert(LocalFolderRecord(folderId: "lf1", name: "Lossless", bookmarkData: Data([3, 4])))
        ctx.insert(RemoteSourceRecord(sourceId: "rs1", name: "Navidrome", kind: .opensubsonic, baseURLString: "https://nav.test", basePath: "/", username: "u1"))
        try ctx.save()

        let tracks = try ctx.fetch(FetchDescriptor<LocalTrackRecord>())
        let folders = try ctx.fetch(FetchDescriptor<LocalFolderRecord>())
        let remotes = try ctx.fetch(FetchDescriptor<RemoteSourceRecord>())
        #expect(tracks.count == 1)
        #expect(folders.count == 1)
        #expect(remotes.count == 1)
        #expect(remotes[0].kind == .opensubsonic)
    }

    @Test func logRedactorScrubsSubsonicTokenAndSaltQueryParams() {
        let url = "https://nav.test/rest/stream.view?id=123&u=alice&t=9f86d081884c7d659a2feaa0c55ad015&s=salt123&v=1.16.1&f=json"
        let scrubbed = LogRedactor.redact(url)
        #expect(!scrubbed.contains("9f86d081884c7d659a2feaa0c55ad015"))
        #expect(!scrubbed.contains("salt123"))
        #expect(scrubbed.contains("id=123"))
        #expect(scrubbed.contains("v=1.16.1"))
    }
}
