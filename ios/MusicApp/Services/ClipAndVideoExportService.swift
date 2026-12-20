import Foundation
import AVFoundation
import CoreGraphics
import UIKit
import MusicCore

enum ClipExportError: LocalizedError {
    case invalidRange
    case exportFailed(String)
    case audioTrackMissing

    var errorDescription: String? {
        switch self {
        case .invalidRange: return "裁剪区间无效，请确保结束时间大于开始时间"
        case .exportFailed(let msg): return "导出失败：\(msg)"
        case .audioTrackMissing: return "未能读取到音轨数据"
        }
    }
}

enum ClipAndVideoExportService {
    /// Exports a trimmed audio clip (.m4a or .m4r ringtone, clamped <= 40s for ringtones).
    static func exportAudioClip(
        from sourceURL: URL,
        title: String,
        startTime: TimeInterval,
        endTime: TimeInterval,
        asRingtone: Bool
    ) async throws -> URL {
        let clampedEnd = asRingtone ? min(endTime, startTime + 40.0) : endTime
        guard clampedEnd - startTime >= 1.0 else { throw ClipExportError.invalidRange }

        let asset = AVURLAsset(url: sourceURL)
        let safeTitle = sanitizeFileName(title)
        let ext = asRingtone ? "m4r" : "m4a"
        let tempM4A = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeTitle)-\(Int(Date().timeIntervalSince1970)).m4a")
        let finalURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeTitle)-\(Int(Date().timeIntervalSince1970)).\(ext)")
        try? FileManager.default.removeItem(at: tempM4A)
        try? FileManager.default.removeItem(at: finalURL)

        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw ClipExportError.exportFailed("无法创建音频导出会话")
        }
        let startCM = CMTime(seconds: max(0, startTime), preferredTimescale: 600)
        let durCM = CMTime(seconds: clampedEnd - startTime, preferredTimescale: 600)
        session.timeRange = CMTimeRange(start: startCM, duration: durCM)

        try await session.export(to: tempM4A, as: .m4a)
        if asRingtone {
            try FileManager.default.moveItem(at: tempM4A, to: finalURL)
            return finalURL
        }
        return tempM4A
    }

    /// Renders a 720x1280 24fps vertical MP4 lyric video muxed with the trimmed audio clip.
    static func exportLyricVideo(
        audioURL: URL,
        track: Track,
        artwork: UIImage?,
        lyrics: LyricDocument?,
        startTime: TimeInterval,
        endTime: TimeInterval,
        accentColor: UIColor,
        onProgress: (@MainActor (Double) -> Void)? = nil
    ) async throws -> URL {
        let clipDuration = min(60.0, endTime - startTime)
        guard clipDuration >= 2.0 else { throw ClipExportError.invalidRange }

        let width = 720
        let height = 1280
        let fps: Int32 = 24
        let totalFrames = max(1, Int((clipDuration * Double(fps)).rounded()))

        let safeTitle = sanitizeFileName(track.title)
        let videoOnlyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeTitle)-video-\(Int(Date().timeIntervalSince1970)).mp4")
        let finalURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeTitle)-clip-\(Int(Date().timeIntervalSince1970)).mp4")
        try? FileManager.default.removeItem(at: videoOnlyURL)
        try? FileManager.default.removeItem(at: finalURL)

        let writer = try AVAssetWriter(outputURL: videoOnlyURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 3_500_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        guard writer.canAdd(videoInput) else {
            throw ClipExportError.exportFailed("无法初始化视频编码器")
        }
        writer.add(videoInput)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let renderedBackground = makeBackgroundImage(artwork: artwork, accent: accentColor, size: CGSize(width: width, height: height))

        for frameIdx in 0..<totalFrames {
            try Task.checkCancellation()
            while !videoInput.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            let localTime = Double(frameIdx) / Double(fps)
            let songTime = startTime + localTime
            let progress = min(1.0, max(0.0, localTime / clipDuration))

            guard let pool = adaptor.pixelBufferPool else {
                throw ClipExportError.exportFailed("像素缓冲池不可用")
            }
            var pixelBufferOut: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBufferOut)
            guard let pixelBuffer = pixelBufferOut else {
                throw ClipExportError.exportFailed("帧缓冲分配失败")
            }

            drawFrame(
                into: pixelBuffer,
                width: width,
                height: height,
                background: renderedBackground,
                artwork: artwork,
                track: track,
                lyrics: lyrics,
                songTime: songTime,
                progress: progress,
                accentColor: accentColor
            )

            let pts = CMTime(value: CMTimeValue(frameIdx), timescale: fps)
            adaptor.append(pixelBuffer, withPresentationTime: pts)

            if frameIdx % 8 == 0, let onProgress {
                let p = Double(frameIdx) / Double(totalFrames) * 0.8
                await onProgress(p)
            }
        }

        videoInput.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed {
            throw ClipExportError.exportFailed(writer.error?.localizedDescription ?? "视频写入未完成")
        }

        // Mux rendered video with trimmed audio
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: videoOnlyURL)
        let audioAsset = AVURLAsset(url: audioURL)

        let vTracks = try await videoAsset.loadTracks(withMediaType: .video)
        let aTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        guard let vTrack = vTracks.first else {
            throw ClipExportError.exportFailed("视频轨缺失")
        }
        guard let aTrack = aTracks.first else {
            throw ClipExportError.audioTrackMissing
        }

        let videoDuration = try await videoAsset.load(.duration)
        let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        try compVideo?.insertTimeRange(CMTimeRange(start: .zero, duration: videoDuration), of: vTrack, at: .zero)

        let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        let audioStart = CMTime(seconds: max(0, startTime), preferredTimescale: 600)
        let audioDur = CMTime(seconds: clipDuration, preferredTimescale: 600)
        try compAudio?.insertTimeRange(CMTimeRange(start: audioStart, duration: audioDur), of: aTrack, at: .zero)

        guard let exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw ClipExportError.exportFailed("音视频合流会话初始化失败")
        }
        try await exportSession.export(to: finalURL, as: .mp4)
        try? FileManager.default.removeItem(at: videoOnlyURL)
        if let onProgress { await onProgress(1.0) }
        return finalURL
    }

    private static func makeBackgroundImage(artwork: UIImage?, accent: UIColor, size: CGSize) -> CGImage? {
        let renderer = UIGraphicsImageRenderer(size: size)
        let img = renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            let colors = [
                accent.withAlphaComponent(0.75).cgColor,
                UIColor(red: 0.08, green: 0.09, blue: 0.14, alpha: 1).cgColor,
                UIColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1).cgColor
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1]) {
                ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            if let artwork {
                ctx.cgContext.saveGState()
                ctx.cgContext.setAlpha(0.22)
                let scale = max(size.width / max(1, artwork.size.width), size.height / max(1, artwork.size.height))
                let drawW = artwork.size.width * scale
                let drawH = artwork.size.height * scale
                artwork.draw(in: CGRect(x: (size.width - drawW) / 2, y: (size.height - drawH) / 2, width: drawW, height: drawH))
                ctx.cgContext.restoreGState()
            }
            UIColor.black.withAlphaComponent(0.45).setFill()
            ctx.fill(rect)
        }
        return img.cgImage
    }

    private static func drawFrame(
        into pixelBuffer: CVPixelBuffer,
        width: Int,
        height: Int,
        background: CGImage?,
        artwork: UIImage?,
        track: Track,
        lyrics: LyricDocument?,
        songTime: TimeInterval,
        progress: Double,
        accentColor: UIColor
    ) {
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let cgCtx = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return }

        // Flip coordinates so UIKit/NSAttributedString draws upright
        cgCtx.translateBy(x: 0, y: CGFloat(height))
        cgCtx.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(cgCtx)
        defer { UIGraphicsPopContext() }

        let size = CGSize(width: width, height: height)
        if let background {
            cgCtx.saveGState()
            cgCtx.translateBy(x: 0, y: CGFloat(height))
            cgCtx.scaleBy(x: 1, y: -1)
            cgCtx.draw(background, in: CGRect(origin: .zero, size: size))
            cgCtx.restoreGState()
        } else {
            UIColor(red: 0.07, green: 0.08, blue: 0.12, alpha: 1).setFill()
            cgCtx.fill(CGRect(origin: .zero, size: size))
        }

        // Cover art card
        let coverSize: CGFloat = 340
        let coverRect = CGRect(x: (CGFloat(width) - coverSize) / 2, y: 150, width: coverSize, height: coverSize)
        let coverPath = UIBezierPath(roundedRect: coverRect, cornerRadius: 34)
        cgCtx.saveGState()
        coverPath.addClip()
        if let artwork {
            artwork.draw(in: coverRect)
        } else {
            accentColor.withAlphaComponent(0.35).setFill()
            coverPath.fill()
        }
        cgCtx.restoreGState()
        UIColor.white.withAlphaComponent(0.22).setStroke()
        coverPath.lineWidth = 2
        coverPath.stroke()

        // Title & artist
        let centerPara = NSMutableParagraphStyle()
        centerPara.alignment = .center
        centerPara.lineBreakMode = .byTruncatingTail

        let titleAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 38, weight: .bold),
            .foregroundColor: UIColor.white,
            .paragraphStyle: centerPara
        ]
        (track.title as NSString).draw(in: CGRect(x: 48, y: 530, width: CGFloat(width) - 96, height: 54), withAttributes: titleAttr)

        let artistAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 24, weight: .medium),
            .foregroundColor: UIColor.white.withAlphaComponent(0.72),
            .paragraphStyle: centerPara
        ]
        (track.artist as NSString).draw(in: CGRect(x: 48, y: 590, width: CGFloat(width) - 96, height: 36), withAttributes: artistAttr)

        // Scrolling lyrics (prev / current / next)
        if let doc = lyrics, !doc.lines.isEmpty {
            let activeIdx = doc.activeLineIndex(at: songTime) ?? 0
            let lyricBoxTop: CGFloat = 690
            let slots: [(offset: Int, y: CGFloat, fontSize: CGFloat, alpha: CGFloat, weight: UIFont.Weight)] = [
                (-1, lyricBoxTop, 25, 0.42, .medium),
                (0, lyricBoxTop + 68, 34, 1.0, .bold),
                (1, lyricBoxTop + 178, 25, 0.48, .medium),
                (2, lyricBoxTop + 236, 22, 0.28, .regular)
            ]
            for slot in slots {
                let idx = activeIdx + slot.offset
                guard doc.lines.indices.contains(idx) else { continue }
                let line = doc.lines[idx]
                let para = NSMutableParagraphStyle()
                para.alignment = .center
                para.lineBreakMode = .byWordWrapping
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: slot.fontSize, weight: slot.weight),
                    .foregroundColor: slot.offset == 0 ? UIColor.white : UIColor.white.withAlphaComponent(slot.alpha),
                    .paragraphStyle: para
                ]
                (line.text as NSString).draw(
                    in: CGRect(x: 52, y: slot.y, width: CGFloat(width) - 104, height: slot.offset == 0 ? 96 : 56),
                    withAttributes: attrs
                )
                if slot.offset == 0, let trans = line.translation, !trans.isEmpty {
                    let tAttrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 22, weight: .regular),
                        .foregroundColor: UIColor.white.withAlphaComponent(0.75),
                        .paragraphStyle: para
                    ]
                    (trans as NSString).draw(
                        in: CGRect(x: 52, y: slot.y + 52, width: CGFloat(width) - 104, height: 44),
                        withAttributes: tAttrs
                    )
                }
            }
        }

        // Progress bar + watermark
        let barRect = CGRect(x: 72, y: CGFloat(height) - 140, width: CGFloat(width) - 144, height: 8)
        UIColor.white.withAlphaComponent(0.22).setFill()
        UIBezierPath(roundedRect: barRect, cornerRadius: 4).fill()
        let fillRect = CGRect(x: barRect.minX, y: barRect.minY, width: barRect.width * CGFloat(progress), height: barRect.height)
        UIColor.white.setFill()
        UIBezierPath(roundedRect: fillRect, cornerRadius: 4).fill()

        let brandAttr: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 20, weight: .semibold),
            .foregroundColor: UIColor.white.withAlphaComponent(0.55),
            .paragraphStyle: centerPara
        ]
        ("欣然音乐 · 歌词片段" as NSString).draw(in: CGRect(x: 48, y: CGFloat(height) - 94, width: CGFloat(width) - 96, height: 32), withAttributes: brandAttr)
    }

    private static func sanitizeFileName(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = raw.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "clip" : String(cleaned.prefix(40))
    }
}
