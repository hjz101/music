import Foundation

public struct SmartPlaylistPlan: Equatable, Sendable {
    public let suggestedName: String
    public let moodTags: [String]
    public let searchQueries: [String]
    public let localKeywords: [String]
    public let usedExternalAI: Bool

    public init(
        suggestedName: String,
        moodTags: [String],
        searchQueries: [String],
        localKeywords: [String],
        usedExternalAI: Bool = false
    ) {
        self.suggestedName = suggestedName
        self.moodTags = moodTags
        self.searchQueries = searchQueries
        self.localKeywords = localKeywords
        self.usedExternalAI = usedExternalAI
    }
}

public enum SmartPlaylistIntentParser {
    private struct SceneRule {
        let triggers: [String]
        let tag: String
        let queries: [String]
        let localHints: [String]
    }

    private static let rules: [SceneRule] = [
        SceneRule(
            triggers: ["代码", "编程", "coding", "工作", "学习", "专注", "study", "focus", "自习"],
            tag: "专注沉浸",
            queries: ["Lo-Fi 专注轻音乐", "坂本龙一 钢琴", "久石让 纯音乐", "Alpha 波 轻音乐"],
            localHints: ["piano", "钢琴", "纯音乐", "lofi", "ambient", "study", "instrumental"]
        ),
        SceneRule(
            triggers: ["雨", "雨夜", "下雨", "rain", "深夜", "失眠", "助眠", "晚安", "sleep", "夜"],
            tag: "深夜治愈",
            queries: ["雨夜 治愈 轻音乐", "深夜 舒缓 民谣", "夜曲 钢琴", "晚安 温柔 女声"],
            localHints: ["雨", "夜", "眠", "night", "rain", "moon", "梦"]
        ),
        SceneRule(
            triggers: ["健身", "跑步", "运动", "燃脂", "workout", "gym", "run", "燃", "节奏"],
            tag: "高燃运动",
            queries: ["运动 燃脂 节奏 电音", "跑步 励志 摇滚", "欧美 动感 健身", "华语 热血 摇滚"],
            localHints: ["rock", "edm", "remix", "电音", "燃", "dance", "beat"]
        ),
        SceneRule(
            triggers: ["开车", "兜风", "自驾", "公路", "driving", "car", "通勤", "地铁"],
            tag: "在路上",
            queries: ["自驾 公路 流行", "兜风 轻快 华语", "City Pop 夜晚兜风", "复古 律动 流行"],
            localHints: ["road", "drive", "city", "风", "夏", "海"]
        ),
        SceneRule(
            triggers: ["港风", "粤语", "90年代", "80年代", "怀旧", "老歌", "经典", "retro"],
            tag: "经典怀旧",
            queries: ["90年代 粤语 经典", "张国荣 陈奕迅 经典", "Beyond 粤语", "华语 经典老歌"],
            localHints: ["粤语", "经典", "陈奕迅", "张学友", "beyond", "张国荣", "王菲"]
        ),
        SceneRule(
            triggers: ["民谣", "吉他", "folk", "文艺", "咖啡", "午后", "cafe"],
            tag: "午后民谣",
            queries: ["治愈 华语 民谣", "原声 吉他 民谣", "咖啡馆 爵士 慵懒", "独立民谣 精选"],
            localHints: ["民谣", "吉他", "folk", "jazz", "acoustic", "咖啡"]
        ),
        SceneRule(
            triggers: ["纯音乐", "器乐", "钢琴", "古典", "classical", "bgm", "无歌词"],
            tag: "纯音乐",
            queries: ["唯美 钢琴 纯音乐", "古典 弦乐 精选", "电影配乐 纯音乐", "吉他 指弹"],
            localHints: ["钢琴", "交响", "纯音乐", "ost", "piano", "violin", "cello"]
        ),
        SceneRule(
            triggers: ["日语", "日系", "动漫", "acg", "anime", "二次元", "jpop"],
            tag: "日系动漫",
            queries: ["YOASOBI 热门", "米津玄师 精选", "动漫 经典 OST", "日系 治愈 流行"],
            localHints: ["yoasobi", "米津", "radwimps", "anime", "ost", "日语"]
        ),
        SceneRule(
            triggers: ["欧美", "英文", "english", "pop", "r&b", "rnb", "说唱", "hiphop", "rap"],
            tag: "欧美潮流",
            queries: ["欧美 热门 流行", "chill R&B 精选", "欧美 抒情 金曲", "律动 Hip-Hop"],
            localHints: ["taylor", "weeknd", "billie", "ed sheeran", "r&b", "rap"]
        )
    ]

    /// Parses a free-form Chinese/English prompt into concrete search queries and local scoring hints.
    public static func parse(_ prompt: String) -> SmartPlaylistPlan {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return SmartPlaylistPlan(
                suggestedName: "智能精选歌单",
                moodTags: ["精选"],
                searchQueries: ["热门 华语 精选", "治愈 流行"],
                localKeywords: []
            )
        }
        let lower = trimmed.lowercased()
        var tags: [String] = []
        var queries: [String] = []
        var localHints: [String] = []

        for rule in rules {
            if rule.triggers.contains(where: { lower.contains($0.lowercased()) }) {
                tags.append(rule.tag)
                queries.append(contentsOf: rule.queries.prefix(2))
                localHints.append(contentsOf: rule.localHints)
            }
        }

        // Always include the cleaned user phrase (and extracted tokens) so explicit artist/song names work directly
        let stopWords = ["给我", "生成", "一个", "一些", "推荐", "适合", "听的", "歌单", "歌曲", "音乐", "的", "和", "与", "，", "。", "、"]
        var cleaned = trimmed
        for sw in stopWords {
            cleaned = cleaned.replacingOccurrences(of: sw, with: " ")
        }
        let tokens = cleaned
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { $0.count >= 2 }

        if !tokens.isEmpty {
            let directQuery = tokens.prefix(3).joined(separator: " ")
            if !queries.contains(directQuery) {
                queries.insert(directQuery, at: 0)
            }
            localHints.append(contentsOf: tokens.map { $0.lowercased() })
        }

        if queries.isEmpty {
            queries = [trimmed]
        }

        let dedupQueries = Array(NSOrderedSet(array: queries).compactMap { $0 as? String }.prefix(5))
        let name: String
        if trimmed.count <= 16 {
            name = "AI · \(trimmed)"
        } else if let firstTag = tags.first {
            name = "AI · \(firstTag)精选"
        } else {
            name = "AI · \(trimmed.prefix(12))"
        }

        return SmartPlaylistPlan(
            suggestedName: name,
            moodTags: tags.isEmpty ? ["自定义场景"] : Array(tags.prefix(3)),
            searchQueries: dedupQueries,
            localKeywords: Array(Set(localHints)),
            usedExternalAI: false
        )
    }

    /// Scores local/favorite tracks against the parsed intent keywords and returns the best matches.
    public static func scoreLocalCandidates(_ tracks: [Track], plan: SmartPlaylistPlan, limit: Int = 10) -> [Track] {
        guard !plan.localKeywords.isEmpty else { return [] }
        var scored: [(track: Track, score: Int)] = []
        for track in tracks {
            let haystack = "\(track.title) \(track.artist) \(track.album ?? "")".lowercased()
            var score = 0
            for kw in plan.localKeywords where !kw.isEmpty {
                if haystack.contains(kw) {
                    score += kw.count >= 3 ? 3 : 2
                }
            }
            if score > 0 {
                scored.append((track, score))
            }
        }
        scored.sort { $0.score > $1.score }
        var seen = Set<String>()
        var out: [Track] = []
        for item in scored {
            let key = "\(item.track.sourceId)::\(item.track.id)"
            if seen.insert(key).inserted {
                out.append(item.track)
                if out.count >= limit { break }
            }
        }
        return out
    }

    /// Parses an OpenAI-compatible JSON completion payload `{playlistName, queries: [...]}` into a SmartPlaylistPlan.
    public static func parseExternalAIJSON(_ rawText: String, fallbackPrompt: String) -> SmartPlaylistPlan? {
        let stripped = rawText
            .replacingOccurrences(of: "```json", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = stripped.firstIndex(of: "{"),
              let end = stripped.lastIndex(of: "}"),
              start < end else {
            return nil
        }
        let jsonSlice = String(stripped[start...end])
        guard let data = jsonSlice.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let queries = obj["queries"] as? [String] else {
            return nil
        }
        let cleanQueries = queries.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleanQueries.isEmpty else { return nil }
        let name = (obj["playlistName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let tags = (obj["moodTags"] as? [String])?.filter { !$0.isEmpty } ?? ["AI 策展"]
        let fallback = parse(fallbackPrompt)
        return SmartPlaylistPlan(
            suggestedName: (name?.isEmpty == false) ? name! : fallback.suggestedName,
            moodTags: Array(tags.prefix(3)),
            searchQueries: Array(cleanQueries.prefix(8)),
            localKeywords: fallback.localKeywords,
            usedExternalAI: true
        )
    }
}

public final class SmartPromptPlaylistService: @unchecked Sendable {
    public static let apiKeySecretName = "smart_playlist.openai_api_key"
    public static let baseURLDefaultsKey = "com.hjz101.music.smartPlaylist.openaiBaseURL"
    public static let modelDefaultsKey = "com.hjz101.music.smartPlaylist.openaiModel"

    private let secretStore: any SecretStore
    private let httpClient: any HTTPBridgeClient

    public init(
        secretStore: any SecretStore,
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient()
    ) {
        self.secretStore = secretStore
        self.httpClient = httpClient
    }

    public func buildPlan(prompt: String, useExternalAI: Bool) async -> SmartPlaylistPlan {
        let localPlan = SmartPlaylistIntentParser.parse(prompt)
        guard useExternalAI,
              let apiKey = (try? secretStore.get(forKey: Self.apiKeySecretName))?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty else {
            return localPlan
        }
        let baseURLRaw = (UserDefaults.standard.string(forKey: Self.baseURLDefaultsKey) ?? "https://api.openai.com/v1")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let model = (UserDefaults.standard.string(forKey: Self.modelDefaultsKey) ?? "gpt-4o-mini")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let endpointStr = baseURLRaw.hasSuffix("/") ? "\(baseURLRaw)chat/completions" : "\(baseURLRaw)/chat/completions"
        guard let url = URL(string: endpointStr) else { return localPlan }

        let systemPrompt = "你是音乐策展人。根据用户场景/情绪，返回严格 JSON：{\"playlistName\":\"简短中文歌单名\",\"moodTags\":[\"标签1\",\"标签2\"],\"queries\":[\"歌手 歌名\",...]}，返回 6~8 条具体好听且易搜索的曲目关键词，不要输出其他解释。"
        let payload: [String: Any] = [
            "model": model.isEmpty ? "gpt-4o-mini" : model,
            "temperature": 0.7,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": prompt]
            ]
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return localPlan }
        let req = HTTPBridgeRequest(
            url: url,
            method: "POST",
            headers: [
                "Authorization": "Bearer \(apiKey)",
                "Content-Type": "application/json"
            ],
            body: body,
            timeoutSeconds: 20
        )
        guard let resp = try? await httpClient.send(req),
              (200..<300).contains(resp.statusCode),
              let json = try? JSONSerialization.jsonObject(with: Data(resp.body.utf8)) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String,
              let aiPlan = SmartPlaylistIntentParser.parseExternalAIJSON(content, fallbackPrompt: prompt) else {
            return localPlan
        }
        return aiPlan
    }
}
