import Foundation
import SwiftData
import Testing
@testable import MusicCore

@Suite("M7 Review Regression Tests")
struct M7ReviewRegressionTests {
    @Test("EqualizerDSP joint stereo metering prevents right-channel clipping, respects preamp headroom, skips mono balance, and survives NaN/Inf")
    func equalizerDSPHardening() {
        // 1. Asymmetric stereo: Left quiet (0.05), Right loud (0.85) + +6dB preamp + loudness ON -> Right MUST stay <= 0.99
        let hotSettings = EqualizerSettings(
            isEnabled: true,
            preset: .flat,
            preampGainDB: 6.0,
            loudnessNormalizationEnabled: true
        )
        let stereoDSP = EqualizerDSP(sampleRate: 44100, settings: hotSettings, channelCount: 2)
        var left = (0..<1024).map { i in Float(0.05) * sin(Float(i) * 2 * .pi * 440 / 44100) }
        var right = (0..<1024).map { i in Float(0.85) * sin(Float(i) * 2 * .pi * 440 / 44100) }
        left.withUnsafeMutableBufferPointer { lBuf in
            right.withUnsafeMutableBufferPointer { rBuf in
                stereoDSP.processStereoPair(left: lBuf.baseAddress!, right: rBuf.baseAddress!, count: 1024)
            }
        }
        let maxRight = right.map(abs).max() ?? 0
        #expect(maxRight <= 0.99)
        #expect(right.allSatisfy { $0.isFinite })

        // 2. NaN / Inf poisoning recovery
        var poisonedLeft: [Float] = [.infinity, -.infinity, .nan, 0.2]
        var poisonedRight: [Float] = [0.2, .nan, 0.2, 0.2]
        poisonedLeft.withUnsafeMutableBufferPointer { lBuf in
            poisonedRight.withUnsafeMutableBufferPointer { rBuf in
                stereoDSP.processStereoPair(left: lBuf.baseAddress!, right: rBuf.baseAddress!, count: 4)
            }
        }
        #expect(poisonedLeft.allSatisfy { $0.isFinite })
        #expect(poisonedRight.allSatisfy { $0.isFinite })
        // Subsequent valid block remains finite and non-zero
        var nextL = Array(repeating: Float(0.15), count: 256)
        var nextR = Array(repeating: Float(0.15), count: 256)
        nextL.withUnsafeMutableBufferPointer { lBuf in
            nextR.withUnsafeMutableBufferPointer { rBuf in
                stereoDSP.processStereoPair(left: lBuf.baseAddress!, right: rBuf.baseAddress!, count: 256)
            }
        }
        #expect(nextL.allSatisfy { $0.isFinite && $0 > 0.01 })

        // 3. Mono track must NOT be muted when stereo balance is panned hard right (+1.0)
        let panRight = EqualizerSettings(isEnabled: true, preset: .flat, balance: 1.0)
        let monoDSP = EqualizerDSP(sampleRate: 44100, settings: panRight, channelCount: 1)
        var mono: [Float] = [0.5, -0.5, 0.25, -0.25]
        mono.withUnsafeMutableBufferPointer { buf in
            monoDSP.process(channel: 0, samples: buf.baseAddress!, count: buf.count)
        }
        #expect(abs(mono[0] - 0.5) < 0.001)
    }

    @Test("LibraryStore.removeTrack(at:fromPlaylist:) deletes only the specified duplicate slot")
    @MainActor
    func playlistRemoveSingleDuplicateSlot() throws {
        let schema = Schema([
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self
        ])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let store = LibraryStore(modelContext: container.mainContext)

        let dup = Track(id: "d1", sourceId: "p1", sourceKind: .plugin, title: "Dup", artist: "A")
        let other = Track(id: "d2", sourceId: "p1", sourceKind: .plugin, title: "Other", artist: "B")
        store.importPlaylist(name: "DupTest", tracks: [dup, other, dup])
        let pid = try #require(store.playlists.first?.playlistId)

        store.removeTrack(at: 2, fromPlaylist: pid)
        let remaining = store.playlists.first?.decodedTracks().map(\.id)
        #expect(remaining == ["d1", "d2"])
    }
}
