import MusicCore
import SwiftUI

struct ParametricEQEditorSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var selectedBandID: UUID?

    private static let minLogFreq = log10(ParametricEQBand.minFrequency)
    private static let maxLogFreq = log10(ParametricEQBand.maxFrequency)
    private static let freqGridHz: [Double] = [20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000]
    private static let dbGridValues: [Double] = [18, 12, 6, 0, -6, -12, -18]

    var body: some View {
        let settings = env.equalizerSettings
        let bands = settings.parametricBands
        let activeBand = bands.first(where: { $0.id == selectedBandID }) ?? bands.first

        NavigationStack {
            ZStack {
                PastelMeshBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        headerToggleCard(settings: settings)
                        presetBar
                        interactiveCurveCard(settings: settings, bands: bands, selectedID: activeBand?.id)
                        bandSelectorAndControls(bands: bands, selectedBand: activeBand)
                        stereoAndCrossfeedCard(settings: settings)
                    }
                    .padding(18)
                }
            }
            .navigationTitle("可视化参量 EQ 与声场")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("平直") {
                        applyPreset(.flat)
                    }
                }
            }
            .onAppear {
                if env.equalizerSettings.parametricBands.isEmpty {
                    var next = env.equalizerSettings
                    next.parametricBands = ParametricEQPreset.flat.bands
                    env.equalizerSettings = next
                }
                if selectedBandID == nil {
                    selectedBandID = env.equalizerSettings.parametricBands.first?.id
                }
            }
        }
        .presentationDetents([.large])
    }

    // MARK: - Header Toggle

    private func headerToggleCard(settings: EqualizerSettings) -> some View {
        Toggle(
            isOn: Binding(
                get: { env.equalizerSettings.parametricEQEnabled },
                set: { enabled in
                    var next = env.equalizerSettings
                    next.parametricEQEnabled = enabled
                    if enabled {
                        next.isEnabled = true
                        if next.parametricBands.isEmpty {
                            next.parametricBands = ParametricEQPreset.harmanWarm.bands
                        }
                    }
                    env.equalizerSettings = next
                    if selectedBandID == nil {
                        selectedBandID = next.parametricBands.first?.id
                    }
                }
            )
        ) {
            VStack(alignment: .leading, spacing: 2) {
                Text("启用可视化参量均衡器 (PEQ)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text(
                    settings.parametricEQEnabled
                        ? "已激活 \(settings.parametricBands.filter(\.isActive).count) 个 RBJ Biquad 滤波器 · 拖动频点实时生效"
                        : "开启后支持自由拖动频率、增益与 Q 值"
                )
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .tint(AppTheme.accentPrimary)
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    // MARK: - Presets

    private var presetBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ParametricEQPreset.allCases) { preset in
                    Button {
                        applyPreset(preset)
                    } label: {
                        Text(preset.displayName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(AppTheme.surfacePill, in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Interactive Frequency Response Canvas

    private func interactiveCurveCard(
        settings: EqualizerSettings,
        bands: [ParametricEQBand],
        selectedID: UUID?
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("实时频响曲线 (20 Hz – 20 kHz)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text("±18 dB")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppTheme.textTertiary)
            }

            GeometryReader { geo in
                let size = geo.size
                ZStack {
                    Canvas { ctx, canvasSize in
                        drawGrid(ctx: ctx, size: canvasSize)
                        drawResponseCurves(
                            ctx: ctx,
                            size: canvasSize,
                            bands: bands,
                            selectedID: selectedID,
                            enabled: settings.parametricEQEnabled
                        )
                    }

                    ForEach(Array(bands.enumerated()), id: \.element.id) { index, band in
                        let pt = pointForBand(band, in: size)
                        let isSelected = band.id == selectedID
                        bandHandleView(index: index + 1, band: band, isSelected: isSelected)
                            .position(pt)
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        selectedBandID = band.id
                                        let freq = frequencyForX(value.location.x, width: size.width)
                                        let gain = gainDBForY(value.location.y, height: size.height)
                                        updateBand(id: band.id) { b in
                                            b.frequency = freq
                                            b.gainDB = (gain * 10).rounded() / 10
                                            b.enabled = true
                                        }
                                    }
                            )
                    }
                }
            }
            .frame(height: 220)
            .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(AppTheme.borderHairline, lineWidth: 0.8)
            )

            HStack {
                ForEach(["20", "100", "500", "1k", "5k", "20k"], id: \.self) { label in
                    Text(label)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(AppTheme.textTertiary)
                    if label != "20k" { Spacer() }
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    private func bandHandleView(index: Int, band: ParametricEQBand, isSelected: Bool) -> some View {
        let activeColor: Color = band.enabled ? (isSelected ? AppTheme.accentPrimary : AppTheme.accentMint) : AppTheme.textTertiary
        return ZStack {
            Circle()
                .fill(activeColor.opacity(isSelected ? 0.95 : 0.78))
                .frame(width: isSelected ? 28 : 22, height: isSelected ? 28 : 22)
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(isSelected ? 0.95 : 0.55), lineWidth: isSelected ? 2 : 1)
                )
                .shadow(color: activeColor.opacity(0.45), radius: isSelected ? 6 : 2)
            Text("\(index)")
                .font(.system(size: isSelected ? 11 : 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }

    private func drawGrid(ctx: GraphicsContext, size: CGSize) {
        for hz in Self.freqGridHz {
            let x = xForFrequency(hz, width: size.width)
            var path = Path()
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: size.height))
            ctx.stroke(path, with: .color(Color.white.opacity(0.09)), lineWidth: 0.6)
        }
        for db in Self.dbGridValues {
            let y = yForGainDB(db, height: size.height)
            var path = Path()
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: size.width, y: y))
            let isZero = abs(db) < 0.01
            ctx.stroke(
                path,
                with: .color(Color.white.opacity(isZero ? 0.28 : 0.08)),
                style: StrokeStyle(lineWidth: isZero ? 1.0 : 0.6, dash: isZero ? [] : [3, 3])
            )
        }
    }

    private func drawResponseCurves(
        ctx: GraphicsContext,
        size: CGSize,
        bands: [ParametricEQBand],
        selectedID: UUID?,
        enabled: Bool
    ) {
        let steps = max(80, Int(size.width / 2))
        let zeroY = yForGainDB(0, height: size.height)

        if let selected = bands.first(where: { $0.id == selectedID }), selected.isActive {
            var bandFill = Path()
            var bandStroke = Path()
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                let hz = pow(10.0, Self.minLogFreq + t * (Self.maxLogFreq - Self.minLogFreq))
                let db = selected.magnitudeDB(atFrequency: hz)
                let pt = CGPoint(x: CGFloat(t) * size.width, y: yForGainDB(db, height: size.height))
                if i == 0 {
                    bandFill.move(to: CGPoint(x: pt.x, y: zeroY))
                    bandFill.addLine(to: pt)
                    bandStroke.move(to: pt)
                } else {
                    bandFill.addLine(to: pt)
                    bandStroke.addLine(to: pt)
                }
            }
            bandFill.addLine(to: CGPoint(x: size.width, y: zeroY))
            bandFill.closeSubpath()
            ctx.fill(bandFill, with: .color(AppTheme.accentPrimary.opacity(0.18)))
            ctx.stroke(bandStroke, with: .color(AppTheme.accentPrimary.opacity(0.45)), style: StrokeStyle(lineWidth: 1.1, dash: [4, 3]))
        }

        var combinedPath = Path()
        var fillPath = Path()
        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let hz = pow(10.0, Self.minLogFreq + t * (Self.maxLogFreq - Self.minLogFreq))
            let db = enabled ? EqualizerSettings.combinedParametricMagnitudeDB(bands: bands, atFrequency: hz) : 0.0
            let pt = CGPoint(x: CGFloat(t) * size.width, y: yForGainDB(db, height: size.height))
            if i == 0 {
                combinedPath.move(to: pt)
                fillPath.move(to: CGPoint(x: pt.x, y: zeroY))
                fillPath.addLine(to: pt)
            } else {
                combinedPath.addLine(to: pt)
                fillPath.addLine(to: pt)
            }
        }
        fillPath.addLine(to: CGPoint(x: size.width, y: zeroY))
        fillPath.closeSubpath()

        let strokeColor = enabled ? AppTheme.accentMint : AppTheme.textTertiary
        ctx.fill(fillPath, with: .color(strokeColor.opacity(enabled ? 0.14 : 0.05)))
        ctx.stroke(combinedPath, with: .color(strokeColor), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
    }

    // MARK: - Band Selector & Per-Band Controls

    private func bandSelectorAndControls(
        bands: [ParametricEQBand],
        selectedBand: ParametricEQBand?
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("频段列表 (\(bands.count)/\(EqualizerSettings.maxParametricBandCount))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Button {
                    addNewBand()
                } label: {
                    Label("添加频点", systemImage: "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
                .disabled(bands.count >= EqualizerSettings.maxParametricBandCount)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(bands.enumerated()), id: \.element.id) { idx, band in
                        let isSelected = band.id == selectedBand?.id
                        Button {
                            selectedBandID = band.id
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(band.enabled ? AppTheme.accentMint : AppTheme.textTertiary)
                                    .frame(width: 6, height: 6)
                                Text("#\(idx + 1) \(band.filterType.shortLabel)")
                                    .font(.caption2.weight(.bold))
                                Text(formatFrequency(band.frequency))
                                    .font(.caption2.monospacedDigit())
                            }
                            .foregroundStyle(isSelected ? AppTheme.accentInkForeground : AppTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(isSelected ? AppTheme.accentInk : AppTheme.surfaceRow, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let band = selectedBand {
                Divider().opacity(0.35)

                HStack {
                    Toggle(
                        isOn: Binding(
                            get: { band.enabled },
                            set: { on in
                                updateBand(id: band.id) { $0.enabled = on }
                            }
                        )
                    ) {
                        Text("启用此频点")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    .tint(AppTheme.accentPrimary)

                    Spacer(minLength: 16)

                    Button(role: .destructive) {
                        removeBand(id: band.id)
                    } label: {
                        Label("删除", systemImage: "trash")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentRose)
                    }
                    .disabled(bands.count <= 1)
                }

                Picker(
                    "滤波类型",
                    selection: Binding(
                        get: { band.filterType },
                        set: { nextType in
                            updateBand(id: band.id) { $0.filterType = nextType }
                        }
                    )
                ) {
                    ForEach(ParametricFilterType.allCases) { type in
                        Text(type.displayName).tag(type)
                    }
                }
                .pickerStyle(.segmented)

                VStack(spacing: 10) {
                    sliderRow(
                        label: "频率",
                        valueText: formatFrequency(band.frequency),
                        value: Binding(
                            get: { log10(max(ParametricEQBand.minFrequency, band.frequency)) },
                            set: { logVal in
                                let hz = pow(10.0, logVal)
                                updateBand(id: band.id) { $0.frequency = hz }
                            }
                        ),
                        range: Self.minLogFreq...Self.maxLogFreq
                    )

                    sliderRow(
                        label: "增益",
                        valueText: String(format: "%+.1f dB", band.gainDB),
                        value: Binding(
                            get: { band.gainDB },
                            set: { g in
                                let snapped = (g * 10).rounded() / 10
                                updateBand(id: band.id) { $0.gainDB = snapped }
                            }
                        ),
                        range: ParametricEQBand.minGainDB...ParametricEQBand.maxGainDB
                    )

                    sliderRow(
                        label: "Q 值",
                        valueText: String(format: "%.2f", band.q),
                        value: Binding(
                            get: { band.q },
                            set: { qVal in
                                let snapped = (qVal * 20).rounded() / 20
                                updateBand(id: band.id) { $0.q = snapped }
                            }
                        ),
                        range: ParametricEQBand.minQ...ParametricEQBand.maxQ
                    )
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private func sliderRow(
        label: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: 36, alignment: .leading)
            Slider(value: value, in: range)
                .tint(AppTheme.accentPrimary)
            Text(valueText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(AppTheme.textPrimary)
                .frame(width: 68, alignment: .trailing)
        }
    }

    // MARK: - Feature #3: Crossfeed + Stereo Balance + Mono Downmix

    private func stereoAndCrossfeedCard(settings: EqualizerSettings) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("耳机交叉馈送与立体声控制", systemImage: "headphones.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                if settings.effectiveCrossfeedPreset.isActive {
                    GlassBadge(text: settings.effectiveCrossfeedPreset.displayName, tint: AppTheme.accentPrimary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Bauer / bs2b 交叉馈送预设")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CrossfeedPreset.allCases) { preset in
                            let selected = settings.effectiveCrossfeedPreset == preset
                            Button {
                                var next = env.equalizerSettings
                                next.crossfeedPreset = preset
                                if preset.isActive {
                                    next.isEnabled = true
                                }
                                env.equalizerSettings = next
                            } label: {
                                Text(preset.displayName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(selected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(selected ? AppTheme.accentInk : AppTheme.surfacePill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Text(settings.effectiveCrossfeedPreset.detailSubtitle)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppTheme.textTertiary)
            }

            Divider().opacity(0.35)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("左右声道平衡 (L/R Balance)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Button {
                        var next = env.equalizerSettings
                        next.stereoBalance = 0
                        env.equalizerSettings = next
                    } label: {
                        Text(balanceLabel(settings.stereoBalance))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(abs(settings.stereoBalance) < 0.01 ? AppTheme.textTertiary : AppTheme.accentPrimary)
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: 8) {
                    Text("L").font(.caption2.bold()).foregroundStyle(AppTheme.textSecondary)
                    Slider(
                        value: Binding(
                            get: { env.equalizerSettings.stereoBalance },
                            set: { val in
                                var next = env.equalizerSettings
                                let snapped = (val * 20).rounded() / 20
                                next.stereoBalance = abs(snapped) < 0.03 ? 0 : snapped
                                if abs(next.stereoBalance) >= 0.01 {
                                    next.isEnabled = true
                                }
                                env.equalizerSettings = next
                            }
                        ),
                        in: EqualizerSettings.minBalance...EqualizerSettings.maxBalance
                    )
                    .tint(AppTheme.accentPrimary)
                    Text("R").font(.caption2.bold()).foregroundStyle(AppTheme.textSecondary)
                }
            }

            Divider().opacity(0.35)

            Toggle(
                isOn: Binding(
                    get: { env.equalizerSettings.monoDownmixEnabled },
                    set: { enabled in
                        var next = env.equalizerSettings
                        next.monoDownmixEnabled = enabled
                        if enabled {
                            next.isEnabled = true
                        }
                        env.equalizerSettings = next
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("单声道混缩 (Mono Downmix)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("将左右声道合并为完全一致的单声道输出，适合单耳佩戴耳机")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Helpers

    private func applyPreset(_ preset: ParametricEQPreset) {
        var next = env.equalizerSettings
        let newBands = preset.bands
        next.parametricBands = newBands
        if preset != .flat {
            next.parametricEQEnabled = true
            next.isEnabled = true
        }
        env.equalizerSettings = next
        selectedBandID = newBands.first?.id
    }

    private func addNewBand() {
        var next = env.equalizerSettings
        guard next.parametricBands.count < EqualizerSettings.maxParametricBandCount else { return }
        let defaultFreqs: [Double] = [1000, 250, 4000, 80, 8000, 500, 2000, 12000]
        let freq = defaultFreqs[next.parametricBands.count % defaultFreqs.count]
        let band = ParametricEQBand(filterType: .peaking, frequency: freq, gainDB: 0.0, q: 1.41)
        next.parametricBands.append(band)
        next.parametricEQEnabled = true
        next.isEnabled = true
        env.equalizerSettings = next
        selectedBandID = band.id
    }

    private func removeBand(id: UUID) {
        var next = env.equalizerSettings
        guard next.parametricBands.count > 1 else { return }
        next.parametricBands.removeAll { $0.id == id }
        env.equalizerSettings = next
        if selectedBandID == id {
            selectedBandID = next.parametricBands.first?.id
        }
    }

    private func updateBand(id: UUID, mutate: (inout ParametricEQBand) -> Void) {
        var next = env.equalizerSettings
        guard let idx = next.parametricBands.firstIndex(where: { $0.id == id }) else { return }
        mutate(&next.parametricBands[idx])
        next.parametricEQEnabled = true
        next.isEnabled = true
        env.equalizerSettings = next
    }

    private func xForFrequency(_ hz: Double, width: CGFloat) -> CGFloat {
        let clamped = max(ParametricEQBand.minFrequency, min(ParametricEQBand.maxFrequency, hz))
        let ratio = (log10(clamped) - Self.minLogFreq) / (Self.maxLogFreq - Self.minLogFreq)
        return CGFloat(ratio) * width
    }

    private func frequencyForX(_ x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 1000 }
        let ratio = max(0, min(1, Double(x / width)))
        return pow(10.0, Self.minLogFreq + ratio * (Self.maxLogFreq - Self.minLogFreq))
    }

    private func yForGainDB(_ db: Double, height: CGFloat) -> CGFloat {
        let clamped = max(ParametricEQBand.minGainDB, min(ParametricEQBand.maxGainDB, db))
        let norm = (ParametricEQBand.maxGainDB - clamped) / (ParametricEQBand.maxGainDB - ParametricEQBand.minGainDB)
        return CGFloat(norm) * height
    }

    private func gainDBForY(_ y: CGFloat, height: CGFloat) -> Double {
        guard height > 0 else { return 0 }
        let norm = max(0, min(1, Double(y / height)))
        return ParametricEQBand.maxGainDB - norm * (ParametricEQBand.maxGainDB - ParametricEQBand.minGainDB)
    }

    private func pointForBand(_ band: ParametricEQBand, in size: CGSize) -> CGPoint {
        CGPoint(
            x: xForFrequency(band.frequency, width: size.width),
            y: yForGainDB(band.gainDB, height: size.height)
        )
    }

    private func formatFrequency(_ hz: Double) -> String {
        if hz >= 1000 {
            return String(format: "%.2fkHz", hz / 1000.0)
        }
        return String(format: "%.0f Hz", hz)
    }

    private func balanceLabel(_ balance: Double) -> String {
        if abs(balance) < 0.01 { return "居中" }
        let pct = Int((abs(balance) * 100).rounded())
        return balance < 0 ? "偏左 \(pct)%" : "偏右 \(pct)%"
    }
}
