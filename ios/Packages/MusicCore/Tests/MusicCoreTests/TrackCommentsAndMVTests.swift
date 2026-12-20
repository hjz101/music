import Foundation
import Testing
@testable import MusicCore

private final class CommentsMVStubClient: HTTPBridgeClient, @unchecked Sendable {
    let handler: @Sendable (HTTPBridgeRequest) async throws -> HTTPBridgeResponse
    init(_ handler: @escaping @Sendable (HTTPBridgeRequest) async throws -> HTTPBridgeResponse) {
        self.handler = handler
    }
    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        try await handler(request)
    }
}

@Suite("TrackCommentsAndMVService")
struct TrackCommentsAndMVTests {
    @Test func parsesNeteaseHotAndRecentCommentsWithReplies() async throws {
        let client = CommentsMVStubClient { req in
            #expect(req.url.absoluteString.contains("R_SO_4_186016"))
            let json = """
            {
              "total": 123456,
              "more": true,
              "hotComments": [
                {
                  "commentId": 991,
                  "content": "青春里最好听的前奏",
                  "likedCount": 88888,
                  "time": 1700000000000,
                  "ipLocation": { "location": "广东" },
                  "user": { "nickname": "阿乐", "avatarUrl": "http://p1.music.126.net/a.jpg" }
                }
              ],
              "comments": [
                {
                  "commentId": 992,
                  "content": "同意！",
                  "likedCount": 12,
                  "time": 1700000050000,
                  "user": { "nickname": "路人甲" },
                  "beReplied": [
                    { "content": "青春里最好听的前奏", "user": { "nickname": "阿乐" } }
                  ]
                }
              ]
            }
            """
            return HTTPBridgeResponse(statusCode: 200, headers: [:], body: json)
        }
        let service = TrackCommentsAndMVService(httpClient: client)
        let track = Track(id: "186016", sourceId: "official::wy", sourceKind: .plugin, platformCode: .wy, title: "晴天", artist: "周杰伦")
        let page = try await service.fetchComments(for: track)

        #expect(page.sourcePlatform == .wy)
        #expect(page.totalCount == 123456)
        #expect(page.hasMore == true)
        #expect(page.hotComments.count == 1)
        #expect(page.hotComments[0].author == "阿乐")
        #expect(page.hotComments[0].location == "广东")
        #expect(page.hotComments[0].avatarURL?.scheme == "https")
        #expect(page.recentComments.count == 1)
        #expect(page.recentComments[0].repliedAuthor == "阿乐")
    }

    @Test func resolvesDirectMVAndSortsResolutionsDescending() async throws {
        let client = CommentsMVStubClient { req in
            let urlStr = req.url.absoluteString
            if urlStr.contains("/api/song/detail") {
                return HTTPBridgeResponse(statusCode: 200, headers: [:], body: #"{"songs":[{"id":186016,"mvid":5302271}]}"#)
            }
            if urlStr.contains("/api/mv/detail") {
                let body = """
                {
                  "data": {
                    "id": 5302271,
                    "name": "晴天",
                    "artistName": "周杰伦",
                    "cover": "http://p1.music.126.net/mv.jpg",
                    "duration": 269000,
                    "playCount": 987654,
                    "brs": {
                      "480": "http://vod.126.net/480.mp4",
                      "1080": "http://vod.126.net/1080.mp4",
                      "720": "http://vod.126.net/720.mp4"
                    }
                  }
                }
                """
                return HTTPBridgeResponse(statusCode: 200, headers: [:], body: body)
            }
            return HTTPBridgeResponse(statusCode: 200, headers: [:], body: #"{"result":{"mvs":[]}}"#)
        }
        let service = TrackCommentsAndMVService(httpClient: client)
        let track = Track(id: "186016", sourceId: "official::wy", sourceKind: .plugin, platformCode: .wy, title: "晴天", artist: "周杰伦")
        let videos = try await service.resolveMusicVideos(for: track)

        #expect(videos.count == 1)
        #expect(videos[0].id == "5302271")
        #expect(videos[0].sortedResolutions.map(\.quality) == [1080, 720, 480])
        #expect(videos[0].bestPlayableURL?.absoluteString == "https://vod.126.net/1080.mp4")
    }
}
