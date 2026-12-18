import SwiftUI
import AppKit

enum TrueMacTab: String, CaseIterable, Identifiable {
    case overview = "Tổng quan"
    case processes = "Tiến trình"
    case storage = "SSD"
    case display = "Màn hình"
    case fan = "Quạt"
    case input = "Bộ gõ"
    case settings = "Cài đặt"
    case about = "Donate"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .processes: return "list.bullet.rectangle.portrait"
        case .storage: return "internaldrive.fill"
        case .display: return "display"
        case .fan: return "fanblades"
        case .input: return "keyboard"
        case .settings: return "slider.horizontal.3"
        case .about: return "heart.fill"
        }
    }
}

@MainActor
final class DashboardNavigation: ObservableObject {
    @Published var selectedTab: TrueMacTab = .overview
    @Published var selectedProcessKind: ResourceProcessKind = .cpu
}

struct MainPopoverView: View {
    @ObservedObject var navigation: DashboardNavigation
    @ObservedObject var settings: AppSettings
    @ObservedObject var systemMonitor: SystemMonitorService
    @ObservedObject var processMonitor: ProcessMonitorService
    @ObservedObject var storageCleaner: StorageCleanerService
    @ObservedObject var thermalFan: ThermalFanService
    @ObservedObject var displayManager: DisplayManagerService
    @ObservedObject var dockService: DockMinimizeService
    @ObservedObject var vietnameseInput: VietnameseInputService
    var onOpenStandaloneWindow: () -> Void
    var onSettingsChanged: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Top Header Bar
            HStack(spacing: 10) {
                if let appIcon = NSApp.applicationIconImage {
                    Image(nsImage: appIcon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 32, height: 32)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 28, height: 28)
                        Image(systemName: "macstudio.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("True Mac")
                        .font(.headline)
                    Text("\(systemMonitor.stats.modelIdentifier) • \(systemMonitor.stats.gpuName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(action: onOpenStandaloneWindow) {
                    Image(systemName: "macwindow.on.rectangle")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Mở thành cửa sổ riêng")

                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Thoát True Mac")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            // Tab Strip
            HStack(spacing: 4) {
                ForEach(TrueMacTab.allCases) { tab in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            navigation.selectedTab = tab
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.icon)
                                .font(.caption)
                            Text(tab.rawValue)
                                .font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(navigation.selectedTab == tab ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(navigation.selectedTab == tab ? .white : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9))
            .padding(.horizontal, 14)
            .padding(.bottom, 8)

            Divider()

            // Active Tab Content
            Group {
                switch navigation.selectedTab {
                case .overview:
                    OverviewTabView(
                        systemMonitor: systemMonitor,
                        thermalFan: thermalFan,
                        displayManager: displayManager,
                        onOpenProcesses: { kind in
                            navigation.selectedProcessKind = kind
                            navigation.selectedTab = .processes
                        },
                        onOpenStorageTab: { navigation.selectedTab = .storage },
                        onOpenDisplayTab: { navigation.selectedTab = .display },
                        onOpenFanTab: { navigation.selectedTab = .fan }
                    )
                case .processes:
                    ProcessInspectorView(
                        navigation: navigation,
                        systemMonitor: systemMonitor,
                        processMonitor: processMonitor
                    )
                case .storage:
                    StorageCleanerView(
                        systemMonitor: systemMonitor,
                        cleaner: storageCleaner
                    )
                case .display:
                    DisplayTabView(displayManager: displayManager)
                case .fan:
                    FanControlTabView(thermalFan: thermalFan, settings: settings)
                case .input:
                    InputMethodTabView(
                        settings: settings,
                        vietnameseInput: vietnameseInput,
                        onSettingsChanged: onSettingsChanged
                    )
                case .settings:
                    SettingsTabView(
                        settings: settings,
                        dockService: dockService,
                        onSettingsChanged: onSettingsChanged
                    )
                case .about:
                    AboutDonateTabView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 660, height: 650)
    }
}
