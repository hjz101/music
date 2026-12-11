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
    public private(set) var isConnected: Bool = true
    public private(set) var isCellular: Bool = false
    public var onNetworkChanged: (@MainActor (_ isConnected: Bool, _ isCellular: Bool) -> Void)?

    private let monitor: NWPathMonitor
    private let queue = DispatchQueue(label: "com.hjz101.music.network.monitor")

    public init() {
        self.monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = (path.status == .satisfied)
            let cellular = path.usesInterfaceType(.cellular) || path.isExpensive
            Task { @MainActor [weak self] in
                guard let self else { return }
                let changed = (self.isConnected != connected) || (self.isCellular != cellular)
                self.isConnected = connected
                self.isCellular = cellular
                if changed {
                    self.onNetworkChanged?(connected, cellular)
                }
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}
