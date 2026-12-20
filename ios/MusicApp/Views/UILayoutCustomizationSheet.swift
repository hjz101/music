import SwiftUI
import MusicCore

struct UILayoutCustomizationSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    Section {
                        HStack(spacing: 10) {
                            Button {
                                env.uiLayoutStore.applyMinimalistPreset()
                            } label: {
                                Label("一键精简模式", systemImage: "sparkles")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                env.uiLayoutStore.resetDefaults()
                            } label: {
                                Label("恢复全部默认", systemImage: "arrow.counterclockwise")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    } header: {
                        Text("快捷预设")
                    } footer: {
                        Text("长按右侧拖动条可调整发现页各模块先后顺序，关闭开关即可隐藏不常用模块，保持界面清爽。")
                    }

                    Section("发现页模块显隐与排序") {
                        ForEach(env.uiLayoutStore.preferences.discoverOrder) { kind in
                            Toggle(
                                kind.displayName,
                                isOn: Binding(
                                    get: { env.uiLayoutStore.isDiscoverSectionVisible(kind) },
                                    set: { env.uiLayoutStore.setDiscoverSection(kind, visible: $0) }
                                )
                            )
                            .tint(AppTheme.accentPrimary)
                        }
                        .onMove { offsets, destination in
                            env.uiLayoutStore.moveDiscoverSections(fromOffsets: offsets, toOffset: destination)
                        }
                    }

                    Section("播放页「更多工具」网格显隐") {
                        ForEach(NowPlayingToolKind.allCases) { tool in
                            Toggle(
                                tool.displayName,
                                isOn: Binding(
                                    get: { env.uiLayoutStore.isPlayerToolVisible(tool) },
                                    set: { env.uiLayoutStore.setPlayerTool(tool, visible: $0) }
                                )
                            )
                            .tint(AppTheme.accentMint)
                        }
                    }
                }
                .environment(\.editMode, .constant(.active))
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("首页与播放页布局定制")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
