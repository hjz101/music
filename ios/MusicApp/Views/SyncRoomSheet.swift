import SwiftUI
import MusicCore

struct SyncRoomSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var roomCodeInput = String(Int.random(in: 1000...9999))
    @State private var relayURLInput = ""
    @State private var showRelayOption = false
    @State private var chatDraft = ""

    private var syncRoom: SyncRoomService { env.syncRoomService }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    if syncRoom.isActive {
                        Section("房间状态 · #\(syncRoom.roomCode)") {
                            HStack {
                                Label(
                                    syncRoom.connectedPeerNames.isEmpty ? "等待好友加入…" : "已连接 \(syncRoom.connectedPeerNames.count) 位好友",
                                    systemImage: "person.2.wave.2.fill"
                                )
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(syncRoom.connectedPeerNames.isEmpty ? AppTheme.textSecondary : AppTheme.accentMint)
                                Spacer()
                                Button("退出房间", role: .destructive) {
                                    syncRoom.leaveRoom()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }

                            if !syncRoom.connectedPeerNames.isEmpty {
                                Text("成员：\(syncRoom.connectedPeerNames.joined(separator: "、"))")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }

                            Button {
                                syncRoom.broadcastPlaybackState(
                                    track: env.playerService.currentTrack,
                                    isPlaying: env.playerService.status == .playing,
                                    position: env.playerService.currentTime
                                )
                            } label: {
                                Label("立即同步当前曲目与进度给对方", systemImage: "arrow.triangle.2.circlepath")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(env.playerService.currentTrack == nil)
                        }

                        Section("实时互动与弹幕") {
                            HStack(spacing: 12) {
                                ForEach(["🔥", "❤️", "🎵", "👏", "🥹"], id: \.self) { emoji in
                                    Button(emoji) {
                                        syncRoom.sendChatOrReaction(emoji, isReaction: true)
                                    }
                                    .font(.title3)
                                    .buttonStyle(.bordered)
                                }
                            }

                            HStack(spacing: 8) {
                                TextField("发一句听歌感受…", text: $chatDraft)
                                Button("发送") {
                                    syncRoom.sendChatOrReaction(chatDraft)
                                    chatDraft = ""
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(chatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }

                            ForEach(syncRoom.chatLog.reversed()) { item in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(item.sender)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                    Text(item.text)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Spacer()
                                }
                            }
                        }
                    } else {
                        Section {
                            TextField("输入 4 位房间口令（如 2026）", text: $roomCodeInput)
                                .keyboardType(.asciiCapable)
                                .textInputAutocapitalization(.characters)

                            HStack(spacing: 10) {
                                Button {
                                    syncRoom.hostNearbyRoom(code: roomCodeInput)
                                } label: {
                                    Label("创建房间", systemImage: "antenna.radiowaves.left.and.right")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)

                                Button {
                                    syncRoom.joinNearbyRoom(code: roomCodeInput)
                                } label: {
                                    Label("加入房间", systemImage: "person.badge.plus")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                            }
                        } header: {
                            Text("近场 / 同局域网零配置一起听")
                        } footer: {
                            Text("基于 Apple MultipeerConnectivity，两台设备同 Wi-Fi 或开启蓝牙/隔空投送即可零服务器直连，实时同步选曲、暂停与播放进度。")
                        }

                        Section {
                            DisclosureGroup("异地自定义 WebSocket 中继（可选）", isExpanded: $showRelayOption) {
                                TextField("wss://your-relay.example.com/ws", text: $relayURLInput)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .keyboardType(.URL)
                                Button("通过中继连接房间 #\(roomCodeInput)") {
                                    syncRoom.connectWebSocketRelay(urlString: relayURLInput, code: roomCodeInput)
                                }
                                .buttonStyle(.bordered)
                                .disabled(relayURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                    }

                    if let status = syncRoom.statusMessage {
                        Section {
                            Text(status).font(.caption).foregroundStyle(AppTheme.accentMint)
                        }
                    }
                    if let error = syncRoom.lastError {
                        Section {
                            Text(error).font(.caption).foregroundStyle(AppTheme.accentRose)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("一起听 · Sync Room")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
