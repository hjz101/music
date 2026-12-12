import AVFoundation
import AVKit
import CoreMedia
import CoreVideo
import MusicCore
import Observation
import os
import SwiftUI
import UIKit

/// Floating desktop/background lyrics powered by `AVPictureInPictureController` + `AVSampleBufferDisplayLayer`.
/// Hosts the 1×1 display layer directly on the active `UIWindow` so `.fullScreenCover` never detaches it,
/// mirrors playback state via `OSAllocatedUnfairLock` for off-main AVKit delegate safety,
/// and observes `isPictureInPicturePossible` before starting PiP.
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

    private let playbackPausedLock = OSAllocatedUnfairLock(initialState: true)
    private var pipController: AVPictureInPictureController?
    @ObservationIgnored private nonisolated(unsafe) var possibleObservation: NSKeyValueObservation?
    private weak var playerService: AudioPlayerService?
    @ObservationIgnored private nonisolated(unsafe) var refreshTimer: Timer?
    private var pendingStartTask: Task<Void, Never>?
    private var wantsStartWhenPossible = false
    private var lastFrameFingerprint: String?
    private var lastPTS: CMTime = .invalid
    private var renderSize = CGSize(width: 640, height: 180)
    private var lyricOffsetSeconds: Double = 0
    private var windowHostView: UIView?

    deinit {
        refreshTimer?.invalidate()
        possibleObservation?.invalidate()
    }

    func configure(playerService: AudioPlayerService) {
        self.playerService = playerService
        syncPausedLock()
        guard isSupported, pipController == nil else { return }

        ensureAttachedToActiveWindow()
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = false
        controller.requiresLinearPlayback = false
        self.pipController = controller

        possibleObservation = Self.makePossibleObservation(for: controller, owner: self)
    }

    private nonisolated static func makePossibleObservation(
        for controller: AVPictureInPictureController,
        owner: LyricsPiPController
    ) -> NSKeyValueObservation {
        controller.observe(\.isPictureInPicturePossible, options: [.new]) { [weak owner] ctrl, _ in
            let possible = ctrl.isPictureInPicturePossible
            Task { @MainActor [weak owner] in
                guard let owner, possible, owner.wantsStartWhenPossible else { return }
                owner.wantsStartWhenPossible = false
                owner.pendingStartTask?.cancel()
                owner.pendingStartTask = nil
                owner.renderCurrentFrame(force: true)
                owner.pipController?.startPictureInPicture()
            }
        }
    }

    func ensureAttachedToActiveWindow() {
        guard let window = Self.findActiveKeyWindow() else { return }
        if let host = windowHostView {
            if host.superview !== window {
                host.removeFromSuperview()
                window.addSubview(host)
            }
            displayLayer.frame = host.bounds
            if displayLayer.superlayer !== host.layer {
                displayLayer.removeFromSuperlayer()
                host.layer.addSublayer(displayLayer)
            }
            return
        }
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        host.isUserInteractionEnabled = false
        host.alpha = 0.01
        host.backgroundColor = .clear
        displayLayer.frame = host.bounds
        host.layer.addSublayer(displayLayer)
        window.addSubview(host)
        windowHostView = host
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
        ensureAttachedToActiveWindow()
        guard let pipController else {
            lastError = "画中画控制器尚未就绪，请稍后重试"
            return
        }
        if pipController.isPictureInPictureActive {
            wantsStartWhenPossible = false
            pendingStartTask?.cancel()
            pendingStartTask = nil
            pipController.stopPictureInPicture()
        } else {
            lastError = nil
            renderCurrentFrame(force: true)
            if pipController.isPictureInPicturePossible {
                pipController.startPictureInPicture()
            } else {
                wantsStartWhenPossible = true
                pendingStartTask?.cancel()
                pendingStartTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    guard let self, !Task.isCancelled, self.wantsStartWhenPossible else { return }
                    self.wantsStartWhenPossible = false
                    if self.pipController?.isPictureInPicturePossible == true {
                        self.renderCurrentFrame(force: true)
                        self.pipController?.startPictureInPicture()
                    } else {
                        self.lastError = "当前系统未允许开启画中画，请检查系统设置中的「自动开启画中画」权限"
                    }
                }
            }
        }
    }

    func stop() {
        wantsStartWhenPossible = false
        pendingStartTask?.cancel()
        pendingStartTask = nil
        refreshTimer?.invalidate()
        refreshTimer = nil
        if pipController?.isPictureInPictureActive == true {
            pipController?.stopPictureInPicture()
        }
        isActive = false
    }

    func notifyPlaybackStateChanged() {
        syncPausedLock()
        pipController?.invalidatePlaybackState()
        if isActive {
            renderCurrentFrame(force: false)
        }
    }

    private func syncPausedLock() {
        let paused = (playerService?.status != .playing)
        playbackPausedLock.withLock { $0 = paused }
    }

    // MARK: - Frame Rendering

    private func startRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Self.makeRefreshTimer(owner: self)
    }

    private nonisolated static func makeRefreshTimer(owner: LyricsPiPController) -> Timer {
        Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak owner] _ in
            Task { @MainActor [weak owner] in
                owner?.renderCurrentFrame(force: false)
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

        let renderer = displayLayer.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            renderer.flush()
        }

        let nowPTS = CMTimeMakeWithSeconds(CACurrentMediaTime(), preferredTimescale: 600)
        let pts: CMTime
        if lastPTS.isValid && CMTimeCompare(nowPTS, lastPTS) <= 0 {
            pts = CMTimeAdd(lastPTS, CMTime(value: 1, timescale: 600))
        } else {
            pts = nowPTS
        }
        lastPTS = pts

        guard let sampleBuffer = Self.makeLyricSampleBuffer(
            size: renderSize,
            pts: pts,
            header: titleLine,
            primary: primaryText,
            secondary: secondaryText,
            progress: progress,
            isPlaying: isPlaying
        ) else {
            return
        }
        renderer.enqueue(sampleBuffer)
    }

    private static func makeLyricSampleBuffer(
        size: CGSize,
        pts: CMTime,
        header: String,
        primary: String,
        secondary: String,
        progress: Double,
        isPlaying: Bool
    ) -> CMSampleBuffer? {
        let width = max(320, Int(size.width.rounded()))
        let height = max(140, Int(size.height.rounded()))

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

        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }

        let w = CGFloat(width)
        let h = CGFloat(height)
        UIColor(red: 0.08, green: 0.09, blue: 0.14, alpha: 1.0).setFill()
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        // Proportional non-overlapping vertical bands for compact (140pt) through large (400pt) PiP sizes.
        let padX: CGFloat = max(18, w * 0.04)
        let contentW = w - padX * 2
        let headerH = max(18, h * 0.14)
        let headerY = max(8, h * 0.06)
        let barH: CGFloat = 4
        let barY = h - max(10, h * 0.07)
        let subH: CGFloat = secondary.isEmpty ? 0 : max(22, h * 0.19)
        let subY = barY - subH - 6
        let primaryY = headerY + headerH + 4
        let primaryH = max(28, (secondary.isEmpty ? (barY - 8) : (subY - 4)) - primaryY)

        let centerStyle = NSMutableParagraphStyle()
        centerStyle.alignment = .center
        centerStyle.lineBreakMode = .byTruncatingTail

        let headerAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: max(12, min(18, h * 0.09)), weight: .medium),
            .foregroundColor: UIColor(white: 0.72, alpha: 0.85),
            .paragraphStyle: centerStyle
        ]
        let statusDot = isPlaying ? "♪ " : "⏸ "
        (statusDot + header as NSString).draw(
            in: CGRect(x: padX, y: headerY, width: contentW, height: headerH),
            withAttributes: headerAttrs
        )

        let primaryFontSize = max(18, min(32, primaryH * 0.44))
        let primaryAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: primaryFontSize, weight: .bold),
            .foregroundColor: UIColor.white,
            .paragraphStyle: centerStyle
        ]
        (primary as NSString).draw(
            in: CGRect(x: padX, y: primaryY, width: contentW, height: primaryH),
            withAttributes: primaryAttrs
        )

        if !secondary.isEmpty {
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: max(13, min(20, subH * 0.68)), weight: .medium),
                .foregroundColor: UIColor(red: 0.62, green: 0.82, blue: 1.0, alpha: 0.92),
                .paragraphStyle: centerStyle
            ]
            (secondary as NSString).draw(
                in: CGRect(x: padX, y: subY, width: contentW, height: subH),
                withAttributes: subAttrs
            )
        }

        let barRect = CGRect(x: padX, y: barY, width: contentW, height: barH)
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

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 2),
            presentationTimeStamp: pts,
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

    private static func findActiveKeyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes where scene.activationState == .foregroundActive {
            if let key = scene.windows.first(where: \.isKeyWindow) {
                return key
            }
            if let first = scene.windows.first {
                return first
            }
        }
        return scenes.first?.windows.first
    }
}

extension LyricsPiPController: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.wantsStartWhenPossible = false
            self.pendingStartTask?.cancel()
            self.pendingStartTask = nil
            self.isActive = true
            self.lastError = nil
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
            self?.wantsStartWhenPossible = false
            self?.pendingStartTask?.cancel()
            self?.pendingStartTask = nil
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
        // Lock-backed state is safe regardless of which queue AVKit invokes this delegate on.
        playbackPausedLock.withLock { $0 }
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
        nonisolated(unsafe) let done = completionHandler
        Task { @MainActor [weak self] in
            if let player = self?.playerService, delta.isFinite {
                player.seek(to: max(0, player.currentTime + delta))
            }
            done()
        }
    }
}
