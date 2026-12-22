import MusicCore
import SwiftUI
import UIKit

struct LANWebRemoteSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var server: LANWebRemoteServer
    @State private var copiedHint = false

    init(server: LANWebRemoteServer = .shared) {
        self._server = State(initialValue: server)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.16)

                List {
                    Section {
                        VStack(spacing: 14) {
                            Image(systemName: server.isRunning ? "desktopcomputer.and.arrow.down" : "tv.and.mediabox")
                                .font(.system(size: 44))
                                .foregroundStyle(server.isRunning ? AppTheme.accentPrimary : AppTheme.textTertiary)

                            Text(server.isRunning ? "局域网遥控与大屏歌词运行中" : "局域网网页遥控 · 桌面大屏歌词")
                                .font(.headline)
                                .foregroundStyle(AppTheme.textPrimary)

                            Text("同一 Wi-Fi 下的电脑、平板或电视浏览器打开下方地址，即可遥控播放、点播队列并全屏展示实时同步双语大屏歌词。")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .multilineTextAlignment(.center)

                            if let url = server.serverURLString {
                                VStack(spacing: 10) {
                                    HStack(spacing: 8) {
                                        Text(url)
                                            .font(.system(.callout, design: .monospaced).weight(.semibold))
                                            .foregroundStyle(AppTheme.accentPrimary)
                                            .textSelection(.enabled)
                                        Button {
                                            UIPasteboard.general.string = url
                                            copiedHint = true
                                        } label: {
                                            Image(systemName: copiedHint ? "checkmark" : "doc.on.doc")
                                                .font(.caption.weight(.semibold))
                                        }
                                        .buttonStyle(.bordered)
                                        .accessibilityLabel("复制网址")
                                    }

                                    if server.requirePIN {
                                        HStack(spacing: 10) {
                                            Text("访问 PIN 码：\(server.pinCode)")
                                                .font(.system(.title3, design: .monospaced).bold())
                                                .foregroundStyle(AppTheme.textPrimary)
                                            Button {
                                                server.regeneratePIN()
                                            } label: {
                                                Image(systemName: "arrow.clockwise")
                                                    .font(.caption.weight(.semibold))
                                            }
                                            .buttonStyle(.bordered)
                                            .accessibilityLabel("刷新 4 位 PIN 码")
                                        }
                                    }
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity)
                                .background(AppTheme.surfaceRowActive, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            } else if server.isRunning {
                                Text("未检测到 Wi-Fi 局域网 IP，请确认设备已连接 Wi-Fi 后点击右上角刷新。")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }

                            if let error = server.statusError {
                                Text(error)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }

                            Button {
                                if server.isRunning {
                                    server.stop()
                                } else {
                                    copiedHint = false
                                    server.start(environment: env)
                                }
                            } label: {
                                Label(
                                    server.isRunning ? "停止局域网遥控" : "启动局域网遥控",
                                    systemImage: server.isRunning ? "stop.fill" : "play.fill"
                                )
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(server.isRunning ? .red : AppTheme.accentPrimary)
                        }
                        .padding(.vertical, 8)
                        .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section("访问安全") {
                        Toggle(isOn: Binding(
                            get: { server.requirePIN },
                            set: { server.requirePIN = $0 }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("启用 4 位数字 PIN 验证")
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("开启后，浏览器端首次连接需输入 4 位 PIN 码；连续错 5 次自动冷却 30 秒。")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.accentPrimary)
                        .listRowBackground(AppTheme.surfaceRow)

                        HStack {
                            Text("网络范围")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.textSecondary)
                            Spacer()
                            Text("仅限私有局域网 IP（防 DNS 重绑定）")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textPrimary)
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section("连接状态与快捷操作") {
                        HStack {
                            Text("最近遥控指令")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.textSecondary)
                            Spacer()
                            Text(server.lastRemoteCommandDescription ?? "暂无")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.textPrimary)
                        }
                        .listRowBackground(AppTheme.surfaceRow)

                        HStack {
                            Text("已响应请求")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.textSecondary)
                            Spacer()
                            if let lastAt = server.lastClientActivityAt {
                                Text("\(server.handledRequestCount) 次 · \(lastAt.formatted(date: .omitted, time: .standard))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(AppTheme.textPrimary)
                            } else {
                                Text("等待浏览器访问")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                        }
                        .listRowBackground(AppTheme.surfaceRow)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("桌面浏览器快捷键")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("• 空格键：播放 / 暂停\n• ← / →：快退 / 快进 5 秒\n• N / P：下一首 / 上一首\n• F：切换沉浸式全屏大字歌词（点击任意歌词行可直接跳转）")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(AppTheme.surfaceRow)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("局域网遥控与大屏歌词")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        server.refreshAddress()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新局域网地址")
                }
            }
        }
    }
}
