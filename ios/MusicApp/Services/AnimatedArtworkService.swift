import Foundation
import MusicCore

@MainActor
final class AnimatedArtworkService {
    static let shared = AnimatedArtworkService()

    nonisolated private static let videoExtensions = ["mp4", "mov"]
    private static let payloadURLKeys = ["animatedArtworkURL", "motionCoverURL"]
    private static let localPathKeys = ["localFileURL", "fileURL", "filePath", "path"]

    private init() {}

    /// Resolves a playable animated artwork video URL for `track`, honoring user preferences,
    /// Low Power Mode, and Pure Offline Mode.
    func resolveAnimatedArtworkURL(
        for track: Track?,
        localFileURL: URL? = nil,
        experienceModes: AppExperienceModesStore = .shared,
        isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    ) -> URL? {
        guard experienceModes.shouldRenderAnimatedArtwork(isLowPowerMode: isLowPowerMode) else {
            return nil
        }
        guard let candidate = resolveRawAnimatedArtworkURL(for: track, localFileURL: localFileURL) else {
            return nil
        }
        if experienceModes.pureOfflineModeEnabled && !candidate.isFileURL {
            return nil
        }
        return candidate
    }

    /// Resolves animated artwork asynchronously, additionally inspecting `LocalLibraryManager`
    /// for sidecar `.mp4`/`.mov` files next to imported local audio tracks.
    func resolveAnimatedArtworkURL(
        for track: Track?,
        localFileURL: URL? = nil,
        localLibraryManager: LocalLibraryManager?,
        experienceModes: AppExperienceModesStore = .shared,
        isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    ) async -> URL? {
        guard experienceModes.shouldRenderAnimatedArtwork(isLowPowerMode: isLowPowerMode) else {
            return nil
        }
        if let direct = resolveAnimatedArtworkURL(
            for: track,
            localFileURL: localFileURL,
            experienceModes: experienceModes,
            isLowPowerMode: isLowPowerMode
        ) {
            return direct
        }
        guard let track, track.sourceKind == .local, let localLibraryManager else {
            return nil
        }
        let sidecar: URL? = try? await localLibraryManager.withTransientLocalURL(
            for: track,
            downloadIfNeeded: false
        ) { audioURL in
            Self.findSidecarVideo(near: audioURL)
        }
        return sidecar
    }

    /// Resolves the raw animated artwork URL without checking mode toggles.
    func resolveRawAnimatedArtworkURL(for track: Track?, localFileURL: URL? = nil) -> URL? {
        guard let track else { return nil }

        if let payload = track.rawPayload {
            for key in Self.payloadURLKeys {
                if let raw = payload[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !raw.isEmpty,
                   let parsed = parseValidVideoURL(raw) {
                    return parsed
                }
            }
        }

        if let localFileURL, let sidecar = Self.findSidecarVideo(near: localFileURL) {
            return sidecar
        }

        if track.sourceKind == .local, let payload = track.rawPayload {
            for key in Self.localPathKeys {
                guard let raw = payload[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !raw.isEmpty else {
                    continue
                }
                let audioURL: URL
                if raw.hasPrefix("file://"), let parsed = URL(string: raw) {
                    audioURL = parsed
                } else {
                    audioURL = URL(fileURLWithPath: raw)
                }
                if let sidecar = Self.findSidecarVideo(near: audioURL) {
                    return sidecar
                }
            }
        }

        return nil
    }

    private func parseValidVideoURL(_ raw: String) -> URL? {
        if raw.hasPrefix("/") {
            let fileURL = URL(fileURLWithPath: raw)
            return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
        }
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased() else {
            return nil
        }
        if scheme == "file" {
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        if scheme == "https" || scheme == "http" {
            return url
        }
        return nil
    }

    nonisolated static func findSidecarVideo(near audioFileURL: URL) -> URL? {
        guard audioFileURL.isFileURL else { return nil }
        let fm = FileManager.default
        let baseWithoutExt = audioFileURL.deletingPathExtension()
        for ext in videoExtensions {
            let exactSidecar = baseWithoutExt.appendingPathExtension(ext)
            if fm.fileExists(atPath: exactSidecar.path) {
                return exactSidecar
            }
        }
        let directory = audioFileURL.deletingLastPathComponent()
        for ext in videoExtensions {
            let coverSidecar = directory.appendingPathComponent("cover").appendingPathExtension(ext)
            if fm.fileExists(atPath: coverSidecar.path) {
                return coverSidecar
            }
        }
        return nil
    }
}
