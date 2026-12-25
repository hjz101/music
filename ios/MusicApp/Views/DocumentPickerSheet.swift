import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum LocalDocumentPickerMode: String, Identifiable {
    case audioFiles
    case folder
    case pluginScripts
    case pluginFolder
    case backupJSON
    case lrcFiles
    case m3uFiles
    case fontFiles

    var id: String { rawValue }

    /// Read-once imports use `asCopy: true` so iOS downloads iCloud placeholders and copies
    /// files out of third-party/read-only providers without open-in-place failures.
    /// Folders and local audio tracks keep `asCopy: false` to preserve security-scoped bookmarks.
    var opensAsCopy: Bool {
        switch self {
        case .audioFiles, .folder, .pluginFolder:
            return false
        case .pluginScripts, .backupJSON, .lrcFiles, .m3uFiles, .fontFiles:
            return true
        }
    }

    var allowsMultipleSelection: Bool {
        switch self {
        case .audioFiles, .pluginScripts:
            return true
        case .folder, .pluginFolder, .backupJSON, .lrcFiles, .m3uFiles, .fontFiles:
            return false
        }
    }

    var contentTypes: [UTType] {
        switch self {
        case .audioFiles:
            var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff]
            for ext in ["flac", "alac", "aac", "m4a", "aif", "opus", "ogg", "wv", "ape", "m4b", "dsf", "dff"] {
                if let ut = UTType(filenameExtension: ext), !types.contains(ut) {
                    types.append(ut)
                }
            }
            return types
        case .folder, .pluginFolder:
            return [.folder]
        case .pluginScripts:
            // Include `.data` so `.js` files from Safari/WeChat/QQ with generic/dynamic UTIs remain selectable
            // while `.folder` (which conforms to `.directory`, not `.data`) stays browsable.
            var types: [UTType] = [.javaScript, .sourceCode, .plainText, .json, .data]
            if let js = UTType(filenameExtension: "js"), !types.contains(js) {
                types.insert(js, at: 0)
            }
            return types
        case .backupJSON:
            return [.json, .plainText, .data]
        case .lrcFiles:
            var types: [UTType] = [.plainText, .data]
            if let lrc = UTType(filenameExtension: "lrc"), !types.contains(lrc) {
                types.insert(lrc, at: 0)
            }
            return types
        case .m3uFiles:
            var types: [UTType] = [.plainText, .data]
            for ext in ["m3u8", "m3u"] {
                if let ut = UTType(filenameExtension: ext), !types.contains(ut) {
                    types.insert(ut, at: 0)
                }
            }
            return types
        case .fontFiles:
            var types: [UTType] = [.font, .data]
            for ext in ["ttf", "otf", "ttc"] {
                if let ut = UTType(filenameExtension: ext), !types.contains(ut) {
                    types.insert(ut, at: 0)
                }
            }
            return types
        }
    }
}

/// Presents `UIDocumentPickerViewController` directly on the topmost UIKit view controller.
/// Embedding `UIDocumentPickerViewController` inside a SwiftUI `.sheet` as a child VC breaks
/// open-button dismissal and delegate delivery on iOS 18+/26+.
@MainActor
final class DocumentPickerPresenter: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    static let shared = DocumentPickerPresenter()

    private var activeOnPicked: (([URL]) -> Void)?
    private var activeOnCancelled: (() -> Void)?
    private weak var activePicker: UIDocumentPickerViewController?

    func present(
        mode: LocalDocumentPickerMode,
        onPicked: @escaping ([URL]) -> Void,
        onCancelled: (() -> Void)? = nil
    ) {
        present(mode: mode, retriesRemaining: 6, onPicked: onPicked, onCancelled: onCancelled)
    }

    private func present(
        mode: LocalDocumentPickerMode,
        retriesRemaining: Int,
        onPicked: @escaping ([URL]) -> Void,
        onCancelled: (() -> Void)?
    ) {
        if let existing = activePicker, existing.presentingViewController != nil, !existing.isBeingDismissed {
            return
        }
        guard let host = Self.topmostViewController() else {
            onCancelled?()
            return
        }
        // Wait for a dismissing toolbar Menu / alert / sheet to finish so UIKit does not drop presentation.
        if let dismissing = host.presentedViewController, dismissing.isBeingDismissed {
            if let coordinator = dismissing.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                    Task { @MainActor in
                        self?.present(mode: mode, retriesRemaining: max(0, retriesRemaining - 1), onPicked: onPicked, onCancelled: onCancelled)
                    }
                }
                return
            }
            if retriesRemaining > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.present(mode: mode, retriesRemaining: retriesRemaining - 1, onPicked: onPicked, onCancelled: onCancelled)
                }
                return
            }
        }

        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: mode.contentTypes,
            asCopy: mode.opensAsCopy
        )
        picker.allowsMultipleSelection = mode.allowsMultipleSelection
        picker.shouldShowFileExtensions = true
        picker.delegate = self
        picker.presentationController?.delegate = self

        activeOnPicked = onPicked
        activeOnCancelled = onCancelled
        activePicker = picker

        host.present(picker, animated: true)
    }

    static func cleanupTemporaryCopyIfNeeded(_ url: URL) {
        let tmpRoot = FileManager.default.temporaryDirectory
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path
        let candidate = url
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path
        let prefix = tmpRoot.hasSuffix("/") ? tmpRoot : tmpRoot + "/"
        if candidate.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func topmostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
            ?? scenes.first
        let window = activeScene?.windows.first(where: \.isKeyWindow)
            ?? activeScene?.windows.first
        guard var vc = window?.rootViewController else { return nil }
        while let presented = vc.presentedViewController, !presented.isBeingDismissed {
            vc = presented
        }
        return vc
    }

    nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        MainActor.assumeIsolated {
            guard self.activePicker == nil || self.activePicker === controller else { return }
            let handler = self.activeOnPicked
            self.activeOnPicked = nil
            self.activeOnCancelled = nil
            self.activePicker = nil
            handler?(urls)
        }
    }

    nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        MainActor.assumeIsolated {
            guard self.activePicker == nil || self.activePicker === controller else { return }
            let handler = self.activeOnCancelled
            self.activeOnPicked = nil
            self.activeOnCancelled = nil
            self.activePicker = nil
            handler?()
        }
    }

    nonisolated func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        MainActor.assumeIsolated {
            guard self.activePicker == nil || self.activePicker === presentationController.presentedViewController else { return }
            let handler = self.activeOnCancelled
            self.activeOnPicked = nil
            self.activeOnCancelled = nil
            self.activePicker = nil
            handler?()
        }
    }
}
