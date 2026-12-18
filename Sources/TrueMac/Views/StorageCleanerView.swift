import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct StorageCleanerView: View {
    @ObservedObject var systemMonitor: SystemMonitorService
    @ObservedObject var cleaner: StorageCleanerService
    @ObservedObject var benchmark: DiskBenchmarkService

    @State private var mode: StorageToolMode = .junk
    @State private var expandedCategories: Set<JunkCategoryKind> = []
    @State private var showCleanJunkConfirm: Bool = false
    @State private var showTrashLargeConfirm: Bool = false
    @State private var showTrashDuplicatesConfirm: Bool = false
    @State private var showUninstallAppConfirm: Bool = false
    @State private var duplicateAllCopiesWarning: Bool = false
    @State private var appSearchQuery: String = ""

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "dd/MM/yy"
        return df
    }()

    var body: some View {
        VStack(spacing: 0) {
            // Top SSD Summary + Tool Mode Switcher
            VStack(spacing: 10) {
                ssdSummaryCard

                HStack(spacing: 6) {
                    ForEach(StorageToolMode.allCases) { m in
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                mode = m
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: m.icon)
                                    .font(.caption)
                                Text(m.rawValue)
                                    .font(.caption.weight(.semibold))
                                if let badge = badgeText(for: m) {
                                    Text(badge)
                                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(mode == m ? Color.white.opacity(0.24) : Color.orange.opacity(0.18), in: Capsule())
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(mode == m ? Color.orange : Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(mode == m ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !cleaner.lastActionMessage.isEmpty {
                    HStack(spacing: 7) {
                        Image(systemName: cleaner.lastActionIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(cleaner.lastActionIsError ? .orange : .green)
                            .font(.caption)
                        Text(cleaner.lastActionMessage)
                            .font(.caption.weight(.medium))
                            .lineLimit(2)
                        Spacer()
                        Button {
                            cleaner.lastActionMessage = ""
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background((cleaner.lastActionIsError ? Color.orange : Color.green).opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Divider()

            // Active Sub-Tool Content
            switch mode {
            case .junk:
                junkCleanerPane
            case .largeFiles:
                largeFilesPane
            case .duplicates:
                duplicateFilesPane
            case .speedTest:
                speedBenchmarkPane
            case .uninstaller:
                uninstallerPane
            }
        }
        .onAppear {
            if !cleaner.junkHasScanned && !cleaner.isScanningJunk {
                cleaner.scanSystemJunk()
            }
        }
        .alert("Xác nhận dọn dẹp rác hệ thống?", isPresented: $showCleanJunkConfirm) {
            Button("Hủy", role: .cancel) {}
            Button("Dọn dẹp (\(StorageCleanerService.formatBytes(cleaner.selectedJunkBytes)))", role: .destructive) {
                cleaner.cleanSelectedJunk()
            }
        } message: {
            Text("Sẽ dọn \(cleaner.selectedJunkCount) mục rác đã chọn (bộ nhớ đệm, logs, thùng rác). Các bộ cài .dmg/.pkg sẽ được đưa an toàn vào Thùng rác.")
        }
        .alert("Đưa các file lớn vào Thùng rác?", isPresented: $showTrashLargeConfirm) {
            Button("Hủy", role: .cancel) {}
            Button("Đưa vào Thùng rác (\(StorageCleanerService.formatBytes(cleaner.selectedLargeBytes)))", role: .destructive) {
                let ids = Set(cleaner.largeFiles.filter(\.isSelected).map(\.id))
                cleaner.trashLargeFiles(ids: ids)
            }
        } message: {
            Text("Sẽ chuyển \(cleaner.selectedLargeCount) file đã chọn vào Thùng rác macOS. Bạn vẫn có thể khôi phục lại từ Thùng rác nếu cần.")
        }
        .alert(
            duplicateAllCopiesWarning ? "Cảnh báo: Bạn đã chọn XÓA TẤT CẢ bản sao của một nhóm!" : "Đưa các bản file trùng lặp vào Thùng rác?",
            isPresented: $showTrashDuplicatesConfirm
        ) {
            Button("Hủy", role: .cancel) {}
            Button("Đưa vào Thùng rác (\(StorageCleanerService.formatBytes(cleaner.selectedDuplicateBytes)))", role: .destructive) {
                cleaner.trashSelectedDuplicates()
            }
        } message: {
            Text(duplicateAllCopiesWarning
                 ? "Có ít nhất một nhóm file trùng lặp bạn đang chọn xóa hết mọi bản (kể cả bản gốc). Toàn bộ sẽ được đưa vào Thùng rác."
                 : "Sẽ chuyển \(cleaner.selectedDuplicateCount) file trùng lặp vào Thùng rác macOS và giữ lại bản gốc an toàn.")
        }
        .alert("Gỡ bỏ hoàn toàn \(cleaner.selectedUninstallApp?.name ?? "ứng dụng")?", isPresented: $showUninstallAppConfirm) {
            Button("Hủy", role: .cancel) {}
            Button("Gỡ sạch (\(StorageCleanerService.formatBytes(cleaner.selectedLeftoverBytes)))", role: .destructive) {
                cleaner.uninstallSelectedApp()
            }
        } message: {
            Text("Sẽ thoát ứng dụng (nếu đang chạy) và đưa \(cleaner.selectedLeftoverCount) mục đã chọn gồm gói .app cùng các tệp rác đi kèm vào Thùng rác macOS.")
        }
    }

    // MARK: - Top SSD Summary Card

    private var ssdSummaryCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Ổ cứng hệ thống (SSD)", systemImage: "internaldrive.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.orange)
                Spacer()
                Text(String(format: "Còn trống %.1f GB / %.0f GB", systemMonitor.stats.diskFreeGB, systemMonitor.stats.diskTotalGB))
                    .font(.caption.monospacedDigit().weight(.bold))
            }
            ProgressView(value: systemMonitor.stats.diskUsedPercent, total: 100)
                .tint(systemMonitor.stats.diskUsedPercent >= 85 ? .red : .orange)
            HStack {
                Text(String(format: "Đã sử dụng %.1f%%", systemMonitor.stats.diskUsedPercent))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("An toàn 100% • File người dùng luôn đưa vào Thùng rác")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private func badgeText(for m: StorageToolMode) -> String? {
        switch m {
        case .junk:
            return cleaner.totalJunkBytes > 0 ? StorageCleanerService.formatBytes(cleaner.totalJunkBytes) : nil
        case .largeFiles:
            return cleaner.largeFiles.isEmpty ? nil : "\(cleaner.largeFiles.count)"
        case .duplicates:
            return cleaner.duplicateGroups.isEmpty ? nil : "\(cleaner.duplicateGroups.count)"
        case .speedTest:
            if let r = benchmark.lastResult {
                return String(format: "%.0f MB/s", r.seqReadMBps)
            }
            return nil
        case .uninstaller:
            return cleaner.installedApps.isEmpty ? nil : "\(cleaner.installedApps.count)"
        }
    }

    // MARK: - Pane 1: System Junk Cleaner

    private var junkCleanerPane: some View {
        VStack(spacing: 0) {
            // Controls strip
            HStack(spacing: 8) {
                if cleaner.isScanningJunk {
                    ProgressView().controlSize(.small)
                }
                Text(cleaner.junkStatusText.isEmpty ? "Nhấn Quét rác để phân tích bộ nhớ đệm, logs và thùng rác." : cleaner.junkStatusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if cleaner.isScanningJunk {
                    Button("Dừng") { cleaner.cancelJunkScan() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    Button {
                        cleaner.scanSystemJunk()
                    } label: {
                        Label("Quét lại", systemImage: "arrow.clockwise")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider()

            if cleaner.isScanningJunk && cleaner.junkItems.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    ProgressView()
                    Text("Đang quét bộ nhớ đệm ứng dụng, trình duyệt, logs & thùng rác...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            } else if cleaner.junkItems.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(.green)
                    Text("Máy Mac của bạn đang rất gọn sạch!")
                        .font(.subheadline.weight(.semibold))
                    Text("Không phát hiện bộ nhớ đệm hay rác hệ thống đáng kể.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(JunkCategoryKind.allCases) { category in
                            let catItems = cleaner.junkItems.filter { $0.category == category }
                            if !catItems.isEmpty {
                                junkCategoryCard(category: category, items: catItems)
                            }
                        }
                    }
                    .padding(12)
                }
            }

            Divider()

            // Bottom Clean Action Bar
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Đã chọn \(cleaner.selectedJunkCount) mục")
                        .font(.caption.weight(.semibold))
                    Text("Sẽ giải phóng \(StorageCleanerService.formatBytes(cleaner.selectedJunkBytes))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.orange)
                }
                Spacer()
                Button {
                    showCleanJunkConfirm = true
                } label: {
                    if cleaner.isCleaningJunk {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Đang dọn...")
                        }
                    } else {
                        Label("Dọn dẹp (\(StorageCleanerService.formatBytes(cleaner.selectedJunkBytes)))", systemImage: "sparkles")
                            .font(.caption.weight(.bold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(cleaner.selectedJunkCount == 0 || cleaner.isCleaningJunk || cleaner.isScanningJunk)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private func junkCategoryCard(category: JunkCategoryKind, items: [JunkItem]) -> some View {
        let totalCatBytes = items.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let selectedCount = items.filter(\.isSelected).count
        let allSelected = selectedCount == items.count
        let isExpanded = expandedCategories.contains(category)

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    cleaner.toggleJunkCategory(category, selected: !allSelected)
                } label: {
                    Image(systemName: allSelected ? "checkmark.square.fill" : (selectedCount > 0 ? "minus.square.fill" : "square"))
                        .foregroundStyle(selectedCount > 0 ? .orange : .secondary)
                        .font(.callout)
                }
                .buttonStyle(.plain)

                Image(systemName: category.icon)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1) {
                    Text(category.rawValue)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text("\(items.count) mục • Đã chọn \(selectedCount)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Text(StorageCleanerService.formatBytes(totalCatBytes))
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(.primary)

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        if isExpanded {
                            expandedCategories.remove(category)
                        } else {
                            expandedCategories.insert(category)
                        }
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            if isExpanded {
                Divider().padding(.horizontal, 10)
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        HStack(spacing: 8) {
                            Button {
                                cleaner.toggleJunkItem(item.id)
                            } label: {
                                Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(item.isSelected ? .orange : .secondary)
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)

                            Text(item.name)
                                .font(.caption)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Spacer()

                            Text(StorageCleanerService.formatBytes(item.sizeBytes))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)

                            Button {
                                cleaner.revealInFinder(item.url)
                            } label: {
                                Image(systemName: "folder")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Mở trong Finder")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                    }
                }
                .padding(.bottom, 4)
            }
        }
        .background(.quaternary.opacity(0.42), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Pane 2: Large Files Finder

    private var largeFilesPane: some View {
        VStack(spacing: 0) {
            // Filter bar
            HStack(spacing: 8) {
                Picker("Thư mục", selection: $cleaner.largeScope) {
                    ForEach(ScanScopePreset.allCases) { scope in
                        Text(scope == .custom && cleaner.largeCustomFolder != nil
                             ? "Thư mục: \(cleaner.largeCustomFolder!.lastPathComponent)"
                             : scope.rawValue)
                            .tag(scope)
                    }
                }
                .labelsHidden()
                .frame(width: 165)

                Button {
                    cleaner.pickCustomFolder(forLarge: true)
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Chọn thư mục tùy ý để quét")

                Picker("Tối thiểu", selection: $cleaner.largeMinSizeMB) {
                    Text("≥ 50 MB").tag(50)
                    Text("≥ 100 MB").tag(100)
                    Text("≥ 250 MB").tag(250)
                    Text("≥ 500 MB").tag(500)
                    Text("≥ 1 GB").tag(1024)
                }
                .labelsHidden()
                .frame(width: 96)

                Spacer()

                if cleaner.isScanningLarge {
                    Button("Dừng") { cleaner.cancelLargeScan() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    Button {
                        cleaner.scanLargeFiles()
                    } label: {
                        Label("Quét file lớn", systemImage: "magnifyingglass")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            if !cleaner.largeStatusText.isEmpty {
                HStack(spacing: 6) {
                    if cleaner.isScanningLarge {
                        ProgressView().controlSize(.mini)
                    }
                    Text(cleaner.largeStatusText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
            }

            Divider()

            if !cleaner.largeHasScanned && !cleaner.isScanningLarge {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "doc.badge.arrow.up")
                        .font(.system(size: 34))
                        .foregroundStyle(.orange)
                    Text("Tìm các tệp tin chiếm nhiều dung lượng nhất")
                        .font(.subheadline.weight(.semibold))
                    Text("Chọn thư mục và ngưỡng dung lượng rồi bấm \"Quét file lớn\".")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Bắt đầu quét ngay") {
                        cleaner.scanLargeFiles()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    Spacer()
                }
            } else if cleaner.largeFiles.isEmpty && !cleaner.isScanningLarge {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(.green)
                    Text("Không tìm thấy file nào ≥ \(cleaner.largeMinSizeMB) MB")
                        .font(.subheadline.weight(.semibold))
                    Text("Thử giảm ngưỡng xuống 50 MB hoặc chọn thư mục khác.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(cleaner.largeFiles) { item in
                            HStack(spacing: 8) {
                                Button {
                                    cleaner.toggleLargeFile(item.id)
                                } label: {
                                    Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(item.isSelected ? .orange : .secondary)
                                }
                                .buttonStyle(.plain)

                                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                                    .resizable()
                                    .frame(width: 22, height: 22)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.name)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    HStack(spacing: 6) {
                                        Text(item.directoryPath)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.head)
                                        if let dt = item.modifiedDate {
                                            Text("• \(Self.dateFormatter.string(from: dt))")
                                                .font(.system(size: 9.5, design: .monospaced))
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                }

                                Spacer()

                                Text(StorageCleanerService.formatBytes(item.sizeBytes))
                                    .font(.caption.monospacedDigit().weight(.bold))
                                    .foregroundStyle(.orange)

                                Button {
                                    cleaner.revealInFinder(item.url)
                                } label: {
                                    Image(systemName: "folder")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .help("Mở vị trí file trong Finder")

                                Button {
                                    cleaner.trashLargeFiles(ids: [item.id])
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .help("Đưa file này vào Thùng rác")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(12)
                }
            }

            Divider()

            // Bottom batch action bar
            HStack {
                Text(cleaner.selectedLargeCount > 0
                     ? "Đã chọn \(cleaner.selectedLargeCount) file (\(StorageCleanerService.formatBytes(cleaner.selectedLargeBytes)))"
                     : "Tổng cộng \(cleaner.largeFiles.count) file lớn (\(StorageCleanerService.formatBytes(cleaner.totalLargeBytes)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    showTrashLargeConfirm = true
                } label: {
                    Label("Đưa đã chọn vào Thùng rác", systemImage: "trash")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
                .disabled(cleaner.selectedLargeCount == 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
    }

    // MARK: - Pane 3: Duplicate Files Finder

    private var duplicateFilesPane: some View {
        VStack(spacing: 0) {
            // Controls bar
            HStack(spacing: 8) {
                Picker("Thư mục", selection: $cleaner.duplicateScope) {
                    ForEach(ScanScopePreset.allCases) { scope in
                        Text(scope == .custom && cleaner.duplicateCustomFolder != nil
                             ? "Thư mục: \(cleaner.duplicateCustomFolder!.lastPathComponent)"
                             : scope.rawValue)
                            .tag(scope)
                    }
                }
                .labelsHidden()
                .frame(width: 165)

                Button {
                    cleaner.pickCustomFolder(forLarge: false)
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Chọn thư mục tùy ý để tìm file trùng lặp")

                Picker("Từ", selection: $cleaner.duplicateMinSizeKB) {
                    Text("≥ 100 KB").tag(100)
                    Text("≥ 1 MB").tag(1024)
                    Text("≥ 10 MB").tag(10_240)
                }
                .labelsHidden()
                .frame(width: 92)

                Spacer()

                if cleaner.isScanningDuplicates {
                    Button("Dừng") { cleaner.cancelDuplicateScan() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    Button {
                        cleaner.scanDuplicateFiles()
                    } label: {
                        Label("Tìm trùng lặp", systemImage: "doc.on.doc")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            if !cleaner.duplicateStatusText.isEmpty {
                HStack(spacing: 6) {
                    if cleaner.isScanningDuplicates {
                        ProgressView().controlSize(.mini)
                    }
                    Text(cleaner.duplicateStatusText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
            }

            Divider()

            if !cleaner.duplicatesHasScanned && !cleaner.isScanningDuplicates {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "doc.on.doc.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(.orange)
                    Text("Quét file trùng lặp chuẩn xác 100% (SHA-256)")
                        .font(.subheadline.weight(.semibold))
                    Text("So sánh 3 lớp (Dung lượng → Mã băm nhanh → SHA-256 toàn phần) để tìm chính xác các tệp giống hệt nhau.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    Button("Quét thư mục \(cleaner.duplicateScope.rawValue)") {
                        cleaner.scanDuplicateFiles()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    Spacer()
                }
            } else if cleaner.duplicateGroups.isEmpty && !cleaner.isScanningDuplicates {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(.green)
                    Text("Không có tệp trùng lặp nào!")
                        .font(.subheadline.weight(.semibold))
                    Text("Tất cả tệp tin trong thư mục này đều là duy nhất.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            } else {
                // Smart-select ribbon
                HStack(spacing: 8) {
                    Button {
                        cleaner.smartSelectDuplicatesKeepOriginals()
                    } label: {
                        Label("Chọn tự động (Giữ 1 bản gốc)", systemImage: "wand.and.stars")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Bỏ chọn hết") {
                        cleaner.deselectAllDuplicates()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(cleaner.selectedDuplicateCount == 0)

                    Spacer()

                    Text("Lãng phí: \(StorageCleanerService.formatBytes(cleaner.totalDuplicateWastedBytes))")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(.orange)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.quaternary.opacity(0.3))

                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(cleaner.duplicateGroups) { group in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("\(group.files.count) bản giống hệt nhau • \(StorageCleanerService.formatBytes(group.fileSize)) / file")
                                        .font(.caption.weight(.bold))
                                    Spacer()
                                    Text("Tiết kiệm \(StorageCleanerService.formatBytes(group.wastedBytes))")
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.orange)
                                }
                                .padding(.horizontal, 10)
                                .padding(.top, 7)

                                Divider().padding(.horizontal, 8)

                                ForEach(group.files) { entry in
                                    HStack(spacing: 8) {
                                        Button {
                                            cleaner.toggleDuplicateFile(groupID: group.id, fileID: entry.id)
                                        } label: {
                                            Image(systemName: entry.isSelected ? "checkmark.square.fill" : "square")
                                                .foregroundStyle(entry.isSelected ? .red : .secondary)
                                        }
                                        .buttonStyle(.plain)

                                        Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path))
                                            .resizable()
                                            .frame(width: 18, height: 18)

                                        VStack(alignment: .leading, spacing: 1) {
                                            HStack(spacing: 5) {
                                                Text(entry.name)
                                                    .font(.caption.weight(.medium))
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                                if entry.isOriginal {
                                                    Text("Bản gốc")
                                                        .font(.system(size: 9, weight: .bold))
                                                        .padding(.horizontal, 5)
                                                        .padding(.vertical, 1)
                                                        .background(Color.green.opacity(0.18), in: Capsule())
                                                        .foregroundStyle(.green)
                                                }
                                            }
                                            Text(entry.directoryPath)
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.head)
                                        }

                                        Spacer()

                                        Button {
                                            cleaner.revealInFinder(entry.url)
                                        } label: {
                                            Image(systemName: "folder")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help("Mở trong Finder")
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                }
                            }
                            .padding(.bottom, 5)
                            .background(.quaternary.opacity(0.42), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .padding(12)
                }
            }

            Divider()

            // Bottom trash duplicates bar
            HStack {
                Text(cleaner.selectedDuplicateCount > 0
                     ? "Đã chọn \(cleaner.selectedDuplicateCount) bản trùng (\(StorageCleanerService.formatBytes(cleaner.selectedDuplicateBytes)))"
                     : "Chưa chọn bản trùng nào")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    duplicateAllCopiesWarning = cleaner.duplicateGroups.contains { g in
                        !g.files.isEmpty && g.files.allSatisfy(\.isSelected)
                    }
                    showTrashDuplicatesConfirm = true
                } label: {
                    Label("Đưa bản trùng vào Thùng rác", systemImage: "trash")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
                .disabled(cleaner.selectedDuplicateCount == 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
    }

    // MARK: - Pane 4: Real NVMe / SSD Disk Speed Benchmark (F_NOCACHE)

    private var speedBenchmarkPane: some View {
        ScrollView {
            VStack(spacing: 12) {
                // Volume & Size Controls
                HStack(spacing: 8) {
                    Picker("Ổ đĩa", selection: $benchmark.selectedVolumePath) {
                        ForEach(benchmark.volumes) { vol in
                            Text("\(vol.isInternal ? "SSD" : "USB") • \(vol.name)")
                                .tag(vol.url.path)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 185)
                    .disabled(benchmark.isRunning)

                    Button {
                        benchmark.refreshVolumes()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(benchmark.isRunning)
                    .help("Làm mới danh sách ổ đĩa gắn ngoài")

                    Picker("Dung lượng thử", selection: $benchmark.testSizeMB) {
                        Text("256 MB").tag(256)
                        Text("512 MB").tag(512)
                        Text("1 GB").tag(1024)
                        Text("2 GB").tag(2048)
                    }
                    .labelsHidden()
                    .frame(width: 92)
                    .disabled(benchmark.isRunning)

                    Spacer()

                    if benchmark.isRunning {
                        Button("Dừng đo") {
                            benchmark.cancelBenchmark()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        Button {
                            benchmark.startBenchmark()
                        } label: {
                            Label("Bắt đầu đo", systemImage: "play.fill")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                    }
                }

                if !benchmark.errorMessage.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.caption)
                        Text(benchmark.errorMessage)
                            .font(.caption)
                        Spacer()
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                }

                // Live Progress Strip
                if benchmark.isRunning {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            ProgressView().controlSize(.mini)
                            Text(benchmark.phase.rawValue)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                            Spacer()
                            Text("\(Int((benchmark.progress * 100).rounded()))%")
                                .font(.caption.monospacedDigit().weight(.bold))
                        }
                        ProgressView(value: benchmark.progress, total: 1.0)
                            .tint(.orange)
                    }
                    .padding(9)
                    .background(.quaternary.opacity(0.42), in: RoundedRectangle(cornerRadius: 10))
                }

                // Dual Speedometer Dials (Sequential Write & Sequential Read)
                HStack(spacing: 12) {
                    DiskSpeedGaugeCard(
                        title: "GHI TUẦN TỰ (WRITE)",
                        subtitle: "F_NOCACHE • fsync",
                        speedMBps: benchmark.isRunning ? benchmark.liveWriteMBps : (benchmark.lastResult?.seqWriteMBps ?? 0),
                        maxScaleMBps: 7500,
                        accent: .cyan,
                        secondaryAccent: .blue
                    )

                    DiskSpeedGaugeCard(
                        title: "ĐỌC TUẦN TỰ (READ)",
                        subtitle: "F_NOCACHE • Direct",
                        speedMBps: benchmark.isRunning ? benchmark.liveReadMBps : (benchmark.lastResult?.seqReadMBps ?? 0),
                        maxScaleMBps: 7500,
                        accent: .green,
                        secondaryAccent: .mint
                    )
                }

                // Random 4K Performance Row (IOPS & MB/s)
                if let res = benchmark.lastResult {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Random 4K Write")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(String(format: "%.1f MB/s", res.rand4KWriteMBps))
                                    .font(.callout.monospacedDigit().weight(.bold))
                                    .foregroundStyle(.cyan)
                                Text(String(format: "• %.0f IOPS", res.rand4KWriteIOPS))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.quaternary.opacity(0.42), in: RoundedRectangle(cornerRadius: 10))

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Random 4K Read")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(String(format: "%.1f MB/s", res.rand4KReadMBps))
                                    .font(.callout.monospacedDigit().weight(.bold))
                                    .foregroundStyle(.green)
                                Text(String(format: "• %.0f IOPS", res.rand4KReadIOPS))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.quaternary.opacity(0.42), in: RoundedRectangle(cornerRadius: 10))
                    }
                }

                // Benchmark History
                if !benchmark.history.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label("Lịch sử đo tốc độ gần đây", systemImage: "clock.arrow.circlepath")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Xóa lịch sử") {
                                benchmark.clearHistory()
                            }
                            .buttonStyle(.plain)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }

                        ForEach(benchmark.history) { item in
                            HStack(spacing: 8) {
                                Text(item.volumeName)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text("\(item.testSizeMB) MB")
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(.secondary.opacity(0.16), in: Capsule())
                                Spacer()
                                Text(String(format: "W %.0f MB/s", item.seqWriteMBps))
                                    .font(.caption.monospacedDigit().weight(.bold))
                                    .foregroundStyle(.cyan)
                                Text(String(format: "R %.0f MB/s", item.seqReadMBps))
                                    .font(.caption.monospacedDigit().weight(.bold))
                                    .foregroundStyle(.green)
                                Text(Self.dateFormatter.string(from: item.date))
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                        }
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                } else {
                    Text("Đo trực tiếp tốc độ phần cứng NVMe/SSD không qua RAM Cache (F_NOCACHE + fsync) và tự động xóa tệp thử ngay sau khi xong.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                }
            }
            .padding(14)
        }
        .onAppear {
            benchmark.refreshVolumes()
        }
    }

    // MARK: - Pane 5: Deep App Uninstaller (AppCleaner Style)

    private var uninstallerPane: some View {
        let q = appSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filteredApps = cleaner.installedApps.filter { app in
            q.isEmpty || app.name.lowercased().contains(q) || app.bundleID.lowercased().contains(q)
        }

        return VStack(spacing: 0) {
            // Top Drop Zone + Search + Picker
            VStack(spacing: 7) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Tìm ứng dụng đã cài (hoặc kéo .app vào đây)...", text: $appSearchQuery)
                            .textFieldStyle(.plain)
                            .font(.caption)
                        if !appSearchQuery.isEmpty {
                            Button {
                                appSearchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))

                    Button {
                        cleaner.pickAppToUninstall()
                    } label: {
                        Label("Chọn .app...", systemImage: "folder")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        cleaner.loadInstalledApps(force: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Quét lại thư mục Applications")
                }

                // Compact Drag-and-Drop Strip
                HStack(spacing: 8) {
                    Image(systemName: cleaner.isTargetedForAppDrop ? "arrow.down.app.fill" : "square.and.arrow.down")
                        .font(.caption)
                        .foregroundStyle(cleaner.isTargetedForAppDrop ? .orange : .secondary)
                    Text(cleaner.isTargetedForAppDrop
                         ? "Thả ứng dụng (.app) vào đây để quét toàn bộ file tàn dư!"
                         : "Kéo thả file .app từ Finder / Applications vào đây hoặc chọn từ danh sách bên dưới")
                        .font(.system(size: 10.5))
                        .foregroundStyle(cleaner.isTargetedForAppDrop ? .orange : .secondary)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(
                            cleaner.isTargetedForAppDrop ? Color.orange : Color.secondary.opacity(0.25),
                            style: StrokeStyle(lineWidth: cleaner.isTargetedForAppDrop ? 1.8 : 1.0, dash: [5, 3])
                        )
                        .background(
                            (cleaner.isTargetedForAppDrop ? Color.orange.opacity(0.12) : Color.secondary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        )
                )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider()

            // Split Master-Detail: Left Installed Apps | Right Leftover Inspector
            HStack(spacing: 0) {
                // Left column: Installed Apps List
                Group {
                    if cleaner.isLoadingApps && cleaner.installedApps.isEmpty {
                        VStack(spacing: 8) {
                            Spacer()
                            ProgressView().controlSize(.small)
                            Text("Đang liệt kê ứng dụng...")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    } else if filteredApps.isEmpty {
                        VStack(spacing: 6) {
                            Spacer()
                            Text("Không thấy ứng dụng nào")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 3) {
                                ForEach(filteredApps) { app in
                                    let isSelected = (cleaner.selectedUninstallApp?.url.path == app.url.path)
                                    Button {
                                        cleaner.selectAppForUninstall(app)
                                    } label: {
                                        HStack(spacing: 7) {
                                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                                                .resizable()
                                                .frame(width: 22, height: 22)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(app.name)
                                                    .font(.caption.weight(isSelected ? .bold : .medium))
                                                    .lineLimit(1)
                                                Text(app.bundleID.isEmpty ? app.url.lastPathComponent : app.bundleID)
                                                    .font(.system(size: 9, design: .monospaced))
                                                    .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.tertiary))
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                            }
                                            Spacer()
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(isSelected ? Color.orange : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                                        .foregroundStyle(isSelected ? .white : .primary)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(8)
                        }
                    }
                }
                .frame(width: 225)

                Divider()

                // Right column: Leftover Files Checklist & Clean Uninstall
                VStack(spacing: 0) {
                    if let selectedApp = cleaner.selectedUninstallApp {
                        // Selected App Header
                        HStack(spacing: 10) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: selectedApp.url.path))
                                .resizable()
                                .frame(width: 32, height: 32)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 5) {
                                    Text(selectedApp.name)
                                        .font(.subheadline.weight(.bold))
                                        .lineLimit(1)
                                    if !selectedApp.version.isEmpty {
                                        Text("v\(selectedApp.version)")
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(.secondary.opacity(0.16), in: Capsule())
                                    }
                                    if cleaner.isAppCurrentlyRunning(selectedApp) {
                                        Text("Đang chạy")
                                            .font(.system(size: 9, weight: .bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.green.opacity(0.18), in: Capsule())
                                            .foregroundStyle(.green)
                                    }
                                }
                                Text(selectedApp.bundleID.isEmpty ? selectedApp.url.path : selectedApp.bundleID)
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(.quaternary.opacity(0.35))

                        Divider()

                        if cleaner.isScanningLeftovers {
                            VStack(spacing: 8) {
                                Spacer()
                                ProgressView().controlSize(.small)
                                Text("Đang quét Application Support, Caches, Preferences, Containers & LaunchAgents...")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 16)
                                Spacer()
                            }
                        } else if cleaner.leftoverItems.isEmpty {
                            VStack(spacing: 6) {
                                Spacer()
                                Text("Không tìm thấy tệp liên quan.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                        } else {
                            ScrollView {
                                LazyVStack(spacing: 4) {
                                    ForEach(cleaner.leftoverItems) { item in
                                        HStack(spacing: 7) {
                                            Button {
                                                cleaner.toggleLeftoverItem(item.id)
                                            } label: {
                                                Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                                                    .foregroundStyle(item.isSelected ? .red : .secondary)
                                                    .font(.caption)
                                            }
                                            .buttonStyle(.plain)

                                            VStack(alignment: .leading, spacing: 1) {
                                                HStack(spacing: 5) {
                                                    Text(item.name)
                                                        .font(.caption.weight(.medium))
                                                        .lineLimit(1)
                                                        .truncationMode(.middle)
                                                    Text(item.category.rawValue)
                                                        .font(.system(size: 8.5, weight: .bold))
                                                        .padding(.horizontal, 5)
                                                        .padding(.vertical, 1)
                                                        .background(item.category == .appBundle ? Color.orange.opacity(0.2) : Color.secondary.opacity(0.16), in: Capsule())
                                                        .foregroundStyle(item.category == .appBundle ? .orange : .secondary)
                                                }
                                                Text(item.url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                                    .font(.system(size: 9, design: .monospaced))
                                                    .foregroundStyle(.tertiary)
                                                    .lineLimit(1)
                                                    .truncationMode(.head)
                                            }

                                            Spacer()

                                            Text(StorageCleanerService.formatBytes(item.sizeBytes))
                                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(.secondary)

                                            Button {
                                                cleaner.revealInFinder(item.url)
                                            } label: {
                                                Image(systemName: "folder")
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                            .buttonStyle(.plain)
                                            .help("Mở trong Finder")
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(.quaternary.opacity(0.38), in: RoundedRectangle(cornerRadius: 7))
                                    }
                                }
                                .padding(10)
                            }
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Đã chọn \(cleaner.selectedLeftoverCount)/\(cleaner.leftoverItems.count) mục")
                                    .font(.caption.weight(.semibold))
                                Text("Giải phóng \(StorageCleanerService.formatBytes(cleaner.selectedLeftoverBytes))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.red)
                            }
                            Spacer()
                            Button {
                                showUninstallAppConfirm = true
                            } label: {
                                if cleaner.isUninstallingApp {
                                    HStack(spacing: 5) {
                                        ProgressView().controlSize(.small)
                                        Text("Đang gỡ...")
                                    }
                                } else {
                                    Label("Gỡ bỏ hoàn toàn", systemImage: "trash.fill")
                                        .font(.caption.weight(.bold))
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                            .controlSize(.small)
                            .disabled(cleaner.selectedLeftoverCount == 0 || cleaner.isScanningLeftovers || cleaner.isUninstallingApp)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    } else {
                        VStack(spacing: 8) {
                            Spacer()
                            Image(systemName: "xmark.app.fill")
                                .font(.system(size: 34))
                                .foregroundStyle(.orange)
                            Text("Gỡ ứng dụng sạch sâu (như AppCleaner)")
                                .font(.subheadline.weight(.semibold))
                            Text("Chọn một ứng dụng bên trái hoặc kéo thả tệp .app vào khung phía trên để quét sạch toàn bộ file rác đi kèm.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                            Spacer()
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            cleaner.loadInstalledApps()
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $cleaner.isTargetedForAppDrop) { providers in
            guard let provider = providers.first else { return false }
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    cleaner.inspectDroppedOrSelectedApp(at: url)
                }
            }
            return true
        }
    }
}

private struct DiskSpeedGaugeCard: View {
    let title: String
    let subtitle: String
    let speedMBps: Double
    let maxScaleMBps: Double
    let accent: Color
    let secondaryAccent: Color

    private var normalized: Double {
        guard speedMBps > 0 else { return 0 }
        // Non-linear scale so both 500 MB/s USB SSDs and 6000 MB/s NVMe drives read clearly!
        return min(1.0, pow(speedMBps / maxScaleMBps, 0.72))
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.secondary)

            ZStack {
                Circle()
                    .trim(from: 0.14, to: 0.86)
                    .stroke(Color.secondary.opacity(0.18), style: StrokeStyle(lineWidth: 11, lineCap: .round))
                    .rotationEffect(.degrees(90))

                Circle()
                    .trim(from: 0.14, to: 0.14 + 0.72 * normalized)
                    .stroke(
                        LinearGradient(colors: [accent, secondaryAccent], startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: 11, lineCap: .round)
                    )
                    .rotationEffect(.degrees(90))
                    .animation(.easeOut(duration: 0.25), value: normalized)

                VStack(spacing: 1) {
                    Text(speedMBps > 0 ? String(format: "%.0f", speedMBps) : "—")
                        .font(.system(size: 26, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(speedMBps > 0 ? accent : .secondary)
                    Text("MB/s")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 126, height: 112)

            Text(subtitle)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }
}
