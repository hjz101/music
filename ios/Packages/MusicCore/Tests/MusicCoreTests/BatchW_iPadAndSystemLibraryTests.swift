import Foundation
import Testing
@testable import MusicCore

@Suite("Batch W: iPad Layout & System Music MPMediaLibrary Bridge")
struct BatchW_iPadAndSystemLibraryTests {
    @Test("sourceId matches canonical builtin.system_mpmedia identifier")
    func sourceIdIdentity() {
        #expect(SystemMusicLibraryBridge.sourceId == "builtin.system_mpmedia")
    }

    @Test("filterPlayableItems keeps DRM-free local items and skips DRM, cloud-only, and missing assetURL items")
    func filterPlayableItemsStrictFiltering() {
        let validItem = SystemMusicLibraryBridge.MediaItemDescriptor(
            persistentID: 1001,
            title: "Local Lossless",
            artist: "Indie Artist",
            album: "Home Studio",
            duration: 215,
            assetURLString: "ipod-library://item/item.m4a?id=1001",
            isCloudItem: false,
            hasProtectedAsset: false
        )
        let drmItem = SystemMusicLibraryBridge.MediaItemDescriptor(
            persistentID: 1002,
            title: "Apple Music DRM Track",
            artist: "Label Artist",
            duration: 200,
            assetURLString: "ipod-library://item/item.m4p?id=1002",
            isCloudItem: false,
            hasProtectedAsset: true
        )
        let cloudOnlyItem = SystemMusicLibraryBridge.MediaItemDescriptor(
            persistentID: 1003,
            title: "iCloud Music Library Song",
            artist: "Cloud Artist",
            duration: 180,
            assetURLString: "ipod-library://item/item.m4a?id=1003",
            isCloudItem: true,
            hasProtectedAsset: false
        )
        let nilAssetURLItem = SystemMusicLibraryBridge.MediaItemDescriptor(
            persistentID: 1004,
            title: "No Asset URL",
            artist: "Missing URL",
            duration: 190,
            assetURLString: nil,
            isCloudItem: false,
            hasProtectedAsset: false
        )
        let whitespaceURLItem = SystemMusicLibraryBridge.MediaItemDescriptor(
            persistentID: 1005,
            title: "Whitespace URL",
            artist: "Blank URL",
            duration: 190,
            assetURLString: "   ",
            isCloudItem: false,
            hasProtectedAsset: false
        )
        let validSecondItem = SystemMusicLibraryBridge.MediaItemDescriptor(
            persistentID: 1006,
            title: "Synced MP3",
            artist: "Second Artist",
            duration: 240,
            assetURLString: "ipod-library://item/item.mp3?id=1006",
            isCloudItem: false,
            hasProtectedAsset: false
        )

        let filtered = SystemMusicLibraryBridge.filterPlayableItems([
            validItem,
            drmItem,
            cloudOnlyItem,
            nilAssetURLItem,
            whitespaceURLItem,
            validSecondItem
        ])

        #expect(filtered.count == 2)
        #expect(filtered.map(\.persistentID) == [1001, 1006])
    }

    @Test("toTrack and extractAssetURL round-trip preserves metadata, payload, and survives persistence sanitization")
    func toTrackAndExtractAssetURLRoundTrip() {
        let assetURL = "ipod-library://item/item.m4a?id=9876543210"
        let item = SystemMusicLibraryBridge.MediaItemDescriptor(
            persistentID: 9_876_543_210,
            title: "晴天",
            artist: "周杰伦",
            album: "叶惠美",
            duration: 269.5,
            assetURLString: assetURL,
            isCloudItem: false,
            hasProtectedAsset: false,
            artworkPath: "/tmp/mpmedia-9876543210.jpg"
        )

        let track = SystemMusicLibraryBridge.toTrack(item)

        #expect(track.id == "mpmedia-9876543210")
        #expect(track.sourceId == SystemMusicLibraryBridge.sourceId)
        #expect(track.sourceKind == .local)
        #expect(track.title == "晴天")
        #expect(track.artist == "周杰伦")
        #expect(track.album == "叶惠美")
        #expect(track.duration == 269.5)
        #expect(track.artworkURL == URL(fileURLWithPath: "/tmp/mpmedia-9876543210.jpg"))
        #expect(track.rawPayload?["formatLabel"]?.stringValue == "系统音乐")
        #expect(track.rawPayload?["mpMediaAssetURL"]?.stringValue == assetURL)

        let extracted = SystemMusicLibraryBridge.extractAssetURL(from: track)
        #expect(extracted?.absoluteString == assetURL)

        let sanitized = track.sanitizedForPersistence()
        #expect(SystemMusicLibraryBridge.extractAssetURL(from: sanitized)?.absoluteString == assetURL)

        let resolved = SystemMusicLibraryBridge.resolveMediaSource(for: track)
        #expect(resolved?.url.absoluteString == assetURL)
        #expect(resolved?.isLocalFile == true)
        #expect(resolved?.resolverId == SystemMusicLibraryBridge.sourceId)
    }

    @Test("extractAssetURL returns nil for unrelated or payload-less tracks and toTrack handles blank metadata")
    func edgeCasesForMissingPayloadAndBlankMetadata() {
        let plainTrack = Track(
            id: "local-1",
            sourceId: "local.single",
            sourceKind: .local,
            title: "Plain Local",
            artist: "Artist"
        )
        #expect(SystemMusicLibraryBridge.extractAssetURL(from: plainTrack) == nil)
        #expect(SystemMusicLibraryBridge.resolveMediaSource(for: plainTrack) == nil)

        let blankDescriptor = SystemMusicLibraryBridge.MediaItemDescriptor(
            persistentID: 42,
            title: "   ",
            artist: "",
            album: "  ",
            duration: 0,
            assetURLString: nil
        )
        let fallbackTrack = SystemMusicLibraryBridge.toTrack(blankDescriptor)
        #expect(fallbackTrack.id == "mpmedia-42")
        #expect(fallbackTrack.title == "未知曲目")
        #expect(fallbackTrack.artist == "未知歌手")
        #expect(fallbackTrack.album == nil)
        #expect(fallbackTrack.duration == nil)
        #expect(SystemMusicLibraryBridge.extractAssetURL(from: fallbackTrack) == nil)
    }
}
