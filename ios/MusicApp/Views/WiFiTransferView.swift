import MusicCore
import SwiftUI
import UIKit

struct WiFiTransferView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var copiedHint = false

    var body: some View {
        let server = env.wifiTransferServer

        ZStack {
            PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.14)

            List {
                Section {
                    VStack(spacing: 14) {
                        Image(systemName: server.isRunning ? "wifi.circle.fill" : "wifi.slash")
                            .font(.system(size: 46))
                            .foregroundStyle(server.isRunning ? AppTheme.accentPrimary : AppTheme.textTertiary)

                        Text(server.isRunning ? "局域网传歌服务运行中" : "Wi-Fi 局域网传歌")
                            .font(.headline)
                            .foregroundStyle(AppTheme.textPrimary)

                        Text("同一 Wi-Fi 下的电脑或手机打开下方地址，输入 6 位 PIN 码即可批量上传无损音频或 .lrc 歌词。")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .multilineTextAlignment(.center)

                        if let url = server.serverURLString {
                            VStack(spacing: 8) {
                                HStack {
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
                                }

                                HStack(spacing: 10) {
                                    Text("安全 PIN 码：\(server.pinCode)")
                                        .font(.system(.title3, design: .monospaced).bold())
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Button {
                                        server.regeneratePIN()
                                    } label: {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .buttonStyle(.bordered)
                                    .accessibilityLabel("刷新 PIN 码")
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity)
                            .background(AppTheme.surfaceRowActive, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        } else if server.isRunning {
                            Text("未检测到 Wi-Fi 局域网 IP，请确认设备已连接 Wi-Fi 后点击刷新。")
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
                                server.isRunning ? "停止传歌服务" : "启动局域网传歌",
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

                Section("安全设置") {
                    Toggle(isOn: Binding(
                        get: { server.allowPluginScripts },
                        set: { server.allowPluginScripts = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("允许接收音源插件（.js）")
                                .font(.subheadline)
                            Text("默认关闭。仅在传输信任的自有音源脚本时临时开启。")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    .tint(AppTheme.accentPrimary)
                    .listRowBackground(AppTheme.surfaceRow)

                    HStack {
                        Text("单文件上限")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.textSecondary)
                        Spacer()
                        Text("音频 200 MB · 歌词/插件 2 MB")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    .listRowBackground(AppTheme.surfaceRow)
                }

                Section("传输记录（\(server.logs.count)）") {
                    if server.logs.isEmpty {
                        Text("暂无上传记录。切入后台或离开本页时将自动停止服务。")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .listRowBackground(AppTheme.surfaceRow)
                    } else {
                        ForEach(server.logs) { item in
                            HStack(spacing: 10) {
                                Image(systemName: item.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(item.succeeded ? .green : .orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.fileName)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    Text(item.message)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                Spacer()
                                Text(item.timestamp.formatted(date: .omitted, time: .shortened))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("Wi-Fi 传歌")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if server.isRunning {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("刷新地址") { server.refreshAddress() }
                }
            }
        }
        .onDisappear {
            // Stop listener unconditionally (including .setup/.waiting) when popping back,
            // unless user only opened a full-screen cover (e.g. NowPlaying) over this view.
            if env.activeCover == nil {
                server.stop()
            }
        }
    }
}
