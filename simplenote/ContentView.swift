import SwiftUI
import UniformTypeIdentifiers
import Markdown
import PhotosUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var openFiles: [OpenedFile] = []
    @State private var activeFileID: UUID?
    @State private var text: String = ""
    @State private var isPreview = false
    @State private var showImporter = false
    @State private var showFileSwitcher = false
    @State private var showExporter = false
    @State private var showRenameAlert = false
    @State private var newFileName = ""
    @State private var saveGeneration = 0
    @State private var textViewRef: UITextView?
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false

    // 表格输入相关
    @State private var showTableAlert = false
    @State private var tableSizeStr = "3x3"

    // 图片插入 token 与失败提示
    @State private var imageInsertToken = UUID()
    @State private var showImageInsertError = false

    // 外部修改检测
    @State private var showExternalChangeAlert = false
    @State private var pendingDiskContent: String = ""

    // 光标记忆：旁路变量，不触发 SwiftUI 重渲染
    @State private var currentCursorPosition: Int = 0
    /// 传给 MarkdownTextView 的恢复令牌；变化时触发一次光标恢复。
    @State private var restoreCursorRequest: Int? = nil

    private var activeFile: OpenedFile? {
        openFiles.first { $0.id == activeFileID }
    }

    private func flushCurrentFile() {
        guard let index = openFiles.firstIndex(where: { $0.id == activeFileID }) else { return }
        openFiles[index].content = text
        // 光标随内容一起落盘（当前光标以旁路变量为准）
        openFiles[index].cursorPosition = currentCursorPosition

        let file = openFiles[index]
        guard FileManager.default.fileExists(atPath: file.url.path) else {
            removeActiveFileAndAdvance()
            return
        }

        let id = file.id
        let url = file.url
        let content = openFiles[index].content
        openFiles[index].lastKnownModDate = Date()

        Persistence.save(files: openFiles, activeID: activeFileID)

        Task.detached(priority: .utility) {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                let diskDate = attrs?[.modificationDate] as? Date
                await MainActor.run {
                    if let i = openFiles.firstIndex(where: { $0.id == id }) {
                        openFiles[i].isDirty = false
                        if let d = diskDate { openFiles[i].lastKnownModDate = d }
                    }
                }
            } catch {
                print("写盘失败: \(error)")
                await MainActor.run {
                    if let i = openFiles.firstIndex(where: { $0.id == id }) {
                        openFiles[i].isDirty = true
                    }
                }
            }
        }
    }

    private func removeActiveFileAndAdvance() {
        guard let id = activeFileID else { return }
        openFiles.removeAll { $0.id == id }
        if let next = openFiles.first {
            activeFileID = next.id
            text = next.content
            currentCursorPosition = next.cursorPosition
            restoreCursorRequest = next.cursorPosition
        } else {
            activeFileID = nil
            text = ""
            currentCursorPosition = 0
            restoreCursorRequest = nil
        }
        Persistence.save(files: openFiles, activeID: activeFileID)
    }

    private func switchTo(_ file: OpenedFile) {
        flushCurrentFile()
        if !FileManager.default.fileExists(atPath: file.url.path) {
            openFiles.removeAll { $0.id == file.id }
            if let next = openFiles.first {
                activeFileID = next.id
                text = next.content
                currentCursorPosition = next.cursorPosition
                restoreCursorRequest = next.cursorPosition
            } else {
                activeFileID = nil
                text = ""
                currentCursorPosition = 0
                restoreCursorRequest = nil
            }
            Persistence.save(files: openFiles, activeID: activeFileID)
            return
        }

        guard let index = openFiles.firstIndex(where: { $0.id == file.id }) else { return }
        let previousAccess = openFiles[index].lastAccessedAt
        activeFileID = file.id
        text = openFiles[index].content
        currentCursorPosition = openFiles[index].cursorPosition
        restoreCursorRequest = openFiles[index].cursorPosition
        openFiles[index].lastAccessedAt = Date()

        // 10 分钟内打开过的文件：切过去自动跳光标并弹键盘
        if let last = previousAccess, Date().timeIntervalSince(last) < 600 {
            DispatchQueue.main.async {
                textViewRef?.becomeFirstResponder()
            }
        }
        Persistence.save(files: openFiles, activeID: activeFileID)
    }
    private func closeActiveFile() {
        guard let id = activeFileID else { return }
        flushCurrentFile()
        openFiles.removeAll { $0.id == id }
        if let next = openFiles.first {
            activeFileID = next.id
            text = next.content
            currentCursorPosition = next.cursorPosition
            restoreCursorRequest = next.cursorPosition
        } else {
            activeFileID = nil
            text = ""
            currentCursorPosition = 0
            restoreCursorRequest = nil
        }
        Persistence.save(files: openFiles, activeID: activeFileID)
    }

    private func renameActiveFile() {
        guard let index = openFiles.firstIndex(where: { $0.id == activeFileID }) else { return }
        let newName = newFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName != openFiles[index].url.lastPathComponent else { return }

        flushCurrentFile()

        guard let safeIndex = openFiles.firstIndex(where: { $0.id == activeFileID }) else { return }
        let oldURL = openFiles[safeIndex].url
        let newURL = oldURL.deletingLastPathComponent().appendingPathComponent(newName)

        guard !FileManager.default.fileExists(atPath: newURL.path) else {
            print("重命名失败: 目标已存在")
            return
        }

        guard oldURL.startAccessingSecurityScopedResource() else { return }
        defer { oldURL.stopAccessingSecurityScopedResource() }

        do {
            try FileManager.default.moveItem(at: oldURL, to: newURL)
            if let newBookmark = try? newURL.bookmarkData(options: .minimalBookmark) {
                openFiles[safeIndex].url = newURL
                openFiles[safeIndex].bookmark = newBookmark
            } else {
                openFiles[safeIndex].url = newURL
            }
            Persistence.save(files: openFiles, activeID: activeFileID)
        } catch {
            print("重命名失败: \(error)")
        }
    }

    private func insertTable() {
        let parts = tableSizeStr.lowercased().split(separator: "x")
        guard parts.count == 2, let rows = Int(parts[0]), let cols = Int(parts[1]), rows > 0, cols > 0 else { return }

        var table = "\n"
        table += "| " + (1...cols).map { "列\($0)" }.joined(separator: " | ") + " |\n"
        table += "| " + (1...cols).map { _ in "---" }.joined(separator: " | ") + " |\n"
        for _ in 1..<rows {
            table += "| " + (1...cols).map { _ in "   " }.joined(separator: " | ") + " |\n"
        }

        textViewRef?.insertText(table)
    }

    private func checkExternalModificationForActiveFile() {
        guard let index = openFiles.firstIndex(where: { $0.id == activeFileID }) else { return }
        let file = openFiles[index]
        guard FileManager.default.fileExists(atPath: file.url.path) else {
            removeActiveFileAndAdvance()
            return
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: file.url.path)
        guard let diskModDate = attrs?[.modificationDate] as? Date else { return }
        guard let stored = file.lastKnownModDate, diskModDate > stored else { return }
        guard let diskContent = try? String(contentsOf: file.url, encoding: .utf8) else { return }
        if diskContent == text {
            openFiles[index].lastKnownModDate = diskModDate
            return
        }
        pendingDiskContent = diskContent
        showExternalChangeAlert = true
    }

    private var mainContent: some View {
        Group {
            if isPreview {
                ScrollView {
                    Markdown(text, baseURL: activeFile?.url.deletingLastPathComponent())
                        .markdownImageProvider(LocalImageProvider())
                        .padding()
                }
            } else {
                MarkdownTextView(
                    text: $text,
                    restoreCursor: restoreCursorRequest,
                    onTextViewCreated: { tv in
                        DispatchQueue.main.async {
                            self.textViewRef = tv
                        }
                    },
                    onImageTapped: {
                        showPhotoPicker = true
                    },
                    onCursorChanged: { pos in
                        self.currentCursorPosition = pos
                    }
                )
                .padding(.horizontal, 4)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Button {
                    showFileSwitcher = true
                } label: {
                    HStack(spacing: 4) {
                        Text(activeFile?.url.lastPathComponent ?? "未打开文件")
                            .font(.headline)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 160)
                        Image(systemName: "chevron.down")
                            .font(.caption)
                    }
                }
            }

            ToolbarItem(placement: .topBarLeading) {
                Button {
                    closeActiveFile()
                } label: {
                    Image(systemName: "checkmark")
                }
                .disabled(activeFile == nil)
            }

            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        isPreview.toggle()
                    } label: {
                        Label(isPreview ? "返回编辑" : "预览", systemImage: isPreview ? "pencil" : "eye")
                    }

                    Button {
                        textViewRef?.becomeFirstResponder()
                        if #available(iOS 16.0, *) {
                            textViewRef?.isFindInteractionEnabled = true
                            textViewRef?.findInteraction?.presentFindNavigator(showingReplace: false)
                        }
                    } label: {
                        Label("搜索", systemImage: "magnifyingglass")
                    }

                    Divider()

                    Button {
                        textViewRef?.resignFirstResponder()
                        isPreview = false
                        showImporter = true
                    } label: {
                        Label("打开文件", systemImage: "folder")
                    }
                    Button {
                        textViewRef?.resignFirstResponder()
                        isPreview = false
                        showExporter = true
                    } label: {
                        Label("新建文件", systemImage: "doc.badge.plus")
                    }

                    if activeFile != nil {
                        Button {
                            newFileName = activeFile?.url.lastPathComponent ?? ""
                            showRenameAlert = true
                        } label: {
                            Label("重命名文件", systemImage: "pencil")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }

    private var contentWithDialogs: some View {
        mainContent
            .confirmationDialog("切换文件", isPresented: $showFileSwitcher, titleVisibility: .hidden) {
                ForEach(openFiles) { file in
                    Button(file.url.lastPathComponent) {
                        switchTo(file)
                    }
                }
                Button("取消", role: .cancel) {}
            }
    }

    private var contentWithLifecycle: some View {
        contentWithDialogs
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.plainText, .text, UTType(filenameExtension: "md") ?? .plainText],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        openFile(at: url)
                    }
                case .failure(let error):
                    print("Import failed: \(error)")
                }
            }
            .fileExporter(
                isPresented: $showExporter,
                document: TextDocument(content: ""),
                contentType: UTType(filenameExtension: "md") ?? .plainText,
                defaultFilename: "未命名-\(Int.random(in: 1000...9999)).md"
            ) { result in
                if case .success(let url) = result {
                    openNewFile(at: url)
                }
            }
            .alert("重命名文件", isPresented: $showRenameAlert) {
                TextField("文件名", text: $newFileName)
                Button("取消", role: .cancel) {}
                Button("确定") {
                    renameActiveFile()
                }
            }
            .alert("插入图片失败", isPresented: $showImageInsertError) {
                Button("好", role: .cancel) {}
            } message: {
                Text("图片未能保存到 assets 目录，请检查文件权限或存储空间。")
            }
            .alert("文件已被外部修改", isPresented: $showExternalChangeAlert) {
                Button("用磁盘内容覆盖", role: .destructive) {
                    guard let index = openFiles.firstIndex(where: { $0.id == activeFileID }) else { return }
                    openFiles[index].content = pendingDiskContent
                    text = pendingDiskContent
                    let attrs = try? FileManager.default.attributesOfItem(atPath: openFiles[index].url.path)
                    openFiles[index].lastKnownModDate = attrs?[.modificationDate] as? Date
                    Persistence.save(files: openFiles, activeID: activeFileID)
                }
                Button("保留我的编辑") {
                    guard let index = openFiles.firstIndex(where: { $0.id == activeFileID }) else { return }
                    let attrs = try? FileManager.default.attributesOfItem(atPath: openFiles[index].url.path)
                    openFiles[index].lastKnownModDate = attrs?[.modificationDate] as? Date
                    Persistence.save(files: openFiles, activeID: activeFileID)
                }
            } message: {
                Text("该文件在后台被其他 App 修改过。选择用磁盘内容覆盖当前编辑，或保留你的编辑（稍后保存会覆盖磁盘）。")
            }
            .alert("插入表格", isPresented: $showTableAlert) {
                TextField("例如 3x3（行x列）", text: $tableSizeStr)
                Button("取消", role: .cancel) {}
                Button("确定") {
                    insertTable()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("ShowTableAlert"))) { _ in
                tableSizeStr = "3x3"
                showTableAlert = true
            }
            .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("ImageInsertFailed"))) { _ in
                showImageInsertError = true
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotos, maxSelectionCount: 5, matching: .images)
            .onChange(of: selectedPhotos) { _, newItems in
                if !newItems.isEmpty {
                    let baseURL = activeFile?.url.deletingLastPathComponent()
                    let fileURL = activeFile?.url
                    let token = UUID()
                    imageInsertToken = token
                    textViewRef?.insertImages(
                        from: newItems,
                        baseURL: baseURL,
                        fileURL: fileURL,
                        token: token,
                        currentToken: { imageInsertToken }
                    )
                    selectedPhotos = []
                }
            }
            .onAppear {
                let loaded = Persistence.load()
                openFiles = loaded.files
                activeFileID = loaded.activeID ?? loaded.files.first?.id
                text = activeFile?.content ?? ""
                currentCursorPosition = activeFile?.cursorPosition ?? 0
                restoreCursorRequest = activeFile?.cursorPosition ?? 0
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .background {
                    saveGeneration += 1
                    flushCurrentFile()
                } else if newPhase == .active {
                    checkExternalModificationForActiveFile()
                }
            }
            .onChange(of: text) { _, _ in
                saveGeneration += 1
                let gen = saveGeneration
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    guard gen == saveGeneration else { return }
                    flushCurrentFile()
                }
            }
    }

    var body: some View {
        NavigationStack {
            contentWithLifecycle
        }
    }

    private func openFile(at url: URL) {
        if let existing = openFiles.first(where: { $0.url == url }) {
            switchTo(existing)
            return
        }

        guard url.startAccessingSecurityScopedResource() else { return }
        defer { url.stopAccessingSecurityScopedResource() }

        guard let content = try? String(contentsOf: url, encoding: .utf8),
              let bookmark = try? url.bookmarkData(options: .minimalBookmark) else { return }

        register(url: url, content: content, bookmark: bookmark)
    }

    private func openNewFile(at url: URL) {
        if let existing = openFiles.first(where: { $0.url == url }) {
            switchTo(existing)
            return
        }

        guard url.startAccessingSecurityScopedResource() else { return }
        defer { url.stopAccessingSecurityScopedResource() }

        guard let content = try? String(contentsOf: url, encoding: .utf8),
              let bookmark = try? url.bookmarkData(options: .minimalBookmark) else { return }

        register(url: url, content: content, bookmark: bookmark)
    }

    private func register(url: URL, content: String, bookmark: Data) {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let modDate = attrs?[.modificationDate] as? Date
        let file = OpenedFile(
            id: UUID(),
            url: url,
            bookmark: bookmark,
            content: content,
            lastKnownModDate: modDate,
            cursorPosition: 0,
            lastAccessedAt: Date()
        )
        openFiles.append(file)
        activeFileID = file.id
        text = content
        currentCursorPosition = 0
        restoreCursorRequest = 0
        Persistence.save(files: openFiles, activeID: activeFileID)
    }
}
