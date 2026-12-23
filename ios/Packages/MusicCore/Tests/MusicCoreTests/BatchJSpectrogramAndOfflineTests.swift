import Foundation
import Testing
@testable import MusicCore

@Suite("Batch J: Spectrogram & Offline Playlist Sync")
struct BatchJSpectrogramAndOfflineTests {
    @Test("Low sample rates, silence and an ambiguous M4A container cannot establish a transcode")
    func inconclusiveSpectra() {
        let full = [Double](repeating: -40, count: 1024)
        let silent = [Double](repeating: -120, count: 1024)
        for (bins, rate, ext) in [(full, 24000.0, "wav"), (silent, 44100, "flac"), (full, 48000, "m4a")] {
            let result = AudioSpectrogramAnalyzer.evaluateSpectrum(avgSpectrumDB: bins, sampleRate: rate, fileExtension: ext)
            #expect(result.verdict == .inconclusive)
        }
        let mp3 = AudioSpectrogramAnalyzer.evaluateSpectrum(avgSpectrumDB: full, sampleRate: 24000, fileExtension: "mp3")
        #expect(mp3.verdict == .lossySource)
        let aac = AudioSpectrogramAnalyzer.evaluateSpectrum(
            avgSpectrumDB: full, sampleRate: 48000, fileExtension: "m4a", codec: "AAC"
        )
        let alac = AudioSpectrogramAnalyzer.evaluateSpectrum(
            avgSpectrumDB: full, sampleRate: 48000, fileExtension: "m4a", codec: "ALAC"
        )
        #expect(aac.verdict == .lossySource)
        #expect(alac.verdict == .hiResAuthentic)
    }

    @Test("AudioSpectrogramAnalyzer distinguishes true CD/Hi-Res lossless from brickwalled fake lossless")
    func evaluateSpectrogramVerdicts() {
        // 44.1 kHz (Nyquist 22.05 kHz), 1024 bins (~21.5 Hz/bin)
        var trueCD = [Double](repeating: -40.0, count: 1024)
        for k in 980..<1024 { trueCD[k] = -70.0 } // rolls off near 21.1 kHz
        let cdEval = AudioSpectrogramAnalyzer.evaluateSpectrum(avgSpectrumDB: trueCD, sampleRate: 44100, fileExtension: "flac")
        #expect(cdEval.verdict == .cdLosslessAuthentic)
        #expect(cdEval.cutoffHz >= 19500)

        // Fake lossless transcoded from 128k MP3 (brickwall cut at 16 kHz)
        var fake128 = [Double](repeating: -40.0, count: 1024)
        let cutBin = Int((16000.0 / 22050.0) * 1024.0)
        for k in cutBin..<1024 { fake128[k] = -100.0 }
        let fakeEval = AudioSpectrogramAnalyzer.evaluateSpectrum(avgSpectrumDB: fake128, sampleRate: 44100, fileExtension: "flac")
        #expect(fakeEval.verdict == .suspectedLowBitrateTranscode)
        #expect(fakeEval.cutoffHz <= 16500)

        // Hi-Res 96 kHz (Nyquist 48 kHz) extending to 28 kHz
        var hiRes = [Double](repeating: -38.0, count: 1024)
        let hiCut = Int((28000.0 / 48000.0) * 1024.0)
        for k in hiCut..<1024 { hiRes[k] = -98.0 }
        let hiEval = AudioSpectrogramAnalyzer.evaluateSpectrum(avgSpectrumDB: hiRes, sampleRate: 96000, fileExtension: "flac")
        #expect(hiEval.verdict == .hiResAuthentic)
        #expect(hiEval.cutoffHz >= 22000)
    }

    @Test("PlaylistOfflineSyncStore persists playlist IDs and storage limit")
    @MainActor
    func offlineSyncStorePersistence() {
        let suite = "test.offlineSync.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = PlaylistOfflineSyncStore(defaults: defaults)
        store.setAutoOffline(true, for: "pl-1")
        store.maxDownloadStorageMB = 2048

        let reloaded = PlaylistOfflineSyncStore(defaults: defaults)
        #expect(reloaded.isAutoOfflineEnabled(for: "pl-1"))
        #expect(reloaded.maxDownloadStorageMB == 2048)
        #expect(reloaded.maxDownloadBytes == Int64(2048) * 1024 * 1024)
    }
}
