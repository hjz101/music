import MediaPlayer
import MusicCore
import SwiftUI
import UIKit
@preconcurrency import UserNotifications

struct MusicAlarmSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var store: MusicAlarmStore
    private let onResolveTracks: (@MainActor (MusicAlarmTargetSource) async -> [Track])?
    private let applyVolumeOverride: (@MainActor (Float) -> Void)?

    @State private var editingSchedule: MusicAlarmSchedule?
    @State private var showStandbyOverlay = false
    @State private var notificationDenied = false
    @State private var statusBanner: String?

    init(
        store: MusicAlarmStore = .shared,
        onResolveTracks: (@MainActor (MusicAlarmTargetSource) async -> [Track])? = nil,
        applyVolume: (@MainActor (Float) -> Void)? = nil
    ) {
        self._store = State(initialValue: store)
        self.onResolveTracks = onResolveTracks
        self.applyVolumeOverride = applyVolume
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.14)

                List {
                    if let statusBanner {
                        Section {
                            HStack(spacing: 10) {
                                Image(systemName: "alarm.waves.left.and.right.fill")
                                    .foregroundStyle(AppTheme.accentPrimary)
                                Text(statusBanner)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Spacer()
                                Button("知道了") { self.statusBanner = nil }
                                    .font(.caption.weight(.semibold))
                            }
                            .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    if notificationDenied {
                        Section {
                            HStack(spacing: 10) {
                                Image(systemName: "bell.slash.fill")
                                    .foregroundStyle(.orange)
                                Text("系统通知权限已关闭，锁屏时将无法收到闹钟提醒。请在系统设置中允许通知。")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }

                    if let ringingId = store.activeRingingAlarmId,
                       let ringing = store.schedules.first(where: { $0.id == ringingId }) {
                        Section("正在渐入唤醒") {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Label("\(ringing.label) · \(ringing.formattedTime)", systemImage: "sun.horizon.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                    Spacer()
                                    Text("\(Int(store.activeFadeProgress * 100))%")
                                        .font(.caption.monospacedDigit().weight(.bold))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                }
                                ProgressView(value: store.activeFadeProgress)
                                    .tint(AppTheme.accentPrimary)
                                Button(role: .destructive) {
                                    store.stopActiveAlarm { restored in
                                        applyAlarmVolume(restored)
                                    }
                                    env.playerService.pause()
                                } label: {
                                    Label("停止当前唤醒", systemImage: "stop.circle.fill")
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.red)
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    Section {
                        if store.schedules.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "alarm.fill")
                                    .font(.system(size: 36))
                                    .foregroundStyle(AppTheme.accentPrimary.opacity(0.8))
                                Text("还没有音乐闹钟")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("点击右上角“+”添加闹钟，支持 15–180 秒渐入唤醒、每日推荐 / 收藏 / 指定歌单音源。")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .listRowBackground(AppTheme.surfaceRow)
                        } else {
                            ForEach(store.schedules) { schedule in
                                alarmRow(schedule)
                                    .listRowBackground(AppTheme.surfaceRow)
                                    .swipeActions(edge: .trailing) {
                                        Button("删除", role: .destructive) {
                                            store.delete(id: schedule.id)
                                            Task { await syncNotifications() }
                                        }
                                        Button("试听") {
                                            previewFadeIn(schedule: schedule)
                                        }
                                        .tint(AppTheme.accentSecondary)
                                    }
                            }
                        }
                    } header: {
                        HStack {
                            Text("闹钟计划")
                            Spacer()
                            if let next = store.nextScheduledAlarm() {
                                Text("下次：\(next.fireDate.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.accentPrimary)
                            }
                        }
                    }

                    Section("床头待机与系统限制说明") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Image(systemName: "moon.stars.fill")
                                    .foregroundStyle(AppTheme.accentLavender)
                                Text("前台床头待机模式（推荐）")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                            }
                            Text("受 iOS 后台策略限制，App 在被彻底挂起或锁屏时无法静默拉起在线流媒体播放。睡前开启“床头待机模式”保持低亮前台常亮，到点即可按设定曲线 15–180 秒平滑渐入播放指定音源。")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)

                            Button {
                                showStandbyOverlay = true
                            } label: {
                                Label("开启床头待机时钟模式", systemImage: "bed.double.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.accentPrimary)
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(AppTheme.surfaceRow)

                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: "bolt.badge.clock.fill")
                                    .foregroundStyle(AppTheme.accentMint)
                                Text("iOS 快捷指令自动化提示（锁屏兜底）")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                            }
                            Text("1. 打开系统「快捷指令」App →「自动化」→「+」→「特定时间」\n2. 设置唤醒时间与重复周期，勾选「立即运行」\n3. 添加操作「打开 App」选择本应用（同时我们已自动注册本地通知，锁屏到点也会弹出提醒，轻点即可开播）。")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(AppTheme.surfaceRow)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("渐入音乐闹钟")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editingSchedule = MusicAlarmSchedule()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("添加音乐闹钟")
                }
            }
            .sheet(item: $editingSchedule) { draft in
                MusicAlarmEditorSheet(
                    initialSchedule: draft,
                    playlists: env.libraryStore.playlists
                ) { saved in
                    store.update(saved)
                    Task { await syncNotifications() }
                    statusBanner = "已保存 \(saved.formattedTime)（渐入 \(Int(saved.fadeInDurationSeconds)) 秒）并更新系统提醒"
                }
            }
            .fullScreenCover(isPresented: $showStandbyOverlay) {
                BedsideStandbyOverlayView(
                    store: store,
                    onTriggerAlarm: { schedule in
                        triggerAlarmPlayback(schedule)
                    },
                    onStopAlarm: {
                        store.stopActiveAlarm { restored in
                            applyAlarmVolume(restored)
                        }
                        env.playerService.pause()
                    }
                )
            }
            .task {
                await refreshNotificationStatus()
            }
        }
    }

    private func alarmRow(_ schedule: MusicAlarmSchedule) -> some View {
        HStack(spacing: 12) {
            Button {
                editingSchedule = schedule
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(schedule.formattedTime)
                            .font(.system(size: 30, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(schedule.isEnabled ? AppTheme.textPrimary : AppTheme.textTertiary)
                        Text(schedule.label)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        Text(schedule.weekdaySummary)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(AppTheme.textSecondary)
                        Text("·")
                            .foregroundStyle(AppTheme.textTertiary)
                        Label("渐入 \(Int(schedule.fadeInDurationSeconds))s", systemImage: "waveform.path.ecg")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(AppTheme.accentPrimary)
                        Text("·")
                            .foregroundStyle(AppTheme.textTertiary)
                        Label(schedule.targetSource.displayName, systemImage: schedule.targetSource.systemImage)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            Toggle("", isOn: Binding(
                get: { schedule.isEnabled },
                set: { _ in
                    store.toggleEnabled(id: schedule.id)
                    Task { await syncNotifications() }
                }
            ))
            .labelsHidden()
            .tint(AppTheme.accentPrimary)
        }
        .padding(.vertical, 4)
    }

    private func previewFadeIn(schedule: MusicAlarmSchedule) {
        var preview = schedule
        preview.fadeInDurationSeconds = MusicAlarmSchedule.minFadeInSeconds
        triggerAlarmPlayback(preview)
        statusBanner = "正在试听 15 秒平滑渐入唤醒（目标音量 \(Int(preview.maxVolume * 100))%）"
    }

    private func triggerAlarmPlayback(_ schedule: MusicAlarmSchedule) {
        Task { @MainActor in
            let tracks = await resolveTracks(for: schedule.targetSource)
            store.startFadeIn(
                for: schedule,
                applyVolume: { volume in
                    applyAlarmVolume(volume)
                },
                onStartPlayback: { _ in
                    if !tracks.isEmpty {
                        env.playerService.play(tracks: tracks, startIndex: 0)
                    } else if env.playerService.currentTrack != nil, env.playerService.status != .playing {
                        env.playerService.togglePlayPause()
                    }
                }
            )
        }
    }

    private func resolveTracks(for source: MusicAlarmTargetSource) async -> [Track] {
        if let onResolveTracks {
            let custom = await onResolveTracks(source)
            if !custom.isEmpty { return custom }
        }
        switch source {
        case .favorites:
            let favs = env.libraryStore.favorites
            return favs.isEmpty ? env.localLibraryManager.allTracks : favs
        case .playlist(let id, _):
            if let record = env.libraryStore.playlists.first(where: { $0.playlistId == id }) {
                let items = record.decodedTracks()
                if !items.isEmpty { return items }
            }
            return env.libraryStore.favorites
        case .daily:
            var pool = env.libraryStore.favorites + env.libraryStore.playHistory + env.localLibraryManager.allTracks
            var seen = Set<String>()
            pool = pool.filter { seen.insert("\($0.sourceId)::\($0.id)").inserted }
            return Array(pool.shuffled().prefix(30))
        }
    }

    private func applyAlarmVolume(_ level: Float) {
        if let applyVolumeOverride {
            applyVolumeOverride(level)
        } else {
            AlarmSystemVolumeBridge.shared.setVolume(level)
        }
    }

    private func refreshNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationDenied = settings.authorizationStatus == .denied
    }

    private func syncNotifications() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let oldIds = pending.map(\.identifier).filter { $0.hasPrefix("music.alarm.") }
        if !oldIds.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: oldIds)
        }

        let enabledSchedules = store.schedules.filter(\.isEnabled)
        guard !enabledSchedules.isEmpty else { return }

        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        notificationDenied = !granted
        guard granted else { return }

        for schedule in enabledSchedules {
            let content = UNMutableNotificationContent()
            content.title = schedule.label.isEmpty ? "音乐闹钟" : schedule.label
            content.body = "点击打开应用，渐入播放「\(schedule.targetSource.displayName)」（\(Int(schedule.fadeInDurationSeconds)) 秒渐强）"
            content.sound = .default

            if schedule.weekdays.isEmpty {
                var comps = DateComponents()
                comps.hour = schedule.hour
                comps.minute = schedule.minute
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let req = UNNotificationRequest(
                    identifier: "music.alarm.\(schedule.id.uuidString).once",
                    content: content,
                    trigger: trigger
                )
                try? await center.add(req)
            } else {
                for weekday in schedule.weekdays.sorted() {
                    var comps = DateComponents()
                    comps.weekday = weekday
                    comps.hour = schedule.hour
                    comps.minute = schedule.minute
                    let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
                    let req = UNNotificationRequest(
                        identifier: "music.alarm.\(schedule.id.uuidString).w\(weekday)",
                        content: content,
                        trigger: trigger
                    )
                    try? await center.add(req)
                }
            }
        }
    }
}

private struct MusicAlarmEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let playlists: [UserPlaylistRecord]
    let onSave: (MusicAlarmSchedule) -> Void

    @State private var id: UUID
    @State private var label: String
    @State private var selectedTime: Date
    @State private var weekdays: Set<Int>
    @State private var fadeInSeconds: Double
    @State private var targetKind: TargetKind
    @State private var selectedPlaylistId: String
    @State private var maxVolume: Double
    @State private var isEnabled: Bool

    private enum TargetKind: String, CaseIterable, Identifiable {
        case daily = "每日推荐"
        case favorites = "我喜欢"
        case playlist = "指定歌单"
        var id: String { rawValue }
    }

    init(
        initialSchedule: MusicAlarmSchedule,
        playlists: [UserPlaylistRecord],
        onSave: @escaping (MusicAlarmSchedule) -> Void
    ) {
        self.playlists = playlists
        self.onSave = onSave
        self._id = State(initialValue: initialSchedule.id)
        self._label = State(initialValue: initialSchedule.label)
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = initialSchedule.hour
        comps.minute = initialSchedule.minute
        self._selectedTime = State(initialValue: Calendar.current.date(from: comps) ?? Date())
        self._weekdays = State(initialValue: initialSchedule.weekdays)
        self._fadeInSeconds = State(initialValue: initialSchedule.fadeInDurationSeconds)
        self._maxVolume = State(initialValue: Double(initialSchedule.maxVolume))
        self._isEnabled = State(initialValue: initialSchedule.isEnabled)

        switch initialSchedule.targetSource {
        case .daily:
            self._targetKind = State(initialValue: .daily)
            self._selectedPlaylistId = State(initialValue: playlists.first?.playlistId ?? "")
        case .favorites:
            self._targetKind = State(initialValue: .favorites)
            self._selectedPlaylistId = State(initialValue: playlists.first?.playlistId ?? "")
        case .playlist(let pid, _):
            self._targetKind = State(initialValue: .playlist)
            self._selectedPlaylistId = State(initialValue: pid)
        }
    }

    private let weekdayChips: [(Int, String)] = [
        (2, "一"), (3, "二"), (4, "三"), (5, "四"), (6, "五"), (7, "六"), (1, "日")
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                Form {
                    Section("唤醒时间") {
                        DatePicker("闹钟时间", selection: $selectedTime, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.wheel)
                            .labelsHidden()
                            .frame(maxWidth: .infinity)
                            .listRowBackground(AppTheme.surfaceRow)

                        TextField("闹钟备注（如：清晨唤醒）", text: $label)
                            .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section("重复周期") {
                        HStack(spacing: 8) {
                            ForEach(weekdayChips, id: \.0) { day, title in
                                let selected = weekdays.contains(day)
                                Button {
                                    if selected {
                                        weekdays.remove(day)
                                    } else {
                                        weekdays.insert(day)
                                    }
                                } label: {
                                    Text(title)
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(
                                            selected ? AppTheme.accentPrimary : AppTheme.surfacePill,
                                            in: Circle()
                                        )
                                        .foregroundStyle(selected ? .white : AppTheme.textPrimary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(AppTheme.surfaceRow)

                        HStack(spacing: 10) {
                            presetChip("仅一次") { weekdays = [] }
                            presetChip("工作日") { weekdays = [2, 3, 4, 5, 6] }
                            presetChip("每天") { weekdays = [1, 2, 3, 4, 5, 6, 7] }
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section("渐入曲线与音量") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("渐入时长")
                                Spacer()
                                Text("\(Int(fadeInSeconds)) 秒")
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                            }
                            Slider(value: $fadeInSeconds, in: 15...180, step: 15)
                                .tint(AppTheme.accentPrimary)

                            // Mini visual preview of the ease-in volume curve
                            let samples = MusicAlarmSchedule.volumeRampSamples(
                                duration: fadeInSeconds,
                                stepCount: 16,
                                targetVolume: Float(maxVolume)
                            )
                            HStack(alignment: .bottom, spacing: 4) {
                                ForEach(Array(samples.enumerated()), id: \.offset) { _, val in
                                    Capsule()
                                        .fill(AppTheme.primaryGradient)
                                        .frame(height: max(4, CGFloat(val) * 34))
                                }
                            }
                            .frame(height: 36, alignment: .bottom)
                            .padding(.top, 2)
                        }
                        .listRowBackground(AppTheme.surfaceRow)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("目标唤醒音量")
                                Spacer()
                                Text("\(Int(maxVolume * 100))%")
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                            }
                            Slider(value: $maxVolume, in: 0.2...1.0, step: 0.05)
                                .tint(AppTheme.accentPrimary)
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section("唤醒音源") {
                        Picker("播放源", selection: $targetKind) {
                            ForEach(TargetKind.allCases) { kind in
                                Text(kind.rawValue).tag(kind)
                            }
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(AppTheme.surfaceRow)

                        if targetKind == .playlist {
                            if playlists.isEmpty {
                                Text("暂无自建歌单，将自动回退至「我喜欢的音乐」")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .listRowBackground(AppTheme.surfaceRow)
                            } else {
                                Picker("选择歌单", selection: $selectedPlaylistId) {
                                    ForEach(playlists, id: \.playlistId) { pl in
                                        Text(pl.name).tag(pl.playlistId)
                                    }
                                }
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("编辑闹钟")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let comps = Calendar.current.dateComponents([.hour, .minute], from: selectedTime)
                        let resolvedSource: MusicAlarmTargetSource = {
                            switch targetKind {
                            case .daily:
                                return .daily
                            case .favorites:
                                return .favorites
                            case .playlist:
                                if let pl = playlists.first(where: { $0.playlistId == selectedPlaylistId }) {
                                    return .playlist(id: pl.playlistId, name: pl.name)
                                }
                                return .favorites
                            }
                        }()
                        let schedule = MusicAlarmSchedule(
                            id: id,
                            label: label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "音乐闹钟" : label,
                            hour: comps.hour ?? 7,
                            minute: comps.minute ?? 30,
                            weekdays: weekdays,
                            fadeInDurationSeconds: fadeInSeconds,
                            targetSource: resolvedSource,
                            isEnabled: isEnabled,
                            maxVolume: Float(maxVolume)
                        )
                        onSave(schedule)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func presetChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(AppTheme.surfacePill, in: Capsule())
            .buttonStyle(.plain)
    }
}

private struct BedsideStandbyOverlayView: View {
    @Environment(\.dismiss) private var dismiss

    let store: MusicAlarmStore
    let onTriggerAlarm: (MusicAlarmSchedule) -> Void
    let onStopAlarm: () -> Void

    @State private var now = Date()
    @State private var previousIdleDisabled = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 24) {
                Spacer()

                Text(now.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 74, weight: .ultraLight, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.86))

                Text(now.formatted(date: .complete, time: .omitted))
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.45))

                if let activeId = store.activeRingingAlarmId,
                   let alarm = store.schedules.first(where: { $0.id == activeId }) {
                    VStack(spacing: 12) {
                        Label("正在渐入：\(alarm.label)", systemImage: "sun.max.fill")
                            .font(.headline)
                            .foregroundStyle(AppTheme.accentPrimary)
                        ProgressView(value: store.activeFadeProgress)
                            .tint(AppTheme.accentPrimary)
                            .frame(maxWidth: 220)
                        Button {
                            onStopAlarm()
                        } label: {
                            Text("停止唤醒")
                                .font(.headline)
                                .padding(.horizontal, 28)
                                .padding(.vertical, 12)
                                .background(Color.red.opacity(0.85), in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(.top, 10)
                } else if let next = store.nextScheduledAlarm(after: now) {
                    Label("下一次渐入唤醒：\(next.schedule.formattedTime) · \(next.schedule.targetSource.displayName)", systemImage: "alarm")
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.55))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.08), in: Capsule())
                } else {
                    Text("当前无已开启的闹钟")
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.4))
                }

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Label("退出床头待机", systemImage: "xmark.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
                .padding(.bottom, 28)
            }
            .padding(.horizontal, 24)
        }
        .onAppear {
            previousIdleDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            store.isStandbyModeActive = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = previousIdleDisabled
            store.isStandbyModeActive = false
        }
        .task {
            while !Task.isCancelled {
                let current = Date()
                now = current
                if let due = store.checkDueAlarm(now: current) {
                    onTriggerAlarm(due)
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
}

@MainActor
private final class AlarmSystemVolumeBridge {
    static let shared = AlarmSystemVolumeBridge()
    private let volumeView = MPVolumeView(frame: .zero)

    func setVolume(_ value: Float) {
        let clamped = max(0.0, min(1.0, value))
        if let slider = volumeView.subviews.first(where: { $0 is UISlider }) as? UISlider {
            slider.value = clamped
        }
    }
}
