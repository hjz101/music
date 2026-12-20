import MusicCore
import SwiftUI

/// Settings sheet for configuring ListenBrainz & Last.fm scrobbling and flushing offline queues.
struct ScrobbleSettingsSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var lbTokenDraft = ""
    @State private var lfmApiKeyDraft = ""
    @State private var lfmApiSecretDraft = ""
    @State private var lfmSessionKeyDraft = ""
    @State private var isFlushing = false
    @State private var noticeMessage: String?

    var body: some View {
        let scrobbler = env.scrobbleService
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.14)

                Form {
                    if let noticeMessage {
                        Section {
                            Text(noticeMessage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentPrimary)
                        }
                    }

                    Section {
                        Toggle(
                            "启用 ListenBrainz 打卡",
                            isOn: Binding(
                                get: { scrobbler.listenBrainzEnabled },
                                set: { scrobbler.listenBrainzEnabled = $0 }
                            )
                        )
                        .tint(AppTheme.accentPrimary)
                        .disabled(!scrobbler.hasListenBrainzToken)

                        SecureField(
                            scrobbler.hasListenBrainzToken ? "已保存 Token（输入新值覆盖，留空保存可清除）" : "粘贴 ListenBrainz User Token",
                            text: $lbTokenDraft
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                        Button("保存 ListenBrainz Token") {
                            do {
                                try scrobbler.saveListenBrainzToken(lbTokenDraft)
                                noticeMessage = lbTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? "已清除 ListenBrainz Token"
                                    : "已保存 ListenBrainz Token 并开启自动打卡"
                                lbTokenDraft = ""
                            } catch {
                                noticeMessage = "保存失败：\(error.localizedDescription)"
                            }
                        }
                    } header: {
                        Text("ListenBrainz（推荐 · 免复杂授权）")
                    } footer: {
                        Text("在 listenbrainz.org/settings 复制 User Token 填入即可，单曲播放满 50% 或 4 分钟自动上报。")
                    }

                    Section {
                        Toggle(
                            "启用 Last.fm 打卡",
                            isOn: Binding(
                                get: { scrobbler.lastFmEnabled },
                                set: { scrobbler.lastFmEnabled = $0 }
                            )
                        )
                        .tint(AppTheme.accentPrimary)
                        .disabled(!scrobbler.hasLastFmCredentials)

                        TextField("API Key", text: $lfmApiKeyDraft)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Shared Secret", text: $lfmApiSecretDraft)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Session Key (sk)", text: $lfmSessionKeyDraft)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        Button("保存 Last.fm 凭证") {
                            do {
                                try scrobbler.saveLastFmCredentials(
                                    apiKey: lfmApiKeyDraft,
                                    apiSecret: lfmApiSecretDraft,
                                    sessionKey: lfmSessionKeyDraft
                                )
                                noticeMessage = scrobbler.hasLastFmCredentials
                                    ? "已保存 Last.fm 凭证并开启自动打卡"
                                    : "已清除 Last.fm 凭证"
                                lfmApiKeyDraft = ""
                                lfmApiSecretDraft = ""
                                lfmSessionKeyDraft = ""
                            } catch {
                                noticeMessage = "保存失败：\(error.localizedDescription)"
                            }
                        }
                    } header: {
                        Text("Last.fm")
                    } footer: {
                        Text("所有 Token 与密钥仅加密保存在本机系统 Keychain，不随 JSON 备份导出。")
                    }

                    Section("离线打卡队列") {
                        HStack {
                            Text("待补传记录")
                            Spacer()
                            Text("\(scrobbler.pendingEntries.count) 条")
                                .foregroundStyle(AppTheme.textSecondary)
                                .monospacedDigit()
                        }

                        if let status = scrobbler.lastStatusMessage {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }

                        Button {
                            Task {
                                isFlushing = true
                                await scrobbler.flushPendingQueue()
                                isFlushing = false
                                noticeMessage = scrobbler.pendingEntries.isEmpty ? "离线队列已全部补传完成" : "仍有 \(scrobbler.pendingEntries.count) 条待重试"
                            }
                        } label: {
                            HStack {
                                Text("立即补传离线队列")
                                Spacer()
                                if isFlushing { ProgressView().controlSize(.small) }
                            }
                        }
                        .disabled(scrobbler.pendingEntries.isEmpty || isFlushing)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("听歌打卡（Scrobble）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
