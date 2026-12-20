import Foundation
import Observation

public enum DiscoverSectionKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case featuredCharts
    case quickPills
    case dailyRoam
    case freshTracks
    case discoverPlaylists
    case horizontalCharts
    case newAlbums
    case hotArtists
    case hotSearch
    case smartPlaylists

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .featuredCharts: return "精选双榜单卡片"
        case .quickPills: return "快捷入口胶囊栏"
        case .dailyRoam: return "每日 30 首与私人漫游"
        case .freshTracks: return "今天听点新鲜的"
        case .discoverPlaylists: return "发现歌单与标签筛选"
        case .horizontalCharts: return "横向热门榜单"
        case .newAlbums: return "新专速递 / 专辑榜"
        case .hotArtists: return "热门歌手"
        case .hotSearch: return "实时热搜词"
        case .smartPlaylists: return "智能曲库歌单"
        }
    }
}

public enum NowPlayingToolKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case sleepTimer
    case equalizer
    case abLoop
    case driving
    case inspector
    case comments
    case mv
    case recognition
    case clipExport
    case dlna
    case syncRoom
    case karaoke
    case toggleLyrics

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sleepTimer: return "定时关闭"
        case .equalizer: return "均衡器"
        case .abLoop: return "A-B 复读"
        case .driving: return "驾驶模式"
        case .inspector: return "歌曲详情"
        case .comments: return "精彩热评"
        case .mv: return "观看 MV"
        case .recognition: return "听歌识曲"
        case .clipExport: return "裁剪 / 视频"
        case .dlna: return "DLNA 投屏"
        case .syncRoom: return "一起听"
        case .karaoke: return "伴奏跟唱"
        case .toggleLyrics: return "切回歌曲 / 歌词"
        }
    }
}

public struct UILayoutPreferences: Codable, Equatable, Sendable {
    public var discoverOrder: [DiscoverSectionKind]
    public var hiddenDiscoverSections: Set<DiscoverSectionKind>
    public var hiddenPlayerTools: Set<NowPlayingToolKind>

    public init(
        discoverOrder: [DiscoverSectionKind] = DiscoverSectionKind.allCases,
        hiddenDiscoverSections: Set<DiscoverSectionKind> = [],
        hiddenPlayerTools: Set<NowPlayingToolKind> = []
    ) {
        self.discoverOrder = Self.normalizedOrder(discoverOrder)
        self.hiddenDiscoverSections = hiddenDiscoverSections
        self.hiddenPlayerTools = hiddenPlayerTools
    }

    public static func normalizedOrder(_ raw: [DiscoverSectionKind]) -> [DiscoverSectionKind] {
        var result: [DiscoverSectionKind] = []
        var seen = Set<DiscoverSectionKind>()
        for item in raw where seen.insert(item).inserted {
            result.append(item)
        }
        for item in DiscoverSectionKind.allCases where seen.insert(item).inserted {
            result.append(item)
        }
        return result
    }

    public static var minimalistPreset: UILayoutPreferences {
        UILayoutPreferences(
            discoverOrder: DiscoverSectionKind.allCases,
            hiddenDiscoverSections: [.horizontalCharts, .newAlbums, .hotArtists, .hotSearch],
            hiddenPlayerTools: [.abLoop, .driving, .dlna, .syncRoom, .karaoke]
        )
    }
}

@Observable
@MainActor
public final class UILayoutCustomizationStore {
    public private(set) var preferences: UILayoutPreferences

    private let defaults: UserDefaults
    private let storageKey: String

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "com.hjz101.music.uiLayoutPreferences.v1"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(UILayoutPreferences.self, from: data) {
            self.preferences = UILayoutPreferences(
                discoverOrder: decoded.discoverOrder,
                hiddenDiscoverSections: decoded.hiddenDiscoverSections,
                hiddenPlayerTools: decoded.hiddenPlayerTools
            )
        } else {
            self.preferences = UILayoutPreferences()
        }
    }

    public var visibleDiscoverSections: [DiscoverSectionKind] {
        preferences.discoverOrder.filter { !preferences.hiddenDiscoverSections.contains($0) }
    }

    public func isDiscoverSectionVisible(_ kind: DiscoverSectionKind) -> Bool {
        !preferences.hiddenDiscoverSections.contains(kind)
    }

    public func setDiscoverSection(_ kind: DiscoverSectionKind, visible: Bool) {
        var next = preferences
        if visible {
            next.hiddenDiscoverSections.remove(kind)
        } else {
            next.hiddenDiscoverSections.insert(kind)
        }
        apply(next)
    }

    public func moveDiscoverSections(fromOffsets source: IndexSet, toOffset destination: Int) {
        var next = preferences
        var arr = next.discoverOrder
        let moving = source.compactMap { arr.indices.contains($0) ? arr[$0] : nil }
        let adjusted = destination - source.filter { $0 < destination }.count
        for idx in source.sorted(by: >) where arr.indices.contains(idx) {
            arr.remove(at: idx)
        }
        let target = max(0, min(adjusted, arr.count))
        arr.insert(contentsOf: moving, at: target)
        next.discoverOrder = UILayoutPreferences.normalizedOrder(arr)
        apply(next)
    }

    public func isPlayerToolVisible(_ kind: NowPlayingToolKind) -> Bool {
        !preferences.hiddenPlayerTools.contains(kind)
    }

    public func setPlayerTool(_ kind: NowPlayingToolKind, visible: Bool) {
        var next = preferences
        if visible {
            next.hiddenPlayerTools.remove(kind)
        } else {
            next.hiddenPlayerTools.insert(kind)
        }
        apply(next)
    }

    public func applyMinimalistPreset() {
        apply(.minimalistPreset)
    }

    public func resetDefaults() {
        apply(UILayoutPreferences())
    }

    private func apply(_ next: UILayoutPreferences) {
        preferences = next
        if let data = try? JSONEncoder().encode(next) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
