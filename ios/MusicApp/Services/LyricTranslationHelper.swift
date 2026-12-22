import Foundation
import SwiftUI
import MusicCore
#if canImport(Translation)
import Translation
#endif

enum LyricTranslationHelper {
    /// Returns true if the document has lyrics that look non-Chinese and lack translations.
    static func needsChineseTranslation(_ document: LyricDocument?) -> Bool {
        guard let document, !document.lines.isEmpty else { return false }
        if document.hasTranslation { return false }

        var nonChineseChars = 0
        var chineseChars = 0
        for line in document.lines.prefix(30) {
            for scalar in line.text.unicodeScalars {
                let v = scalar.value
                if (0x4E00...0x9FFF).contains(v) {
                    chineseChars += 1
                } else if (0x0041...0x007A).contains(v)
                            || (0x3040...0x30FF).contains(v)
                            || (0xAC00...0xD7AF).contains(v) {
                    nonChineseChars += 1
                }
            }
        }
        return nonChineseChars >= 12 && nonChineseChars > chineseChars * 2
    }

    /// Merges translated strings back into a new LyricDocument preserving timestamps and word timings.
    static func applyingTranslations(_ map: [Int: String], to document: LyricDocument) -> LyricDocument {
        let newLines = document.lines.enumerated().map { idx, line -> LyricLine in
            let translated = map[idx]?.trimmingCharacters(in: .whitespacesAndNewlines)
            return LyricLine(
                id: line.id,
                time: line.time,
                text: line.text,
                translation: (translated?.isEmpty == false) ? translated : line.translation,
                segments: line.segments,
                alignment: line.alignment
            )
        }
        return LyricDocument(
            lines: newLines,
            offsetMilliseconds: document.offsetMilliseconds,
            isSynced: document.isSynced,
            rawLyric: document.rawLyric
        )
    }
}

struct LyricAutoTranslateModifier: ViewModifier {
    let document: LyricDocument?
    @Binding var triggerToken: Int
    @Binding var isTranslating: Bool
    @Binding var translationError: String?
    let onTranslated: (LyricDocument) -> Void

    #if canImport(Translation)
    @State private var config: TranslationSession.Configuration?
    #endif

    func body(content: Content) -> some View {
        #if canImport(Translation)
        content
            .onChange(of: triggerToken) { _, newValue in
                guard newValue > 0, document != nil else { return }
                isTranslating = true
                translationError = nil
                if config == nil {
                    config = TranslationSession.Configuration(
                        source: nil,
                        target: Locale.Language(identifier: "zh-Hans")
                    )
                } else {
                    config?.invalidate()
                }
            }
            .translationTask(config) { @Sendable session in
                let doc = await MainActor.run { self.document }
                guard let doc else {
                    await MainActor.run { isTranslating = false }
                    return
                }
                let requests: [TranslationSession.Request] = doc.lines.enumerated().compactMap { idx, line in
                    let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return nil }
                    return TranslationSession.Request(sourceText: trimmed, clientIdentifier: String(idx))
                }
                guard !requests.isEmpty else {
                    await MainActor.run { isTranslating = false }
                    return
                }
                do {
                    let responses = try await session.translations(from: requests)
                    var map: [Int: String] = [:]
                    for resp in responses {
                        if let idStr = resp.clientIdentifier, let idx = Int(idStr) {
                            map[idx] = resp.targetText
                        }
                    }
                    let merged = LyricTranslationHelper.applyingTranslations(map, to: doc)
                    await MainActor.run {
                        isTranslating = false
                        onTranslated(merged)
                    }
                } catch {
                    await MainActor.run {
                        isTranslating = false
                        translationError = "系统翻译暂不可用（请先在系统弹窗下载对应语言包）：\(error.localizedDescription)"
                    }
                }
            }
        #else
        content
        #endif
    }
}
