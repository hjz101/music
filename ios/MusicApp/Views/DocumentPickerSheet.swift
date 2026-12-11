import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum LocalDocumentPickerMode: String, Identifiable {
    case audioFiles
    case folder
    case pluginScripts
    case backupJSON
    case lrcFiles
    case m3uFiles

    var id: String { rawValue }
}

/// Native UIKit document picker wrapper avoiding SwiftUI's dual `.fileImporter` presentation bugs on iOS.
struct DocumentPickerSheet: UIViewControllerRepresentable {
    let mode: LocalDocumentPickerMode
    let onPicked: ([URL]) -> Void
    let onCancelled: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPicked: onPicked, onCancelled: onCancelled)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let contentTypes: [UTType]
        switch mode {
        case .audioFiles:
            var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff]
            for ext in ["flac", "alac", "aac", "m4a", "aif"] {
                if let ut = UTType(filenameExtension: ext), !types.contains(ut) {
                    types.append(ut)
                }
            }
            contentTypes = types
        case .folder:
            contentTypes = [.folder]
        case .pluginScripts:
            var types: [UTType] = [.javaScript, .sourceCode, .plainText, .json]
            if let js = UTType(filenameExtension: "js"), !types.contains(js) {
                types.append(js)
            }
            contentTypes = types
        case .backupJSON:
            contentTypes = [.json]
        case .lrcFiles:
            var types: [UTType] = [.plainText]
            if let lrc = UTType(filenameExtension: "lrc"), !types.contains(lrc) {
                types.insert(lrc, at: 0)
            }
            contentTypes = types
        case .m3uFiles:
            var types: [UTType] = [.plainText]
            for ext in ["m3u8", "m3u"] {
                if let ut = UTType(filenameExtension: ext), !types.contains(ut) {
                    types.insert(ut, at: 0)
                }
            }
            contentTypes = types
        }

        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: false)
        picker.allowsMultipleSelection = (mode != .folder && mode != .backupJSON && mode != .lrcFiles && mode != .m3uFiles)
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPicked: ([URL]) -> Void
        let onCancelled: () -> Void

        init(onPicked: @escaping ([URL]) -> Void, onCancelled: @escaping () -> Void) {
            self.onPicked = onPicked
            self.onCancelled = onCancelled
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPicked(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancelled()
        }
    }
}
