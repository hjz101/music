import MusicCore
import SwiftUI
import UniformTypeIdentifiers

struct ConvolverAndSpatialSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = ConvolverAndSpatialStore.shared
    @State private var motionService = HeadTrackingSpatialService.shared
    @State private var showFileImporter = false
    @State private var importError: String?

    private var acousticMetrics: (relativeAzimuthRad: Double, itdSeconds: Double, ildDB: Double) {
        SpatialHeadTrackDSP.acousticMetrics(
            headYawRadians: store.headYawDeg * Double.pi / 180.0,
            sourceAzimuthRadians: store.virtualSourceAzimuthDeg * Double.pi / 180.0,
            strength: store.spatialStrength
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        convolverSection
                        spatialHeadTrackingSection
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
            }
            .navigationTitle("发烧声学引擎")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.wav, .audio],
                allowsMultipleSelection: false
            ) { result in
                handleFileImport(result)
            }
        }
    }

    // MARK: - Section 1: Partitioned FFT IR Convolver

    private var convolverSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.path.ecg")
                    .font(.headline)
                    .foregroundStyle(AppTheme.accentPrimary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("IR 脉冲卷积器")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(
                        store.convolverEnabled && store.selectedIRPreset != .off
                            ? "分段 FFT 实时卷积 · \(store.activeIRName)"
                            : "关闭时零额外开销"
                    )
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { store.convolverEnabled },
                    set: { store.convolverEnabled = $0 }
                ))
                .labelsHidden()
                .tint(AppTheme.accentPrimary)
            }

            // Visual IR Envelope Waveform Canvas
            irEnvelopeWaveformCard

            // 4 Built-In Acoustic Preset Cards
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(BuiltInIRPreset.builtInPresets) { preset in
                    let isSelected = store.convolverEnabled && store.selectedIRPreset == preset
                    Button {
                        store.selectBuiltInPreset(preset)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: preset.sfSymbol)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(isSelected ? AppTheme.accentPrimary : AppTheme.textSecondary)
                                Spacer()
                                if isSelected {
                                    Circle()
                                        .fill(AppTheme.accentPrimary)
                                        .frame(width: 7, height: 7)
                                }
                            }
                            Text(preset.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            Text(preset.subtitle)
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isSelected ? AppTheme.surfaceRowActive : AppTheme.surfaceRow,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(
                                    isSelected ? AppTheme.accentPrimary.opacity(0.75) : AppTheme.borderHairline,
                                    lineWidth: isSelected ? 1.4 : 0.7
                                )
                        )
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                }
            }

            // Wet / Dry Mix Slider
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("干湿混合比 (Wet / Dry)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Text("\(Int((store.convolverWetMix * 100).rounded()))%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
                Slider(
                    value: Binding(
                        get: { store.convolverWetMix },
                        set: { store.convolverWetMix = $0 }
                    ),
                    in: 0...1,
                    step: 0.01
                )
                .tint(AppTheme.accentPrimary)
            }

            // Custom .wav IR Importer & Imported Files
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("自定义 .wav IR")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Button {
                        importError = nil
                        showFileImporter = true
                    } label: {
                        Label("导入 .wav", systemImage: "square.and.arrow.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(AppTheme.surfacePill, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                }

                if let errorText = importError ?? store.lastErrorMessage {
                    Text(errorText)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.accentRose)
                }

                if store.customIRFiles.isEmpty {
                    Text("支持导入第三方立体声/单声道 .wav 脉冲响应（自动重采样与能量归一化，最长 4 秒）")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                } else {
                    VStack(spacing: 6) {
                        ForEach(store.customIRFiles, id: \.self) { filename in
                            let isActive = store.convolverEnabled
                                && store.selectedIRPreset == .customFile
                                && store.customIRFilename == filename
                            HStack(spacing: 10) {
                                Button {
                                    store.selectCustomIR(named: filename)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: isActive ? "checkmark.circle.fill" : "waveform")
                                            .font(.caption)
                                            .foregroundStyle(isActive ? AppTheme.accentPrimary : AppTheme.textSecondary)
                                        Text(filename)
                                            .font(.caption.weight(isActive ? .semibold : .regular))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    try? store.deleteCustomIR(named: filename)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                isActive ? AppTheme.surfaceRowActive : AppTheme.surfaceRow,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        }
                    }
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private var irEnvelopeWaveformCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("脉冲包络波形")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                if store.activeIRDurationSeconds > 0 {
                    Text(String(format: "%.0f ms · 能量归一化", store.activeIRDurationSeconds * 1000))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppTheme.textSecondary)
                } else {
                    Text("直通")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }

            Canvas { context, size in
                let midY = size.height * 0.5
                // Baseline
                var baseLine = Path()
                baseLine.move(to: CGPoint(x: 0, y: midY))
                baseLine.addLine(to: CGPoint(x: size.width, y: midY))
                context.stroke(baseLine, with: .color(AppTheme.textSecondary.opacity(0.22)), lineWidth: 1)

                let bins = store.activeIREnvelope
                guard !bins.isEmpty else { return }
                let barSpacing: CGFloat = 2.0
                let count = CGFloat(bins.count)
                let barWidth = max(1.5, (size.width - barSpacing * (count - 1)) / count)
                let isActive = store.convolverEnabled && store.selectedIRPreset != .off
                let wetScale = CGFloat(isActive ? max(0.25, store.convolverWetMix) : 0.25)

                for (index, amp) in bins.enumerated() {
                    let x = CGFloat(index) * (barWidth + barSpacing)
                    let clamped = CGFloat(min(1.0, max(0.03, amp))) * wetScale
                    let halfH = clamped * (size.height * 0.44)
                    let rect = CGRect(x: x, y: midY - halfH, width: barWidth, height: max(2, halfH * 2))
                    let path = Path(roundedRect: rect, cornerRadius: barWidth * 0.5)
                    let color = isActive
                        ? AppTheme.accentPrimary.opacity(0.35 + 0.65 * Double(amp))
                        : AppTheme.textSecondary.opacity(0.30)
                    context.fill(path, with: .color(color))
                }
            }
            .frame(height: 62)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(AppTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // MARK: - Section 2: AirPods Spatial Head Tracking

    private var spatialHeadTrackingSection: some View {
        let metrics = acousticMetrics
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "airpodspro")
                    .font(.headline)
                    .foregroundStyle(AppTheme.accentMint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AirPods 头部追踪空间音频")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("Woodworth ITD · ILD · 头部阴影声学滤波")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { store.headTrackingEnabled },
                    set: { enabled in
                        store.headTrackingEnabled = enabled
                        motionService.syncWithStore()
                    }
                ))
                .labelsHidden()
                .tint(AppTheme.accentMint)
            }

            // Live Connection Status Pill
            HStack(spacing: 8) {
                Circle()
                    .fill(motionService.isAirPodsConnected ? AppTheme.accentMint : AppTheme.accentSecondary)
                    .frame(width: 8, height: 8)
                Text(motionService.statusMessage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text(motionService.isAirPodsConnected ? "LIVE" : "PREVIEW")
                    .font(.caption2.monospaced().weight(.bold))
                    .foregroundStyle(motionService.isAirPodsConnected ? AppTheme.accentMint : AppTheme.accentSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(AppTheme.surfacePill, in: Capsule())
            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))

            // Interactive 360° Soundstage Compass
            VStack(spacing: 10) {
                soundstageCompass

                // Live Acoustic Telemetry Row
                HStack(spacing: 10) {
                    telemetryPill(
                        title: "声源方位",
                        value: String(format: "%+.0f°", store.virtualSourceAzimuthDeg)
                    )
                    telemetryPill(
                        title: "头部偏航",
                        value: String(format: "%+.0f°", store.headYawDeg)
                    )
                    telemetryPill(
                        title: "ITD / ILD",
                        value: String(format: "%.2fms · %.1fdB", abs(metrics.itdSeconds) * 1000, metrics.ildDB)
                    )
                }
            }

            // Recenter Button
            Button {
                motionService.recenterForward()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "scope")
                    Text("校准正前方（Recenter）")
                        .fontWeight(.semibold)
                }
                .font(.subheadline)
                .foregroundStyle(AppTheme.accentInkForeground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(AppTheme.accentInk, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(TactileScaleButtonStyle())

            // Spatial Strength Slider
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("空间场强 (Spatial Strength)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Text("\(Int((store.spatialStrength * 100).rounded()))%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(AppTheme.accentMint)
                }
                Slider(
                    value: Binding(
                        get: { store.spatialStrength },
                        set: { store.spatialStrength = $0 }
                    ),
                    in: 0...1,
                    step: 0.01
                )
                .tint(AppTheme.accentMint)
            }

            // Manual Head-Turn Preview Slider
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("手动转头预览（无 AirPods 测试）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Text(headTurnDescription(store.headYawDeg))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(AppTheme.accentSecondary)
                }
                Slider(
                    value: Binding(
                        get: { store.headYawDeg },
                        set: { deg in
                            if !store.headTrackingEnabled {
                                store.headTrackingEnabled = true
                                motionService.syncWithStore()
                            }
                            motionService.setManualPreviewYaw(degrees: deg)
                        }
                    ),
                    in: -180...180,
                    step: 1
                )
                .tint(AppTheme.accentSecondary)

                HStack(spacing: 8) {
                    ForEach([-90.0, -45.0, 0.0, 45.0, 90.0], id: \.self) { angle in
                        Button {
                            if !store.headTrackingEnabled && angle != 0 {
                                store.headTrackingEnabled = true
                                motionService.syncWithStore()
                            }
                            motionService.setManualPreviewYaw(degrees: angle)
                        } label: {
                            Text(angle == 0 ? "居中" : String(format: "%+.0f°", angle))
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(
                                    abs(store.headYawDeg - angle) < 3
                                        ? AppTheme.accentInkForeground
                                        : AppTheme.textSecondary
                                )
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    abs(store.headYawDeg - angle) < 3 ? AppTheme.accentInk : AppTheme.surfacePill,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private var soundstageCompass: some View {
        let compassSize: CGFloat = 224
        let orbitRadius: CGFloat = 86

        return ZStack {
            Canvas { context, size in
                let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)

                // Concentric soundstage rings
                for fraction in [0.42, 0.72, 1.0] {
                    let r = orbitRadius * fraction
                    let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                    context.stroke(
                        ring,
                        with: .color(AppTheme.textSecondary.opacity(fraction == 1.0 ? 0.30 : 0.16)),
                        style: StrokeStyle(lineWidth: 1, dash: fraction == 0.72 ? [4, 4] : [])
                    )
                }

                // Crosshair axes
                var axes = Path()
                axes.move(to: CGPoint(x: center.x, y: center.y - orbitRadius))
                axes.addLine(to: CGPoint(x: center.x, y: center.y + orbitRadius))
                axes.move(to: CGPoint(x: center.x - orbitRadius, y: center.y))
                axes.addLine(to: CGPoint(x: center.x + orbitRadius, y: center.y))
                context.stroke(axes, with: .color(AppTheme.textSecondary.opacity(0.14)), lineWidth: 1)

                // Head orientation viewing cone (+yaw = head turns LEFT -> counter-clockwise from 12 o'clock)
                let headAngleRad = (-store.headYawDeg - 90.0) * Double.pi / 180.0
                let coneHalfSpan = 26.0 * Double.pi / 180.0
                var cone = Path()
                cone.move(to: center)
                cone.addArc(
                    center: center,
                    radius: orbitRadius * 0.78,
                    startAngle: .radians(headAngleRad - coneHalfSpan),
                    endAngle: .radians(headAngleRad + coneHalfSpan),
                    clockwise: false
                )
                cone.closeSubpath()
                context.fill(
                    cone,
                    with: .color((store.headTrackingEnabled ? AppTheme.accentMint : AppTheme.textSecondary).opacity(0.18))
                )

                // Head nose pointer arrow
                let arrowTip = CGPoint(
                    x: center.x + cos(headAngleRad) * 34,
                    y: center.y + sin(headAngleRad) * 34
                )
                var pointer = Path()
                pointer.move(to: center)
                pointer.addLine(to: arrowTip)
                context.stroke(
                    pointer,
                    with: .color(store.headTrackingEnabled ? AppTheme.accentMint : AppTheme.textSecondary),
                    style: StrokeStyle(lineWidth: 2.8, lineCap: .round)
                )

                // Virtual sound source position (+azimuth = clockwise / right from 12 o'clock)
                let sourceAngleRad = (store.virtualSourceAzimuthDeg - 90.0) * Double.pi / 180.0
                let sourcePos = CGPoint(
                    x: center.x + cos(sourceAngleRad) * orbitRadius,
                    y: center.y + sin(sourceAngleRad) * orbitRadius
                )

                // Acoustic ray from virtual source to listener
                var ray = Path()
                ray.move(to: center)
                ray.addLine(to: sourcePos)
                context.stroke(
                    ray,
                    with: .color(AppTheme.accentPrimary.opacity(0.45)),
                    style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])
                )

                // Virtual sound source glowing orb
                let glowRect = CGRect(x: sourcePos.x - 16, y: sourcePos.y - 16, width: 32, height: 32)
                context.fill(Path(ellipseIn: glowRect), with: .color(AppTheme.accentPrimary.opacity(0.24)))
                let orbRect = CGRect(x: sourcePos.x - 10, y: sourcePos.y - 10, width: 20, height: 20)
                context.fill(Path(ellipseIn: orbRect), with: .color(AppTheme.accentPrimary))
                context.stroke(Path(ellipseIn: orbRect), with: .color(.white.opacity(0.9)), lineWidth: 1.6)
            }
            .frame(width: compassSize, height: compassSize)

            // Cardinal direction labels
            Text("前 0°")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .offset(y: -orbitRadius - 18)
            Text("后 180°")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .offset(y: orbitRadius + 18)
            Text("左")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .offset(x: -orbitRadius - 16)
            Text("右")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .offset(x: orbitRadius + 16)

            // Center listener head badge
            ZStack {
                Circle()
                    .fill(AppTheme.surfaceRowActive)
                    .frame(width: 38, height: 38)
                    .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 1))
                Image(systemName: "headphones")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(store.headTrackingEnabled ? AppTheme.accentMint : AppTheme.textSecondary)
            }
            .rotationEffect(.degrees(-store.headYawDeg))
        }
        .frame(width: compassSize, height: compassSize + 24)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let center = CGPoint(x: compassSize * 0.5, y: (compassSize + 24) * 0.5)
                    let dx = value.location.x - center.x
                    let dy = value.location.y - center.y
                    // 0° = top (0, -1), +90° = right (+1, 0), -90° = left (-1, 0)
                    let angleDeg = atan2(dx, -dy) * 180.0 / Double.pi
                    store.virtualSourceAzimuthDeg = angleDeg.rounded()
                }
        )
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            Text("拖动紫色声源点调整 360° 虚拟声场方位")
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary)
        }
    }

    private func telemetryPill(title: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary)
            Text(value)
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .padding(.horizontal, 6)
        .background(AppTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func headTurnDescription(_ yawDeg: Double) -> String {
        if abs(yawDeg) < 2 { return "正前方 0°" }
        return yawDeg > 0
            ? String(format: "向左转 %.0f°", yawDeg)
            : String(format: "向右转 %.0f°", abs(yawDeg))
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let firstURL = urls.first else { return }
            do {
                _ = try store.importCustomIR(from: firstURL)
                importError = nil
            } catch {
                importError = error.localizedDescription
            }
        case .failure(let error):
            importError = error.localizedDescription
        }
    }
}
