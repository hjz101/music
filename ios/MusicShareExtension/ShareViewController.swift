import MusicWidgetShared
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
final class ShareViewController: UIViewController {
    private var statusMessage = "正在解析分享内容..."
    private var hostingController: UIHostingController<ShareStatusView>?
    private var didStartProcessing = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let host = UIHostingController(rootView: ShareStatusView(message: statusMessage, isDone: false) { [weak self] in
            self?.finishExtension()
        })
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
        hostingController = host
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didStartProcessing else { return }
        didStartProcessing = true
        Task { @MainActor [weak self] in
            await self?.processSharedItems()
        }
    }

    private func updateUI(message: String, isDone: Bool) {
        statusMessage = message
        hostingController?.rootView = ShareStatusView(message: message, isDone: isDone) { [weak self] in
            self?.finishExtension()
        }
    }

    private func processSharedItems() async {
        let inputItems = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        var importedCount = 0
        var fallbackURL: URL?

        for extItem in inputItems {
            let providers = extItem.attachments ?? []
            for provider in providers {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
                   let fileURL = await loadURL(from: provider, typeIdentifier: UTType.fileURL.identifier),
                   fileURL.isFileURL {
                    if SharedImportInbox.enqueueSharedFile(from: fileURL) != nil {
                        importedCount += 1
                    }
                    continue
                }

                if provider.hasItemConformingToTypeIdentifier(UTType.audio.identifier),
                   let fileURL = await loadFileRepresentationCopy(from: provider, typeIdentifier: UTType.audio.identifier) {
                    if SharedImportInbox.enqueueSharedFile(from: fileURL) != nil {
                        importedCount += 1
                    }
                    try? FileManager.default.removeItem(at: fileURL)
                    continue
                }

                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let url = await loadURL(from: provider, typeIdentifier: UTType.url.identifier),
                   SharedImportInbox.isSafeHTTPURL(url) {
                    if SharedImportInbox.enqueueSharedURL(url) != nil {
                        importedCount += 1
                    } else if fallbackURL == nil {
                        fallbackURL = url
                    }
                    continue
                }

                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let text = await loadText(from: provider),
                   let extracted = SharedImportInbox.extractFirstHTTPURL(from: text) {
                    if SharedImportInbox.enqueueSharedURL(extracted, sharedText: text) != nil {
                        importedCount += 1
                    } else if fallbackURL == nil {
                        fallbackURL = extracted
                    }
                    continue
                }
            }
        }

        if importedCount > 0 || fallbackURL != nil {
            let targetDeepLink = WidgetDeepLink.shareImportURL(sharedURL: importedCount > 0 ? nil : fallbackURL)
            updateUI(
                message: importedCount > 0 ? "已导入 \(importedCount) 项，正在打开 Music..." : "已识别链接，正在打开 Music...",
                isDone: true
            )
            openContainingApp(url: targetDeepLink)
            try? await Task.sleep(nanoseconds: 450_000_000)
            finishExtension()
        } else {
            updateUI(message: "未识别到支持的音频、.js 音源、.lrc 歌词或音乐链接", isDone: true)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            finishExtension()
        }
    }

    private func loadURL(from provider: NSItemProvider, typeIdentifier: String) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let data = item as? Data, let str = String(data: data, encoding: .utf8), let url = URL(string: str) {
                    continuation.resume(returning: url)
                } else if let str = item as? String, let url = URL(string: str) {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func loadText(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                if let text = item as? String {
                    continuation.resume(returning: text)
                } else if let data = item as? Data, let text = String(data: data, encoding: .utf8) {
                    continuation.resume(returning: text)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func loadFileRepresentationCopy(from provider: NSItemProvider, typeIdentifier: String) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
                guard let url else {
                    continuation.resume(returning: nil)
                    return
                }
                let tempCopy = FileManager.default.temporaryDirectory
                    .appendingPathComponent("share-\(UUID().uuidString)-\(url.lastPathComponent)")
                do {
                    try FileManager.default.copyItem(at: url, to: tempCopy)
                    continuation.resume(returning: tempCopy)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func openContainingApp(url: URL) {
        var responder: UIResponder? = self
        while let current = responder {
            if let app = current as? UIApplication {
                app.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
        extensionContext?.open(url, completionHandler: nil)
    }

    private func finishExtension() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}

private struct ShareStatusView: View {
    let message: String
    let isDone: Bool
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
                .ignoresSafeArea()
                .onTapGesture {
                    if isDone { onDismiss() }
                }

            VStack(spacing: 14) {
                if isDone {
                    Image(systemName: "music.note.house.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.tint)
                } else {
                    ProgressView()
                        .controlSize(.large)
                }

                Text(message)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.primary)

                if isDone {
                    Button("完成") {
                        onDismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 22)
            .frame(maxWidth: 280)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 24, y: 12)
        }
    }
}
