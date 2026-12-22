import SwiftUI
import AppKit

struct TerminalCommandsView: View {
    @ObservedObject var service: TerminalCommandService

    @State private var searchText: String = ""
    @State private var selectedCategory: String = "Tất cả"
    @State private var isShowingEditor: Bool = false
    @State private var editingID: UUID? = nil

    // Editor form fields
    @State private var formName: String = ""
    @State private var formCommand: String = ""
    @State private var formDirectory: String = ""
    @State private var formCategory: String = "Dev"
    @State private var formTerminal: TerminalAppChoice = .terminalApp
    @State private var formPinned: Bool = false

    private var filteredCommands: [SavedTerminalCommand] {
        service.sortedCommands.filter { item in
            let catOK = (selectedCategory == "Tất cả" || item.category == selectedCategory)
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let searchOK = q.isEmpty
                || item.name.lowercased().contains(q)
                || item.command.lowercased().contains(q)
                || item.category.lowercased().contains(q)
            return catOK && searchOK
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top Controls Bar (Search + Add New)
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Tìm nhanh lệnh Terminal...", text: $searchText)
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
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))

                    Button {
                        service.restoreBuiltInPresets()
                    } label: {
                        Label("Nạp lệnh mẫu", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Bổ sung các lệnh Terminal hữu ích còn thiếu vào danh sách (không ghi đè lệnh tự tạo)")

                    Button {
                        openNewEditor()
                    } label: {
                        Label("Thêm lệnh", systemImage: "plus")
                            .font(.caption.weight(.bold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .controlSize(.small)
                }

                // Category Filter Pills + macOS Terminal Toggle
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(["Tất cả"] + TerminalCommandService.categories, id: \.self) { cat in
                                Button {
                                    selectedCategory = cat
                                } label: {
                                    Text(cat)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 3.5)
                                        .background(selectedCategory == cat ? Color.accentColor : Color.secondary.opacity(0.14), in: Capsule())
                                        .foregroundStyle(selectedCategory == cat ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Text("\(filteredCommands.count)/\(service.commands.count) lệnh")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }

                HStack(spacing: 8) {
                    Toggle("Luôn chạy bằng Terminal của macOS", isOn: $service.preferMacOSTerminalApp)
                        .toggleStyle(.checkbox)
                        .font(.caption.weight(.medium))
                        .help("Khi bật, bấm \"Chạy\" ở mọi lệnh (kể cả lệnh Xem tại đây) sẽ mở trực tiếp ứng dụng Terminal.app của macOS")
                    Spacer()
                    Text(service.preferMacOSTerminalApp ? "Chế độ: Mở bằng Terminal.app" : "Mẹo: bấm biểu tượng >_ trên từng dòng để mở nhanh bằng Terminal.app")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                // Status Toast
                if !service.statusMessage.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: service.statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(service.statusIsError ? .orange : .green)
                        Text(service.statusMessage)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Spacer()
                        Button {
                            service.statusMessage = ""
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background((service.statusIsError ? Color.orange : Color.green).opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 9)

            Divider()

            // Inline Add / Edit Form (stays cleanly inside Popover!)
            if isShowingEditor {
                commandEditorCard
                Divider()
            }

            // Saved Commands List
            if filteredCommands.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text(service.commands.isEmpty ? "Chưa có lệnh Terminal nào được lưu" : "Không tìm thấy lệnh phù hợp")
                        .font(.subheadline.weight(.semibold))
                    Text("Bấm \"+ Thêm lệnh\" để lưu các câu lệnh thường dùng và chạy bằng 1 cú click.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Thêm lệnh đầu tiên") {
                        openNewEditor()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .controlSize(.small)
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(filteredCommands) { cmd in
                            commandRow(cmd)
                        }
                    }
                    .padding(12)
                }
            }

            // Expandable Inline Console Output (when user runs a command in "Chạy ngầm" mode)
            if !service.inlineOutput.isEmpty || service.isRunningInline {
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if service.isRunningInline {
                            ProgressView().controlSize(.mini)
                        } else {
                            Circle()
                                .fill((service.inlineExitCode ?? 0) == 0 ? Color.green : Color.red)
                                .frame(width: 7, height: 7)
                        }
                        Text("Kết quả: \(service.inlineCommandTitle)")
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                        if let code = service.inlineExitCode {
                            Text("exit \(code)")
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background((code == 0 ? Color.green : Color.red).opacity(0.18), in: Capsule())
                        }
                        Spacer()
                        if service.isRunningInline {
                            Button("Dừng") {
                                service.stopInlineCommand()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                            .controlSize(.mini)
                            .help("Dừng tiến trình đang chạy ngầm")
                        }

                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(service.inlineOutput, forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.caption2)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Sao chép kết quả")

                        Button {
                            service.dismissInlineConsole()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Đóng khung kết quả")
                    }

                    ScrollView {
                        Text(service.inlineOutput)
                            .font(.system(size: 10.5, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                    .frame(height: 112)
                    .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(Color(red: 0.85, green: 0.96, blue: 0.88))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.quaternary.opacity(0.35))
            }
        }
    }

    // MARK: - Inline Command Editor

    private var commandEditorCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(editingID == nil ? "Thêm lệnh Terminal mới" : "Chỉnh sửa lệnh Terminal", systemImage: "terminal")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.green)
                Spacer()
                Button("Hủy") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isShowingEditor = false
                    }
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                TextField("Tên gợi nhớ (VD: Deploy Cloudflare, Khởi động Docker...)", text: $formName)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)

                Picker("Nhóm", selection: $formCategory) {
                    ForEach(TerminalCommandService.categories, id: \.self) { c in
                        Text(c).tag(c)
                    }
                }
                .labelsHidden()
                .frame(width: 100)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("Câu lệnh Terminal (hỗ trợ nhiều dòng, pipe |, &&...):")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                TextEditor(text: $formCommand)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(height: 58)
                    .padding(4)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(Color.secondary.opacity(0.28), lineWidth: 1)
                    )
            }

            HStack(spacing: 8) {
                TextField("Thư mục chạy (tuỳ chọn, VD: ~/Projects)", text: $formDirectory)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)

                Button {
                    if let picked = service.pickWorkingDirectory() {
                        formDirectory = picked
                    }
                } label: {
                    Image(systemName: "folder")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Chọn thư mục làm việc")

                Picker("Chạy bằng", selection: $formTerminal) {
                    ForEach(TerminalAppChoice.allCases) { t in
                        Text(t.displayName).tag(t)
                    }
                }
                .labelsHidden()
                .frame(width: 145)
            }

            HStack {
                Toggle("Ghim lên đầu & Menu chuột phải", isOn: $formPinned)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Spacer()
                Button {
                    saveEditorForm()
                } label: {
                    Label(editingID == nil ? "Lưu lệnh" : "Cập nhật", systemImage: "checkmark")
                        .font(.caption.weight(.bold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.small)
                .disabled(formName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          formCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.42))
    }

    // MARK: - Command Row Card

    private func commandRow(_ cmd: SavedTerminalCommand) -> some View {
        HStack(spacing: 10) {
            // Pin button
            Button {
                service.togglePin(cmd.id)
            } label: {
                Image(systemName: cmd.isPinned ? "star.fill" : "star")
                    .font(.caption)
                    .foregroundStyle(cmd.isPinned ? .yellow : .secondary.opacity(0.55))
            }
            .buttonStyle(.plain)
            .help(cmd.isPinned ? "Bỏ ghim" : "Ghim lên đầu danh sách")

            // Title + command preview
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(cmd.name)
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                    Text(cmd.category)
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.16), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                    let effectiveChoice = service.preferMacOSTerminalApp ? .terminalApp : cmd.terminalChoice
                    Text(effectiveChoice == .inlineOutput ? "Xem tại đây" : effectiveChoice.displayName)
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background((effectiveChoice == .inlineOutput ? Color.teal : Color.secondary).opacity(0.15), in: Capsule())
                        .foregroundStyle(effectiveChoice == .inlineOutput ? Color.teal : Color.secondary)
                    if !cmd.workingDirectory.isEmpty {
                        Text(cmd.workingDirectory)
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Text("$ \(cmd.command.replacingOccurrences(of: "\n", with: " ; "))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(cmd.command)
            }

            Spacer(minLength: 4)

            // Action Buttons (Run / Run in Terminal.app / Copy / Edit / Delete)
            HStack(spacing: 5) {
                Button {
                    service.runCommand(cmd)
                } label: {
                    Label("Chạy", systemImage: "play.fill")
                        .font(.caption.weight(.bold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.small)
                .help(service.preferMacOSTerminalApp ? "Mở Terminal.app của macOS và chạy lệnh này" : "Chạy lệnh theo chế độ \(cmd.terminalChoice.displayName)")

                if cmd.terminalChoice != .terminalApp && !service.preferMacOSTerminalApp {
                    Button {
                        service.runCommand(cmd, forceMacOSTerminal: true)
                    } label: {
                        Image(systemName: "terminal")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Chạy trực tiếp bằng Terminal của macOS")
                }

                Button {
                    service.copyCommandToClipboard(cmd)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Sao chép câu lệnh")

                Button {
                    openEditEditor(cmd)
                } label: {
                    Image(systemName: "pencil")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Chỉnh sửa lệnh")

                Button {
                    service.deleteCommand(cmd.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Xóa lệnh này")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.42), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Form Helpers

    private func openNewEditor() {
        editingID = nil
        formName = ""
        formCommand = ""
        formDirectory = ""
        formCategory = selectedCategory == "Tất cả" ? "Dev" : selectedCategory
        formTerminal = .terminalApp
        formPinned = false
        withAnimation(.easeInOut(duration: 0.15)) {
            isShowingEditor = true
        }
    }

    private func openEditEditor(_ cmd: SavedTerminalCommand) {
        editingID = cmd.id
        formName = cmd.name
        formCommand = cmd.command
        formDirectory = cmd.workingDirectory
        formCategory = cmd.category
        formTerminal = cmd.terminalChoice
        formPinned = cmd.isPinned
        withAnimation(.easeInOut(duration: 0.15)) {
            isShowingEditor = true
        }
    }

    private func saveEditorForm() {
        let name = formName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cmdText = formCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        let dir = formDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !cmdText.isEmpty else { return }

        if let id = editingID, var existing = service.commands.first(where: { $0.id == id }) {
            existing.name = name
            existing.command = cmdText
            existing.workingDirectory = dir
            existing.category = formCategory
            existing.terminalChoice = formTerminal
            existing.isPinned = formPinned
            service.updateCommand(existing)
        } else {
            let newItem = SavedTerminalCommand(
                name: name,
                command: cmdText,
                workingDirectory: dir,
                category: formCategory,
                terminalChoice: formTerminal,
                isPinned: formPinned
            )
            service.addCommand(newItem)
        }
        withAnimation(.easeInOut(duration: 0.15)) {
            isShowingEditor = false
        }
    }
}
