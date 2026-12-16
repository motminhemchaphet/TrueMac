import SwiftUI
import AppKit

struct ProcessInspectorView: View {
    @ObservedObject var navigation: DashboardNavigation
    @ObservedObject var systemMonitor: SystemMonitorService
    @ObservedObject var processMonitor: ProcessMonitorService

    @State private var searchText: String = ""

    private var selectedKind: ResourceProcessKind {
        navigation.selectedProcessKind
    }

    private var accentColor: Color {
        switch selectedKind {
        case .cpu: return .blue
        case .gpu: return .purple
        case .ram: return .green
        }
    }

    private var currentItems: [ProcessUsageItem] {
        let base: [ProcessUsageItem]
        switch selectedKind {
        case .cpu: base = processMonitor.topCPU
        case .gpu: base = processMonitor.topGPU
        case .ram: base = processMonitor.topRAM
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(q) || "\($0.pid)".contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top Summary & Resource Switcher
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(accentColor.opacity(0.18))
                            .frame(width: 36, height: 36)
                        Image(systemName: selectedKind.icon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(accentColor)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(headerTitle)
                            .font(.subheadline.weight(.bold))
                        Text(headerSubtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Text(headerValue)
                        .font(.system(.title2, design: .rounded).weight(.bold).monospacedDigit())
                        .foregroundStyle(accentColor)

                    Button {
                        processMonitor.sampleNow()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Làm mới danh sách tiến trình")
                }
                .padding(10)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))

                HStack(spacing: 8) {
                    Picker("Tài nguyên", selection: $navigation.selectedProcessKind) {
                        ForEach(ResourceProcessKind.allCases) { kind in
                            Label(kind.rawValue, systemImage: kind.icon).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack(spacing: 4) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Lọc tên / PID...", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.caption)
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 7))
                    .frame(width: 155)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Divider()

            // Process List (Highest First)
            if currentItems.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: selectedKind.icon)
                        .font(.largeTitle)
                        .foregroundStyle(.tertiary)
                    Text(processMonitor.isSampling ? "Đang đo tiến trình..." : "Không có tiến trình nào phù hợp")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(currentItems.enumerated()), id: \.element.id) { index, item in
                            processRow(rank: index + 1, item: item)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
        .onAppear {
            processMonitor.startMonitoring()
        }
        .onDisappear {
            processMonitor.stopMonitoring()
        }
    }

    private func processRow(rank: Int, item: ProcessUsageItem) -> some View {
        let barRatio = progressRatio(for: item)
        let isSelfOrSystemCore = (item.pid <= 1 || item.pid == ProcessInfo.processInfo.processIdentifier)

        return HStack(spacing: 9) {
            // Rank
            Text("#\(rank)")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(rank <= 3 ? accentColor : .secondary)
                .frame(width: 24, alignment: .trailing)

            // Process Icon
            processIconView(item)
                .frame(width: 22, height: 22)

            // Name + Progress Bar + PID
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 12, weight: rank <= 3 ? .semibold : .medium))
                        .lineLimit(1)
                    Text("PID \(item.pid)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    Spacer()
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(accentColor.opacity(0.14))
                        Capsule()
                            .fill(barColor(ratio: barRatio))
                            .frame(width: max(3, geo.size.width * CGFloat(min(1.0, max(0.0, barRatio)))))
                    }
                }
                .frame(height: 4)
            }

            // Right Metric Readout (Fixed width so rows align cleanly)
            VStack(alignment: .trailing, spacing: 0) {
                Text(primaryMetricText(for: item))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(rank == 1 ? accentColor : .primary)
                Text(secondaryMetricText(for: item))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 78, alignment: .trailing)

            // Quick Quit / Force Quit Menu
            if !isSelfOrSystemCore {
                Menu {
                    Button("Đóng tiến trình (Quit)") {
                        processMonitor.quitProcess(item, force: false)
                    }
                    Button("Buộc thoát (Force Quit)", role: .destructive) {
                        processMonitor.quitProcess(item, force: true)
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary.opacity(0.65))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 18)
                .help("Đóng / Buộc thoát \(item.name)")
            } else {
                Spacer().frame(width: 18)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(rank <= 3 ? accentColor.opacity(0.06) : Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Metric Formatting

    private var headerTitle: String {
        switch selectedKind {
        case .cpu: return "Tiến trình ngốn CPU cao nhất"
        case .gpu: return "Tiến trình đang dùng GPU cao nhất"
        case .ram: return "Tiến trình chiếm RAM nhiều nhất"
        }
    }

    private var headerSubtitle: String {
        switch selectedKind {
        case .cpu: return "Tổng \(systemMonitor.stats.cpuCoreCount) nhân CPU • Sắp xếp từ cao xuống thấp"
        case .gpu: return "\(systemMonitor.stats.gpuName) (\(systemMonitor.stats.gpuCoreCount) nhân) • Metal / IOKit"
        case .ram: return String(format: "Đang dùng %.1f / %.0f GB RAM • Chuẩn Activity Monitor", systemMonitor.stats.ramUsedGB, systemMonitor.stats.ramTotalGB)
        }
    }

    private var headerValue: String {
        switch selectedKind {
        case .cpu: return String(format: "%.1f%%", systemMonitor.stats.cpuTotalPercent)
        case .gpu: return String(format: "%.0f%%", systemMonitor.stats.gpuTotalPercent)
        case .ram: return String(format: "%.0f%%", systemMonitor.stats.ramUsedPercent)
        }
    }

    private func primaryMetricText(for item: ProcessUsageItem) -> String {
        switch selectedKind {
        case .cpu:
            return String(format: "%.1f%%", item.cpuTotalPercent)
        case .gpu:
            return String(format: "%.1f%%", item.gpuPercent)
        case .ram:
            if item.memoryMB >= 1024 {
                return String(format: "%.2f GB", item.memoryMB / 1024.0)
            }
            return String(format: "%.0f MB", item.memoryMB)
        }
    }

    private func secondaryMetricText(for item: ProcessUsageItem) -> String {
        switch selectedKind {
        case .cpu:
            return String(format: "%.0f%% / 1 nhân", item.cpuRawPercent)
        case .gpu:
            return formatDuration(item.gpuTotalSeconds)
        case .ram:
            return String(format: "%.1f%% RAM", item.memoryPercent)
        }
    }

    private func progressRatio(for item: ProcessUsageItem) -> Double {
        switch selectedKind {
        case .cpu:
            let top = max(5.0, currentItems.first?.cpuTotalPercent ?? 100.0)
            return item.cpuTotalPercent / top
        case .gpu:
            let top = max(5.0, currentItems.first?.gpuPercent ?? 100.0)
            if item.gpuPercent > 0.05 {
                return item.gpuPercent / top
            }
            let topSec = max(1.0, currentItems.first?.gpuTotalSeconds ?? 1.0)
            return (item.gpuTotalSeconds / topSec) * 0.35
        case .ram:
            let top = max(100.0, currentItems.first?.memoryMB ?? 1024.0)
            return item.memoryMB / top
        }
    }

    private func barColor(ratio: Double) -> Color {
        if ratio >= 0.85 && selectedKind != .ram { return accentColor }
        return accentColor.opacity(0.85)
    }

    private func formatDuration(_ secs: Double) -> String {
        let total = Int(secs.rounded())
        if total >= 3600 {
            return String(format: "%dh %02dp", total / 3600, (total % 3600) / 60)
        } else if total >= 60 {
            return String(format: "%dp %02ds", total / 60, total % 60)
        }
        return String(format: "%.1fs GPU", secs)
    }

    private func processIconView(_ item: ProcessUsageItem) -> some View {
        let img: NSImage = {
            if let app = NSRunningApplication(processIdentifier: item.pid), let icon = app.icon {
                return icon
            }
            if let bid = item.bundleID,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
            return NSImage(systemSymbolName: "gearshape.2.fill", accessibilityDescription: nil) ?? NSImage()
        }()
        return Image(nsImage: img)
            .resizable()
            .aspectRatio(contentMode: .fit)
    }
}
