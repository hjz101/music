import AVFoundation
import AVKit
import CoreMedia
import CoreVideo
import MusicCore
import Observation
import SwiftUI
import UIKit

/// Floating desktop/background lyrics powered by `AVPictureInPictureController` + `AVSampleBufferDisplayLayer`.
/// Renders lyric text frames into lightweight `CVPixelBuffer`s only when active text or progress changes.
@Observable
@MainActor
final class LyricsPiPController: NSObject {
    private(set) var isSupported: Bool = AVPictureInPictureController.isPictureInPictureSupported()
    private(set) var isActive: Bool = false
    private(set) var lastError: String?

    let displayLayer: AVSampleBufferDisplayLayer = {
        let layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = UIColor(red: 0.08, green: 0.09, blue: 0.13, alpha: 1).cgColor
        return layer
    }()

    private var pipController: AVPictureInPictureController?
    private weak var playerService: AudioPlayerService?
    private var refreshTimer: Timer?
    private var lastFrameFingerprint: String?
    private var renderSize = CGSize(width: 640, height: 180)
    private var lyricOffsetSeconds: Double = 0

    func configure(playerService: AudioPlayerService) {
        self.playerService = playerService
        guard isSupported, pipController == nil else { return }
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = false
        controller.requiresLinearPlayback = false
        self.pipController = controller
    }

    func updateLyricOffset(_ offset: Double) {
        lyricOffsetSeconds = offset
        if isActive {
            renderCurrentFrame(force: true)
        }
    }

    func toggle() {
        guard isSupported else {
            lastError = "当前设备不支持画中画"
            return
        }
        guard let pipController else { return }
        if pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        } else {
            lastError = nil
            // AVSampleBufferDisplayLayer must hold at least one valid video frame before starting PiP.
            renderCurrentFrame(force: true)
            pipController.startPictureInPicture()
        }
    }

    func stop() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        if pipController?.isPictureInPictureActive == true {
            pipController?.stopPictureInPicture()
        }
        isActive = false
    }

    func notifyPlaybackStateChanged() {
        pipController?.invalidatePlaybackState()
        if isActive {
            renderCurrentFrame(force: false)
        }
    }

    // MARK: - Frame Rendering

    private func startRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.renderCurrentFrame(force: false)
            }
        }
    }

    private func renderCurrentFrame(force: Bool) {
        guard let player = playerService else { return }
        let track = player.currentTrack
        let titleLine = track.map { "\($0.title) · \($0.artist)" } ?? "未在播放"
        let displayModeRaw = UserDefaults.standard.string(forKey: "com.hjz101.music.lyricDisplayMode")
            ?? LyricDisplayMode.bilingual.rawValue
        let displayMode = LyricDisplayMode(rawValue: displayModeRaw) ?? .bilingual

        var primaryText = track?.title ?? "等待播放音乐"
        var secondaryText = track?.artist ?? ""

        if let doc = player.lyrics, !doc.lines.isEmpty {
            if let idx = doc.activeLineIndex(at: player.currentTime, extraOffsetSeconds: lyricOffsetSeconds),
               doc.lines.indices.contains(idx) {
                let current = doc.lines[idx]
                let formatted = displayMode.formattedLines(for: current)
                primaryText = formatted.primary
                if let trans = formatted.secondary, !trans.isEmpty {
                    secondaryText = trans
                } else if idx + 1 < doc.lines.count {
                    secondaryText = doc.lines[idx + 1].text
                } else {
                    secondaryText = ""
                }
            } else if let first = doc.lines.first {
                primaryText = first.text
                secondaryText = doc.lines.count > 1 ? doc.lines[1].text : ""
            }
        }

        let duration = max(1.0, player.duration)
        let progress = max(0.0, min(1.0, player.currentTime / duration))
        let progressBucket = Int((progress * 100).rounded())
        let isPlaying = player.status == .playing
        let fingerprint = "\(titleLine)|\(primaryText)|\(secondaryText)|\(progressBucket)|\(isPlaying)"
        if !force && fingerprint == lastFrameFingerprint {
            return
        }
        lastFrameFingerprint = fingerprint

        if displayLayer.sampleBufferRenderer.status == .failed {
            displayLayer.sampleBufferRenderer.flush()
        }
        guard let sampleBuffer = Self.makeLyricSampleBuffer(
            size: renderSize,
            header: titleLine,
            primary: primaryText,
            secondary: secondaryText,
            progress: progress,
            isPlaying: isPlaying
        ) else {
            return
        }
        displayLayer.sampleBufferRenderer.enqueue(sampleBuffer)
    }

    private static func makeLyricSampleBuffer(
        size: CGSize,
        header: String,
        primary: String,
        secondary: String,
        progress: Double,
        isPlaying: Bool
    ) -> CMSampleBuffer? {
        let width = max(320, Int(size.width.rounded()))
        let height = max(120, Int(size.height.rounded()))

        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:]
        ]
        guard CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        ) == kCVReturnSuccess, let pixelBuffer else {
            return nil
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        // Flip to UIKit top-left coordinates for crisp NSAttributedString drawing.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        UIColor(red: 0.08, green: 0.09, blue: 0.14, alpha: 1.0).setFill()
        ctx.fill(bounds)

        // Subtle header caption
        let centerStyle = NSMutableParagraphStyle()
        centerStyle.alignment = .center
        centerStyle.lineBreakMode = .byTruncatingTail

        let headerAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 16, weight: .medium),
            .foregroundColor: UIColor(white: 0.72, alpha: 0.85),
            .paragraphStyle: centerStyle
        ]
        let statusDot = isPlaying ? "♪ " : "⏸ "
        (statusDot + header as NSString).draw(
            in: CGRect(x: 24, y: 14, width: CGFloat(width - 48), height: 22),
            withAttributes: headerAttrs
        )

        // Primary lyric line
        let primaryStyle = NSMutableParagraphStyle()
        primaryStyle.alignment = .center
        primaryStyle.lineBreakMode = .byTruncatingTail
        let primaryAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 30, weight: .bold),
            .foregroundColor: UIColor.white,
            .paragraphStyle: primaryStyle
        ]
        (primary as NSString).draw(
            in: CGRect(x: 24, y: 46, width: CGFloat(width - 48), height: 74),
            withAttributes: primaryAttrs
        )

        // Secondary lyric / translation line
        if !secondary.isEmpty {
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 19, weight: .medium),
                .foregroundColor: UIColor(red: 0.62, green: 0.82, blue: 1.0, alpha: 0.92),
                .paragraphStyle: centerStyle
            ]
            (secondary as NSString).draw(
                in: CGRect(x: 24, y: CGFloat(height - 52), width: CGFloat(width - 48), height: 28),
                withAttributes: subAttrs
            )
        }

        // Bottom thin progress track
        let barRect = CGRect(x: 24, y: CGFloat(height - 14), width: CGFloat(width - 48), height: 4)
        UIColor(white: 1.0, alpha: 0.18).setFill()
        UIBezierPath(roundedRect: barRect, cornerRadius: 2).fill()

        let filledWidth = max(4, barRect.width * CGFloat(progress))
        let fillRect = CGRect(x: barRect.minX, y: barRect.minY, width: filledWidth, height: barRect.height)
        UIColor(red: 0.36, green: 0.72, blue: 1.0, alpha: 1.0).setFill()
        UIBezierPath(roundedRect: fillRect, cornerRadius: 2).fill()

        var formatDesc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDesc
        ) == noErr, let formatDesc else {
            return nil
        }

        let now = CMTimeMakeWithSeconds(CACurrentMediaTime(), preferredTimescale: 600)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 2),
            presentationTimeStamp: now,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: formatDesc,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sampleBuffer else {
            return nil
        }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return sampleBuffer
    }
}

extension LyricsPiPController: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isActive = true
            self.startRefreshTimer()
            self.renderCurrentFrame(force: true)
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.refreshTimer?.invalidate()
            self.refreshTimer = nil
            self.isActive = false
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        Task { @MainActor [weak self] in
            self?.isActive = false
            self?.lastError = "启动画中画失败：\(error.localizedDescription)"
        }
    }
}

extension LyricsPiPController: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        setPlaying playing: Bool
    ) {
        Task { @MainActor [weak self] in
            guard let player = self?.playerService else { return }
            if playing && player.status != .playing {
                player.togglePlayPause()
            } else if !playing && player.status == .playing {
                player.pause()
            }
            self?.notifyPlaybackStateChanged()
        }
    }

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: CMTime(seconds: 3600, preferredTimescale: 600))
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        MainActor.assumeIsolated {
            playerService?.status != .playing
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {
        Task { @MainActor [weak self] in
            guard let self, newRenderSize.width > 0, newRenderSize.height > 0 else { return }
            self.renderSize = CGSize(
                width: min(960, max(360, Int(newRenderSize.width))),
                height: min(400, max(140, Int(newRenderSize.height)))
            )
            self.renderCurrentFrame(force: true)
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        let delta = skipInterval.seconds
        MainActor.assumeIsolated {
            if let player = self.playerService, delta.isFinite {
                player.seek(to: max(0, player.currentTime + delta))
            }
        }
        completionHandler()
    }
}

/// Invisible 1×1 host view mounted in `RootTabView` so the `AVSampleBufferDisplayLayer` stays attached to the window hierarchy.
struct LyricsPiPHostView: UIViewRepresentable {
    let controller: LyricsPiPController

    final class HostUIView: UIView {
        weak var displayLayer: AVSampleBufferDisplayLayer?

        override func layoutSubviews() {
            super.layoutSubviews()
            displayLayer?.frame = bounds
        }
    }

    func makeUIView(context: Context) -> HostUIView {
        let view = HostUIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.isUserInteractionEnabled = false
        view.alpha = 0.01
        controller.displayLayer.frame = view.bounds
        view.layer.addSublayer(controller.displayLayer)
        view.displayLayer = controller.displayLayer
        return view
    }

    func updateUIView(_ uiView: HostUIView, context: Context) {
        if controller.displayLayer.superlayer !== uiView.layer {
            controller.displayLayer.removeFromSuperlayer()
            uiView.layer.addSublayer(controller.displayLayer)
        }
        controller.displayLayer.frame = uiView.bounds
    }
}
