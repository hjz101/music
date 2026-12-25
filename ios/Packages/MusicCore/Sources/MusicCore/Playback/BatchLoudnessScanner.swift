import Foundation

/// Single scannable audio track input for batch library / album LUFS analysis.
public struct BatchLoudnessInputItem: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let albumName: String
    public let fileURL: URL?

    public init(
        id: String,
        title: String,
        artist: String,
        albumName: String?,
        fileURL: URL?
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        let trimmedAlbum = albumName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.albumName = trimmedAlbum.isEmpty ? "未知专辑" : trimmedAlbum
        self.fileURL = fileURL
    }
}

/// Measured track loudness entry within an album batch scan result.
public struct BatchTrackLoudnessResult: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let measurement: LoudnessMeasurement

    public init(id: String, title: String, artist: String, measurement: LoudnessMeasurement) {
        self.id = id
        self.title = title
        self.artist = artist
        self.measurement = measurement
    }

    public func trackGainDB(
        targetLUFS: Double = LoudnessSettings.defaultTargetLUFS,
        preventClipping: Bool = true
    ) -> Double {
        measurement.gainDB(forTargetLUFS: targetLUFS, preventClipping: preventClipping)
    }
}

/// Energy-averaged album LUFS & peak summary produced by `BatchLoudnessScanner`.
public struct BatchAlbumLoudnessResult: Codable, Equatable, Identifiable, Sendable {
    public var id: String { albumKey }
    public let albumKey: String
    public let albumName: String
    public let artistSummary: String
    public let trackCount: Int
    public let scannedTrackCount: Int
    public let albumMeasurement: LoudnessMeasurement
    public let tracks: [BatchTrackLoudnessResult]

    public init(
        albumKey: String,
        albumName: String,
        artistSummary: String,
        trackCount: Int,
        scannedTrackCount: Int,
        albumMeasurement: LoudnessMeasurement,
        tracks: [BatchTrackLoudnessResult]
    ) {
        self.albumKey = albumKey
        self.albumName = albumName
        self.artistSummary = artistSummary
        self.trackCount = trackCount
        self.scannedTrackCount = scannedTrackCount
        self.albumMeasurement = albumMeasurement
        self.tracks = tracks
    }

    public func albumGainDB(
        targetLUFS: Double = LoudnessSettings.defaultTargetLUFS,
        preventClipping: Bool = true
    ) -> Double {
        albumMeasurement.gainDB(forTargetLUFS: targetLUFS, preventClipping: preventClipping)
    }

    /// Standard ReplayGain 2.0 album gain referenced to -18 LUFS.
    public var replayGainAlbumDB: Double {
        ReplayGainInfo.standardReferenceLUFS - albumMeasurement.integratedLUFS
    }
}

/// Live progress snapshot emitted by `BatchLoudnessScanner`.
public struct BatchLoudnessProgress: Equatable, Sendable {
    public let completedCount: Int
    public let totalCount: Int
    public let failedCount: Int
    public let currentTitle: String
    public let currentAlbum: String
    public let isRunning: Bool
    public let isCancelled: Bool
    public let albumResults: [BatchAlbumLoudnessResult]

    public init(
        completedCount: Int = 0,
        totalCount: Int = 0,
        failedCount: Int = 0,
        currentTitle: String = "",
        currentAlbum: String = "",
        isRunning: Bool = false,
        isCancelled: Bool = false,
        albumResults: [BatchAlbumLoudnessResult] = []
    ) {
        self.completedCount = completedCount
        self.totalCount = totalCount
        self.failedCount = failedCount
        self.currentTitle = currentTitle
        self.currentAlbum = currentAlbum
        self.isRunning = isRunning
        self.isCancelled = isCancelled
        self.albumResults = albumResults
    }

    public var fractionCompleted: Double {
        guard totalCount > 0 else { return 0 }
        return min(1.0, max(0.0, Double(completedCount) / Double(totalCount)))
    }
}

/// Grouped album unit produced before scanning.
public struct BatchLoudnessAlbumGroup: Equatable, Sendable {
    public let albumKey: String
    public let albumName: String
    public let items: [BatchLoudnessInputItem]

    public init(albumKey: String, albumName: String, items: [BatchLoudnessInputItem]) {
        self.albumKey = albumKey
        self.albumName = albumName
        self.items = items
    }
}

/// Batch library / album ITU-R BS.1770 LUFS scanner that persists track and power-domain album gains into `LoudnessGainCache`.
public final class BatchLoudnessScanner: @unchecked Sendable {
    public let analyzer: LoudnessAnalyzer
    private let lock = NSLock()
    private var cancelledFlag = false

    public init(analyzer: LoudnessAnalyzer = .shared) {
        self.analyzer = analyzer
    }

    public func cancel() {
        lock.lock()
        cancelledFlag = true
        lock.unlock()
    }

    private func resetCancellation() {
        lock.lock()
        cancelledFlag = false
        lock.unlock()
    }

    private var isCancellationRequested: Bool {
        if Task.isCancelled { return true }
        lock.lock()
        defer { lock.unlock() }
        return cancelledFlag
    }

    public static func canonicalAlbumKey(albumName: String) -> String {
        let trimmed = albumName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = trimmed.isEmpty ? "未知专辑" : trimmed
        return "album::\(resolved.lowercased())"
    }

    /// Groups input tracks by normalized album name (sorted alphabetically for deterministic scanning).
    public static func groupByAlbum(_ items: [BatchLoudnessInputItem]) -> [BatchLoudnessAlbumGroup] {
        var buckets: [String: (name: String, items: [BatchLoudnessInputItem])] = [:]
        for item in items {
            let key = canonicalAlbumKey(albumName: item.albumName)
            if var existing = buckets[key] {
                existing.items.append(item)
                buckets[key] = existing
            } else {
                buckets[key] = (name: item.albumName, items: [item])
            }
        }
        return buckets
            .map { BatchLoudnessAlbumGroup(albumKey: $0.key, albumName: $0.value.name, items: $0.value.items) }
            .sorted { lhs, rhs in
                if lhs.albumName == "未知专辑" && rhs.albumName != "未知专辑" { return false }
                if rhs.albumName == "未知专辑" && lhs.albumName != "未知专辑" { return true }
                return lhs.albumName.localizedCaseInsensitiveCompare(rhs.albumName) == .orderedAscending
            }
    }

    /// Scans all `items` grouped by album using their embedded `fileURL`.
    @discardableResult
    public func scan(
        items: [BatchLoudnessInputItem],
        forceRescan: Bool = false,
        onProgress: (@Sendable (BatchLoudnessProgress) -> Void)? = nil
    ) async -> BatchLoudnessProgress {
        let analyzerRef = self.analyzer
        return await scan(
            items: items,
            forceRescan: forceRescan,
            measureItem: { item, force in
                guard let url = item.fileURL else { return nil }
                return try await analyzerRef.analyzeAndCache(
                    fileURL: url,
                    cacheKey: item.id,
                    forceRescan: force
                )
            },
            onProgress: onProgress
        )
    }

    /// Scans all `items` grouped by album using a custom async measurer (e.g., to open transient security-scoped local URLs).
    @discardableResult
    public func scan(
        items: [BatchLoudnessInputItem],
        forceRescan: Bool = false,
        measureItem: @escaping @Sendable (BatchLoudnessInputItem, Bool) async throws -> LoudnessMeasurement?,
        onProgress: (@Sendable (BatchLoudnessProgress) -> Void)? = nil
    ) async -> BatchLoudnessProgress {
        resetCancellation()
        let groups = Self.groupByAlbum(items)
        let totalCount = items.count
        var completedCount = 0
        var failedCount = 0
        var albumResults: [BatchAlbumLoudnessResult] = []
        var wasCancelled = false

        onProgress?(BatchLoudnessProgress(
            completedCount: 0,
            totalCount: totalCount,
            failedCount: 0,
            currentTitle: "",
            currentAlbum: groups.first?.albumName ?? "",
            isRunning: totalCount > 0,
            isCancelled: false,
            albumResults: []
        ))

        for group in groups {
            if isCancellationRequested {
                wasCancelled = true
                break
            }

            var trackResults: [BatchTrackLoudnessResult] = []
            var trackKeys: [String] = []

            for item in group.items {
                if isCancellationRequested {
                    wasCancelled = true
                    break
                }

                onProgress?(BatchLoudnessProgress(
                    completedCount: completedCount,
                    totalCount: totalCount,
                    failedCount: failedCount,
                    currentTitle: item.title,
                    currentAlbum: group.albumName,
                    isRunning: true,
                    isCancelled: false,
                    albumResults: albumResults
                ))

                do {
                    if let measured = try await measureItem(item, forceRescan) {
                        trackResults.append(BatchTrackLoudnessResult(
                            id: item.id,
                            title: item.title,
                            artist: item.artist,
                            measurement: measured
                        ))
                        trackKeys.append(item.id)
                    } else {
                        failedCount += 1
                    }
                } catch {
                    if error is CancellationError || isCancellationRequested {
                        wasCancelled = true
                        break
                    }
                    failedCount += 1
                }

                completedCount += 1
            }

            if !trackResults.isEmpty,
               let albumMeasurement = LoudnessAnalyzer.computeAlbumMeasurement(
                   trackMeasurements: trackResults.map(\.measurement)
               ) {
                analyzer.cache.storeAlbumMeasurement(
                    albumMeasurement,
                    forAlbumKey: group.albumKey,
                    trackKeys: trackKeys
                )
                let uniqueArtists = Array(Set(group.items.map(\.artist).filter { !$0.isEmpty })).sorted()
                let artistSummary: String = {
                    if uniqueArtists.isEmpty { return "未知歌手" }
                    if uniqueArtists.count == 1 { return uniqueArtists[0] }
                    if uniqueArtists.count <= 2 { return uniqueArtists.joined(separator: " / ") }
                    return "\(uniqueArtists[0]) 等 \(uniqueArtists.count) 位歌手"
                }()

                albumResults.append(BatchAlbumLoudnessResult(
                    albumKey: group.albumKey,
                    albumName: group.albumName,
                    artistSummary: artistSummary,
                    trackCount: group.items.count,
                    scannedTrackCount: trackResults.count,
                    albumMeasurement: albumMeasurement,
                    tracks: trackResults
                ))
            }

            onProgress?(BatchLoudnessProgress(
                completedCount: completedCount,
                totalCount: totalCount,
                failedCount: failedCount,
                currentTitle: "",
                currentAlbum: group.albumName,
                isRunning: !wasCancelled && completedCount < totalCount,
                isCancelled: wasCancelled,
                albumResults: albumResults
            ))

            if wasCancelled { break }
        }

        let finalProgress = BatchLoudnessProgress(
            completedCount: completedCount,
            totalCount: totalCount,
            failedCount: failedCount,
            currentTitle: "",
            currentAlbum: "",
            isRunning: false,
            isCancelled: wasCancelled,
            albumResults: albumResults
        )
        onProgress?(finalProgress)
        return finalProgress
    }
}
