import SwiftUI

struct FanControlTabView: View {
    @ObservedObject var thermalFan: ThermalFanService
    @ObservedObject var settings: AppSettings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Live Thermal & Fan Header Cards
                HStack(spacing: 10) {
                    tempCard("CPU", avg: thermalFan.state.cpuTempC, peak: thermalFan.state.cpuPeakTempC, icon: "cpu")
                    tempCard("GPU", avg: thermalFan.state.gpuTempC, peak: thermalFan.state.gpuPeakTempC, icon: "rectangle.3.group")
                }

                // Live Fans list
                if thermalFan.state.fans.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "wind.snow")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Không phát hiện quạt vật lý")
                                .font(.callout.weight(.semibold))
                            Text("Máy Mac này thuộc dòng Fanless (không quạt), chỉ hiển thị cảm biến nhiệt độ.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                } else {
                    VStack(spacing: 8) {
                        ForEach(thermalFan.state.fans) { fan in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Label(fan.name, systemImage: "fanblades.fill")
                                        .font(.caption.weight(.semibold))
                                    Spacer()
                                    Text("\(Int(fan.currentRPM.rounded())) RPM")
                                        .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                                        .foregroundStyle(.teal)
                                    Text("(\(Int(fan.speedPercent.rounded()))%)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                ProgressView(value: fan.speedPercent, total: 100)
                                    .tint(.teal)
                                HStack {
                                    Text("Min: \(Int(fan.minRPM)) RPM")
                                    Spacer()
                                    let appliedTarget = thermalFan.state.appliedTargetRPMByFan[fan.id] ?? fan.targetRPM
                                    Text("Target: \(Int(appliedTarget.rounded())) RPM")
                                    Spacer()
                                    Text("Max: \(Int(fan.maxRPM)) RPM")
                                }
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }

                    // Helper Status Banner
                    helperBanner

                    // Mode & Presets
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Chế độ quạt", selection: Binding(
                            get: { settings.fanMode },
                            set: { newVal in
                                settings.fanMode = newVal
                                thermalFan.applySettingsNow()
                            }
                        )) {
                            ForEach(FanControlMode.allCases) { m in
                                Text(m.displayName).tag(m)
                            }
                        }
                        .pickerStyle(.segmented)

                        HStack(spacing: 6) {
                            presetBtn("macOS Auto", id: "auto")
                            presetBtn("Yên tĩnh", id: "silent")
                            presetBtn("Cân bằng", id: "balanced")
                            presetBtn("Mát mẻ", id: "cool")
                            presetBtn("Max", id: "max")
                        }
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))

                    // Auto Curve Configuration
                    if settings.fanMode == .customCurve {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Đường cong tự động theo nhiệt độ")
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Picker("Nguồn nhiệt", selection: Binding(
                                    get: { settings.fanTempSource },
                                    set: { val in
                                        settings.fanTempSource = val
                                        thermalFan.applySettingsNow()
                                    }
                                )) {
                                    ForEach(FanTempSource.allCases) { src in
                                        Text(src.displayName).tag(src)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 145)
                            }

                            FanCurveChartView(
                                startTemp: settings.fanStartTemp,
                                maxTemp: settings.fanMaxTemp,
                                minPercent: settings.fanMinPercent,
                                maxPercent: settings.fanMaxPercent,
                                currentTemp: thermalFan.state.activeControlTempC
                            )
                            .frame(height: 110)

                            sliderRow(
                                title: "Nhiệt độ bắt đầu tăng tốc quạt",
                                valueText: "\(Int(settings.fanStartTemp))°C",
                                value: $settings.fanStartTemp,
                                range: 35...80,
                                tint: .orange,
                                onSlide: {
                                    if settings.fanMaxTemp < settings.fanStartTemp + 8 {
                                        settings.fanMaxTemp = min(100, settings.fanStartTemp + 8)
                                    }
                                },
                                onCommit: {
                                    thermalFan.applySettingsNow()
                                }
                            )

                            sliderRow(
                                title: "Nhiệt độ quạt đạt tốc độ tối đa",
                                valueText: "\(Int(settings.fanMaxTemp))°C",
                                value: $settings.fanMaxTemp,
                                range: 55...100,
                                tint: .red,
                                onSlide: {
                                    if settings.fanStartTemp > settings.fanMaxTemp - 8 {
                                        settings.fanStartTemp = max(35, settings.fanMaxTemp - 8)
                                    }
                                },
                                onCommit: {
                                    thermalFan.applySettingsNow()
                                }
                            )

                            sliderRow(
                                title: "Tốc độ quạt tối thiểu",
                                valueText: "\(Int(settings.fanMinPercent))%",
                                value: $settings.fanMinPercent,
                                range: 0...80,
                                tint: .teal,
                                onSlide: {
                                    if settings.fanMaxPercent < settings.fanMinPercent {
                                        settings.fanMaxPercent = settings.fanMinPercent
                                    }
                                },
                                onCommit: {
                                    thermalFan.applySettingsNow()
                                }
                            )

                            sliderRow(
                                title: "Tốc độ quạt tối đa",
                                valueText: "\(Int(settings.fanMaxPercent))%",
                                value: $settings.fanMaxPercent,
                                range: 20...100,
                                tint: .blue,
                                onSlide: {
                                    if settings.fanMinPercent > settings.fanMaxPercent {
                                        settings.fanMinPercent = settings.fanMaxPercent
                                    }
                                },
                                onCommit: {
                                    thermalFan.applySettingsNow()
                                }
                            )
                        }
                        .padding(10)
                        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                    } else if settings.fanMode == .manualFixed {
                        VStack(alignment: .leading, spacing: 8) {
                            sliderRow(
                                title: "Tốc độ quạt cố định (Manual)",
                                valueText: "\(Int(settings.fanManualPercent))%",
                                value: $settings.fanManualPercent,
                                range: 0...100,
                                tint: .teal
                            ) {
                                thermalFan.applySettingsNow()
                            }
                        }
                        .padding(10)
                        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            .padding(14)
        }
    }

    private var helperBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: thermalFan.state.helperInstalled ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                .foregroundStyle(thermalFan.state.helperInstalled ? .green : .orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(thermalFan.state.helperInstalled ? "Fan SMC Helper đang hoạt động" : "Cần cài Fan Helper để ghi tốc độ quạt")
                    .font(.caption.weight(.semibold))
                Text(thermalFan.state.helperStatusMessage.isEmpty
                     ? "macOS yêu cầu quyền root (LaunchDaemon) để ghi tốc độ quạt vào AppleSMC."
                     : thermalFan.state.helperStatusMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if thermalFan.state.helperInstalled {
                Button("Gỡ") {
                    thermalFan.uninstallPrivilegedHelper()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button("Cài đặt") {
                    thermalFan.installPrivilegedHelper()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background((thermalFan.state.helperInstalled ? Color.green : Color.orange).opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }

    private func tempCard(_ title: String, avg: Double, peak: Double, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("Nhiệt độ \(title)", systemImage: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1f°C", avg))
                    .font(.system(.title2, design: .rounded).weight(.bold).monospacedDigit())
                    .foregroundStyle(avg >= 82 ? .red : (avg >= 68 ? .orange : .green))
            }
            Text(String(format: "Peak: %.1f°C", peak))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private func presetBtn(_ label: String, id: String) -> some View {
        Button(label) {
            settings.applyFanPreset(id)
            thermalFan.applySettingsNow()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .frame(maxWidth: .infinity)
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        tint: Color,
        onSlide: (() -> Void)? = nil,
        onCommit: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                    .font(.caption)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(tint)
            }
            Slider(value: value, in: range, step: 1) { editing in
                if !editing {
                    onSlide?()
                    onCommit()
                }
            }
            .tint(tint)
            .onChange(of: value.wrappedValue) { _, _ in
                onSlide?()
            }
        }
    }
}

struct FanCurveChartView: View {
    let startTemp: Double
    let maxTemp: Double
    let minPercent: Double
    let maxPercent: Double
    let currentTemp: Double

    private let minXTemp = 30.0
    private let maxXTemp = 105.0

    var body: some View {
        Canvas { ctx, size in
            let padL: CGFloat = 28
            let padR: CGFloat = 10
            let padT: CGFloat = 10
            let padB: CGFloat = 20
            let plotW = size.width - padL - padR
            let plotH = size.height - padT - padB

            func pt(_ temp: Double, _ pct: Double) -> CGPoint {
                let x = padL + CGFloat((temp - minXTemp) / (maxXTemp - minXTemp)) * plotW
                let y = padT + CGFloat(1.0 - (pct / 100.0)) * plotH
                return CGPoint(x: x, y: y)
            }

            // Grid lines
            for pct in [0.0, 50.0, 100.0] {
                let y = pt(minXTemp, pct).y
                var line = Path()
                line.move(to: CGPoint(x: padL, y: y))
                line.addLine(to: CGPoint(x: size.width - padR, y: y))
                ctx.stroke(line, with: .color(.secondary.opacity(0.2)), lineWidth: 0.8)
                ctx.draw(Text("\(Int(pct))%").font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary),
                         at: CGPoint(x: 13, y: y))
            }
            for t in [40.0, 60.0, 80.0, 100.0] {
                let x = pt(t, 0).x
                var line = Path()
                line.move(to: CGPoint(x: x, y: padT))
                line.addLine(to: CGPoint(x: x, y: padT + plotH))
                ctx.stroke(line, with: .color(.secondary.opacity(0.15)), lineWidth: 0.8)
                ctx.draw(Text("\(Int(t))°").font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary),
                         at: CGPoint(x: x, y: size.height - 8))
            }

            // Curve path
            let p0 = pt(minXTemp, minPercent)
            let p1 = pt(startTemp, minPercent)
            let p2 = pt(max(startTemp + 5, maxTemp), maxPercent)
            let p3 = pt(maxXTemp, maxPercent)

            var fillPath = Path()
            fillPath.move(to: CGPoint(x: padL, y: padT + plotH))
            fillPath.addLine(to: p0)
            fillPath.addLine(to: p1)
            fillPath.addLine(to: p2)
            fillPath.addLine(to: p3)
            fillPath.addLine(to: CGPoint(x: size.width - padR, y: padT + plotH))
            fillPath.closeSubpath()
            ctx.fill(fillPath, with: .linearGradient(
                Gradient(colors: [Color.teal.opacity(0.30), Color.teal.opacity(0.03)]),
                startPoint: CGPoint(x: 0, y: padT),
                endPoint: CGPoint(x: 0, y: padT + plotH)
            ))

            var curve = Path()
            curve.move(to: p0)
            curve.addLine(to: p1)
            curve.addLine(to: p2)
            curve.addLine(to: p3)
            ctx.stroke(curve, with: .color(.teal), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

            // Start & Max anchor dots
            for anchor in [p1, p2] {
                let r = CGRect(x: anchor.x - 3.5, y: anchor.y - 3.5, width: 7, height: 7)
                ctx.fill(Path(ellipseIn: r), with: .color(.teal))
            }

            // Live current temperature dot
            let clampedT = min(maxXTemp, max(minXTemp, currentTemp))
            let ratio: Double
            if clampedT <= startTemp { ratio = 0 }
            else if clampedT >= max(startTemp + 5, maxTemp) { ratio = 1 }
            else { ratio = (clampedT - startTemp) / (max(startTemp + 5, maxTemp) - startTemp) }
            let curPct = minPercent + ratio * (maxPercent - minPercent)
            let livePt = pt(clampedT, curPct)
            let halo = CGRect(x: livePt.x - 6, y: livePt.y - 6, width: 12, height: 12)
            let dot = CGRect(x: livePt.x - 3.5, y: livePt.y - 3.5, width: 7, height: 7)
            ctx.fill(Path(ellipseIn: halo), with: .color(.orange.opacity(0.3)))
            ctx.fill(Path(ellipseIn: dot), with: .color(.orange))
        }
        .background(.background.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}
