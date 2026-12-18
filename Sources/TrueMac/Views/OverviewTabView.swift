import SwiftUI

struct SparklineView: View {
    let values: [Double]
    let color: Color
    let maxValue: Double

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let count = max(values.count, 2)
            let stepX = w / CGFloat(count - 1)

            ZStack {
                Path { path in
                    for (idx, val) in values.enumerated() {
                        let x = CGFloat(idx) * stepX
                        let clamped = min(maxValue, max(0, val)) / maxValue
                        let y = h - CGFloat(clamped) * (h - 4) - 2
                        if idx == 0 {
                            path.move(to: CGPoint(x: x, y: h))
                            path.addLine(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                    path.addLine(to: CGPoint(x: w, y: h))
                    path.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.32), color.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                Path { path in
                    for (idx, val) in values.enumerated() {
                        let x = CGFloat(idx) * stepX
                        let clamped = min(maxValue, max(0, val)) / maxValue
                        let y = h - CGFloat(clamped) * (h - 4) - 2
                        if idx == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(height: 36)
    }
}

struct OverviewTabView: View {
    @ObservedObject var systemMonitor: SystemMonitorService
    @ObservedObject var thermalFan: ThermalFanService
    @ObservedObject var displayManager: DisplayManagerService
    var onOpenProcesses: (ResourceProcessKind) -> Void
    var onOpenStorageTab: () -> Void
    var onOpenDisplayTab: () -> Void
    var onOpenFanTab: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                // Row 1: CPU & GPU (All-core aggregates — click to inspect top processes!)
                HStack(spacing: 10) {
                    Button { onOpenProcesses(.cpu) } label: {
                        metricCard(
                            title: "CPU (\(systemMonitor.stats.cpuCoreCount) nhân)",
                            subtitle: "Bấm để xem Top tiến trình CPU",
                            value: String(format: "%.1f%%", systemMonitor.stats.cpuTotalPercent),
                            detail: String(format: "User %.1f%% • Sys %.1f%%", systemMonitor.stats.cpuUserPercent, systemMonitor.stats.cpuSystemPercent),
                            color: .blue,
                            history: systemMonitor.cpuHistory
                        )
                    }
                    .buttonStyle(.plain)

                    Button { onOpenProcesses(.gpu) } label: {
                        metricCard(
                            title: systemMonitor.stats.gpuCoreCount > 0 ? "GPU (\(systemMonitor.stats.gpuCoreCount) nhân)" : "GPU",
                            subtitle: "Bấm để xem Top tiến trình GPU",
                            value: String(format: "%.0f%%", systemMonitor.stats.gpuTotalPercent),
                            detail: String(format: "Render %.0f%% • Tiler %.0f%%", systemMonitor.stats.gpuRendererPercent, systemMonitor.stats.gpuTilerPercent),
                            color: .purple,
                            history: systemMonitor.gpuHistory
                        )
                    }
                    .buttonStyle(.plain)
                }

                // Per-core CPU mini bars
                if !systemMonitor.stats.cpuPerCorePercent.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Tải từng nhân CPU (\(systemMonitor.stats.cpuCoreCount) cores)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "Tổng: %.1f%%", systemMonitor.stats.cpuTotalPercent))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.blue)
                        }
                        HStack(alignment: .bottom, spacing: 4) {
                            ForEach(Array(systemMonitor.stats.cpuPerCorePercent.enumerated()), id: \.offset) { idx, load in
                                VStack(spacing: 2) {
                                    GeometryReader { geo in
                                        let barH = max(3, geo.size.height * CGFloat(min(100, max(0, load)) / 100.0))
                                        VStack {
                                            Spacer()
                                            RoundedRectangle(cornerRadius: 2.5)
                                                .fill(load > 80 ? Color.red : (load > 50 ? Color.orange : Color.blue))
                                                .frame(height: barH)
                                        }
                                    }
                                    .frame(height: 28)
                                    Text("\(idx + 1)")
                                        .font(.system(size: 8, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                }

                // Row 2: RAM (clickable -> Top RAM processes) & Free Disk
                HStack(spacing: 10) {
                    Button { onOpenProcesses(.ram) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label("RAM", systemImage: "memorychip")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(String(format: "%.0f%%", systemMonitor.stats.ramUsedPercent))
                                    .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                                    .foregroundStyle(.green)
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            ProgressView(value: systemMonitor.stats.ramUsedPercent, total: 100)
                                .tint(.green)
                            Text(String(format: "%.1f / %.0f GB (Wired %.1fG • Comp %.1fG)",
                                        systemMonitor.stats.ramUsedGB,
                                        systemMonitor.stats.ramTotalGB,
                                        systemMonitor.stats.ramWiredGB,
                                        systemMonitor.stats.ramCompressedGB))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity)
                        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)

                    Button(action: onOpenStorageTab) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label("Ổ cứng trống", systemImage: "internaldrive")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(String(format: "%.1f GB", systemMonitor.stats.diskFreeGB))
                                    .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                                    .foregroundStyle(.orange)
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            ProgressView(value: systemMonitor.stats.diskUsedPercent, total: 100)
                                .tint(.orange)
                            Text(String(format: "Đã dùng %.0f%% trên %.0f GB • Bấm để dọn rác",
                                        systemMonitor.stats.diskUsedPercent,
                                        systemMonitor.stats.diskTotalGB))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity)
                        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }

                // Active Display Summary Card
                if let disp = displayManager.primaryDisplay {
                    Button(action: onOpenDisplayTab) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label("Màn hình: \(disp.name)", systemImage: "display")
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Text(disp.isCurrentHiDPI ? "HiDPI \(String(format: "%.0f×", disp.scaleFactor))" : "LoDPI 1×")
                                    .font(.system(size: 10, weight: .bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(disp.isCurrentHiDPI ? Color.blue.opacity(0.2) : Color.gray.opacity(0.2), in: Capsule())
                                    .foregroundStyle(disp.isCurrentHiDPI ? .blue : .secondary)
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            HStack(spacing: 12) {
                                specPill(label: "Phân giải", value: "\(disp.currentWidth)×\(disp.currentHeight)")
                                specPill(label: "Tần số", value: "\(Int(disp.currentRefreshRate.rounded())) Hz")
                                specPill(label: "Tín hiệu", value: "\(disp.activePixelEncoding) \(disp.activeBitDepth)-bit")
                                specPill(label: "Profile", value: disp.activeICCProfileName)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }

                // Thermal & Fan Quick Strip
                Button(action: onOpenFanTab) {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Nhiệt độ CPU")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(String(format: "%.1f°C", thermalFan.state.cpuTempC))
                                .font(.callout.monospacedDigit().weight(.bold))
                                .foregroundStyle(tempColor(thermalFan.state.cpuTempC))
                        }
                        Divider().frame(height: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Nhiệt độ GPU")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(String(format: "%.1f°C", thermalFan.state.gpuTempC))
                                .font(.callout.monospacedDigit().weight(.bold))
                                .foregroundStyle(tempColor(thermalFan.state.gpuTempC))
                        }
                        Divider().frame(height: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Tốc độ Quạt")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            if let fan = thermalFan.state.fans.first {
                                Text("\(Int(fan.currentRPM.rounded())) RPM")
                                    .font(.callout.monospacedDigit().weight(.bold))
                                    .foregroundStyle(.teal)
                            } else {
                                Text("Fanless")
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: "fanblades.fill")
                            .foregroundStyle(.teal)
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            .padding(14)
        }
    }

    private func metricCard(title: String, subtitle: String, value: String, detail: String, color: Color, history: [Double]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(value)
                    .font(.system(.title2, design: .rounded).weight(.bold).monospacedDigit())
                    .foregroundStyle(color)
            }
            SparklineView(values: history, color: color, maxValue: 100)
            Text(detail)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private func specPill(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .lineLimit(1)
        }
    }

    private func tempColor(_ temp: Double) -> Color {
        if temp >= 82 { return .red }
        if temp >= 68 { return .orange }
        return .green
    }
}
