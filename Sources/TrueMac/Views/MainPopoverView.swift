import SwiftUI
import AppKit

enum TrueMacTab: String, CaseIterable, Identifiable {
    case overview = "Tổng quan"
    case processes = "Tiến trình"
    case storage = "SSD"
    case terminal = "Terminal"
    case remote = "Remote"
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
        case .terminal: return "terminal.fill"
        case .remote: return "iphone.radiowaves.left.and.right"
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
    @ObservedObject var diskBenchmark: DiskBenchmarkService
    @ObservedObject var terminalCommands: TerminalCommandService
    @ObservedObject var remoteService: LANRemoteService
    @ObservedObject var dropShelf: DropShelfService
    @ObservedObject var appUpdater: AppUpdateService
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
            HStack(spacing: 3) {
                ForEach(TrueMacTab.allCases) { tab in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            navigation.selectedTab = tab
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 10))
                            Text(tab.rawValue)
                                .font(.system(size: 10.5, weight: .semibold))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 2)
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
                        cleaner: storageCleaner,
                        benchmark: diskBenchmark
                    )
                case .terminal:
                    TerminalCommandsView(service: terminalCommands)
                case .remote:
                    RemoteTabView(remote: remoteService, settings: settings, dropShelf: dropShelf)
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
                    AboutDonateTabView(updater: appUpdater)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 760, height: 670)
    }
}
