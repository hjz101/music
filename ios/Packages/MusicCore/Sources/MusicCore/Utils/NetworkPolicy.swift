import Foundation
import Network
import Observation

public struct DataSaverSettings: Codable, Equatable, Sendable {
    /// Maximum streaming quality allowed on cellular networks (`nil` = unlimited).
    public var cellularQualityCap: AudioQuality?
    public var wifiOnlyDownloads: Bool

    public init(
        cellularQualityCap: AudioQuality? = .q320k,
        wifiOnlyDownloads: Bool = false
    ) {
        self.cellularQualityCap = cellularQualityCap
        self.wifiOnlyDownloads = wifiOnlyDownloads
    }

    public func effectiveQuality(preferred: AudioQuality, isCellular: Bool) -> AudioQuality {
        guard isCellular, let cap = cellularQualityCap else { return preferred }
        return min(preferred, cap)
    }

    public func allowsDownload(isCellular: Bool) -> Bool {
        !wifiOnlyDownloads || !isCellular
    }
}

@Observable
@MainActor
public final class NetworkMonitor {
    public private(set) var isConnected: Bool = false
    public private(set) var isUnmeteredWiFi = false
    public private(set) var isCellular: Bool = false
    public var onNetworkChanged: (@MainActor (_ isConnected: Bool, _ isCellular: Bool) -> Void)?

    private let monitor: NWPathMonitor
    private let queue = DispatchQueue(label: "com.hjz101.music.network.monitor")

    public init() {
        self.monitor = NWPathMonitor()
        Self.installPathHandler(on: monitor, owner: self)
        monitor.start(queue: queue)
    }

    private nonisolated static func installPathHandler(on monitor: NWPathMonitor, owner: NetworkMonitor) {
        monitor.pathUpdateHandler = { [weak owner] path in
            let connected = (path.status == .satisfied)
            let cellular = path.usesInterfaceType(.cellular) || path.isExpensive
            let wifi = connected && path.usesInterfaceType(.wifi) && !cellular
            Task { @MainActor [weak owner] in
                guard let owner else { return }
                let changed = (owner.isConnected != connected) || (owner.isCellular != cellular) || owner.isUnmeteredWiFi != wifi
                owner.isUnmeteredWiFi = wifi
                owner.isConnected = connected
                owner.isCellular = cellular
                if changed {
                    owner.onNetworkChanged?(connected, cellular)
                }
            }
        }
    }

    deinit {
        monitor.cancel()
    }
}

public struct ScreenAwakePolicy: Equatable, Sendable {
    public var isSceneActive: Bool
    public var keepAwakeOnNowPlaying: Bool
    public var isNowPlayingVisible: Bool
    public var isDrivingModeActive: Bool

    public init(
        isSceneActive: Bool = false,
        keepAwakeOnNowPlaying: Bool = false,
        isNowPlayingVisible: Bool = false,
        isDrivingModeActive: Bool = false
    ) {
        self.isSceneActive = isSceneActive
        self.keepAwakeOnNowPlaying = keepAwakeOnNowPlaying
        self.isNowPlayingVisible = isNowPlayingVisible
        self.isDrivingModeActive = isDrivingModeActive
    }

    /// Screen idle timer is disabled only while the app is foreground-active and either Driving Mode is active
    /// or the user enabled Keep Screen Awake on the Now Playing screen.
    public var shouldDisableIdleTimer: Bool {
        guard isSceneActive else { return false }
        return isDrivingModeActive || (keepAwakeOnNowPlaying && isNowPlayingVisible)
    }
}
