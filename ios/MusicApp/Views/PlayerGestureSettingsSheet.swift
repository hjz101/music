import MusicCore
import SwiftUI

struct PlayerGestureSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var store: PlayerGestureConfigStore

    init(store: PlayerGestureConfigStore = .shared) {
        self._store = State(initialValue: store)
    }

    var body: some View {
        let cfg = store.config

        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    Section("手势热区预览") {
                        gestureMapDiagram(config: cfg)
                            .padding(.vertical, 6)
                            .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section {
                        Toggle(isOn: Binding(
                            get: { cfg.doubleTapSeekEnabled },
                            set: { store.setDoubleTapSeekEnabled($0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("左右双击快退 / 快进")
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("双击播放页左侧快退，右侧快进；不影响三页横滑切换")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.accentPrimary)
                        .listRowBackground(AppTheme.surfaceRow)

                        if cfg.doubleTapSeekEnabled {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("双击跳转步长")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                Picker("步长", selection: Binding(
                                    get: { cfg.doubleTapSeekSeconds },
                                    set: { store.setDoubleTapSeekSeconds($0) }
                                )) {
                                    ForEach(DoubleTapSeekSeconds.allCases) { option in
                                        Text(option.displayName).tag(option)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }
                            .padding(.vertical, 2)
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    } header: {
                        Text("进度双击手势")
                    }

                    Section {
                        Toggle(isOn: Binding(
                            get: { cfg.leftEdgeBrightnessSwipeEnabled },
                            set: { store.setLeftEdgeBrightnessSwipeEnabled($0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("左边缘上下滑调节屏幕亮度")
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("仅在屏幕最左边缘触发纵向滑动，不与左右翻页冲突")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.accentPrimary)
                        .listRowBackground(AppTheme.surfaceRow)

                        Toggle(isOn: Binding(
                            get: { cfg.rightEdgeVolumeSwipeEnabled },
                            set: { store.setRightEdgeVolumeSwipeEnabled($0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("右边缘上下滑调节系统音量")
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("在屏幕最右边缘上下拖动即可平滑增减音量")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.accentPrimary)
                        .listRowBackground(AppTheme.surfaceRow)
                    } header: {
                        Text("边缘纵向滑控")
                    }

                    Section("封面双击动作") {
                        ForEach(CoverDoubleTapAction.allCases) { action in
                            Button {
                                store.setCoverDoubleTapAction(action)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: action.systemImage)
                                        .frame(width: 22)
                                        .foregroundStyle(cfg.coverDoubleTapAction == action ? AppTheme.accentPrimary : AppTheme.textSecondary)
                                    Text(action.displayName)
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Spacer()
                                    if cfg.coverDoubleTapAction == action {
                                        Image(systemName: "checkmark")
                                            .fontWeight(.semibold)
                                            .foregroundStyle(AppTheme.accentPrimary)
                                    }
                                }
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }

                    Section("触感与重置") {
                        Toggle(isOn: Binding(
                            get: { cfg.hapticFeedbackEnabled },
                            set: { store.setHapticFeedbackEnabled($0) }
                        )) {
                            Text("手势触发触觉反馈")
                                .foregroundStyle(AppTheme.textPrimary)
                        }
                        .tint(AppTheme.accentPrimary)
                        .listRowBackground(AppTheme.surfaceRow)

                        Button("恢复默认手势映射", role: .destructive) {
                            store.resetDefaults()
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("播放页手势映射")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func gestureMapDiagram(config: PlayerGestureConfig) -> some View {
        HStack(spacing: 6) {
            VStack(spacing: 4) {
                Image(systemName: "sun.max.fill")
                    .font(.caption)
                Text("亮度")
                    .font(.caption2)
            }
            .frame(width: 38, height: 112)
            .background(
                (config.leftEdgeBrightnessSwipeEnabled ? Color.orange.opacity(0.22) : AppTheme.surfaceSubtle),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .foregroundStyle(config.leftEdgeBrightnessSwipeEnabled ? .orange : AppTheme.textTertiary)

            VStack(spacing: 4) {
                Image(systemName: "gobackward")
                    .font(.caption.weight(.bold))
                Text("-\(config.doubleTapSeekSeconds.rawValue)s")
                    .font(.caption2.monospacedDigit().weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 112)
            .background(
                (config.doubleTapSeekEnabled ? AppTheme.accentSecondary.opacity(0.18) : AppTheme.surfaceSubtle),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .foregroundStyle(config.doubleTapSeekEnabled ? AppTheme.accentSecondary : AppTheme.textTertiary)

            VStack(spacing: 6) {
                Image(systemName: config.coverDoubleTapAction.systemImage)
                    .font(.title3)
                Text(config.coverDoubleTapAction.displayName)
                    .font(.caption2.weight(.medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 112)
            .background(
                (config.coverDoubleTapAction != .none ? AppTheme.accentPrimary.opacity(0.2) : AppTheme.surfaceSubtle),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .foregroundStyle(config.coverDoubleTapAction != .none ? AppTheme.accentPrimary : AppTheme.textTertiary)

            VStack(spacing: 4) {
                Image(systemName: "goforward")
                    .font(.caption.weight(.bold))
                Text("+\(config.doubleTapSeekSeconds.rawValue)s")
                    .font(.caption2.monospacedDigit().weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 112)
            .background(
                (config.doubleTapSeekEnabled ? AppTheme.accentSecondary.opacity(0.18) : AppTheme.surfaceSubtle),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .foregroundStyle(config.doubleTapSeekEnabled ? AppTheme.accentSecondary : AppTheme.textTertiary)

            VStack(spacing: 4) {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.caption)
                Text("音量")
                    .font(.caption2)
            }
            .frame(width: 38, height: 112)
            .background(
                (config.rightEdgeVolumeSwipeEnabled ? AppTheme.accentMint.opacity(0.22) : AppTheme.surfaceSubtle),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .foregroundStyle(config.rightEdgeVolumeSwipeEnabled ? AppTheme.accentMint : AppTheme.textTertiary)
        }
    }
}
