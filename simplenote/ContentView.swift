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
    @State private var debounceTask: Task<Void, Never>?
    @State private var textViewRef: UITextView?
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    
    // 表格输入相关
    @State private var showTableAlert = false
    @State private var tableSizeStr = "3x3"

    private var activeFile: OpenedFile? {
        openFiles.first { $0.id == activeFileID }
    }
    
    private func flushCurrentFile() {
        guard let index = openFiles.firstIndex(where: { $0.id == activeFileID }) else { return }
        let file = openFiles[index]
        openFiles[index].content = text

        guard FileManager.default.fileExists(atPath: file.url.path) else {
            removeActiveFileSilently()
            return
        }

        guard file.url.startAccessingSecurityScopedResource() else { return }
        defer { file.url.stopAccessingSecurityScopedResource() }
        try? text.write(to: file.url, atomically: true, encoding: .utf8)
    }

    private func removeActiveFileSilently() {
        guard let id = activeFileID else { return }
        openFiles.removeAll { $0.id == id }
        if let next = openFiles.first {
            activeFileID = next.id
            text = next.content
        } else {
            activeFileID = nil
            text = ""
        }
    }

    private func switchTo(_ file: OpenedFile) {
        debounceTask?.cancel()
        
        // 1. 保存当前文件的光标位置和时间
        if let index = openFiles.firstIndex(where: { $0.id == activeFileID }) {
            openFiles[index].content = text
            // 直接读取原生属性
            openFiles[index].cursorPosition = textViewRef?.selectedRange.location ?? 0
            openFiles[index].lastAccessTime = Date()
        }
        
        flushCurrentFile()
        
        // 2. 切换当前文件 ID 和文本
        activeFileID = file.id
        text = file.content
        
        // 3. 恢复光标（延迟一帧等 Text 更新完毕）
        DispatchQueue.main.async {
            self.restoreCursor(for: file, forceKeyboard: true) // 切换时强制弹出键盘
        }
    }
    
    // 唯一的恢复光标辅助函数（使用原生 UITextView 方法）
    private func restoreCursor(for file: OpenedFile, forceKeyboard: Bool = false) {
        let recentThreshold: TimeInterval = 10 * 60 // 10分钟
        let isRecent = Date().timeIntervalSince(file.lastAccessTime) < recentThreshold
        
        // 直接操作原生 UITextView
        if let tv = textViewRef {
            let targetPos = isRecent ? file.cursorPosition : tv.text.count
            // 防止越界
            let safePos = min(targetPos, tv.text.count)
            
            let newRange = NSRange(location: safePos, length: 0)
            tv.selectedRange = newRange
            tv.scrollRangeToVisible(newRange) // 滚动到光标处
            
            if forceKeyboard {
                tv.becomeFirstResponder()
            }
        }
    }
    private func closeActiveFile() {
        guard let id = activeFileID else { return }
        debounceTask?.cancel()
        flushCurrentFile()
        openFiles.removeAll { $0.id == id }
        if let next = openFiles.first {
            activeFileID = next.id
            text = next.content
        } else {
            activeFileID = nil
            text = ""
        }
    }
    
    private func renameActiveFile() {
        guard let index = openFiles.firstIndex(where: { $0.id == activeFileID }) else { return }
        let file = openFiles[index]
        let newName = newFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName != file.url.lastPathComponent else { return }

        let newURL = file.url.deletingLastPathComponent().appendingPathComponent(newName)
        
        debounceTask?.cancel()
        flushCurrentFile()
        
        guard file.url.startAccessingSecurityScopedResource() else { return }
        defer { file.url.stopAccessingSecurityScopedResource() }
        
        do {
            try FileManager.default.moveItem(at: file.url, to: newURL)
            if let newBookmark = try? newURL.bookmarkData(options: .minimalBookmark) {
                openFiles[index].url = newURL
                openFiles[index].bookmark = newBookmark
                Persistence.save(files: openFiles, activeID: activeFileID)
            }
        } catch {
            print("重命名失败: \(error)")
        }
    }
    
    private func insertTable() {
        let parts = tableSizeStr.lowercased().split(separator: "x")
        guard parts.count == 2, let rows = Int(parts[0]), let cols = Int(parts[1]), rows > 0, cols > 0 else { return }
        
        var table = "\n"
        // 表头
        table += "| " + (1...cols).map { "列\($0)" }.joined(separator: " | ") + " |\n"
        // 分割线
        table += "| " + (1...cols).map { _ in "---" }.joined(separator: " | ") + " |\n"
        // 内容行
        for _ in 1..<rows {
            table += "| " + (1...cols).map { _ in "   " }.joined(separator: " | ") + " |\n"
        }
        
        textViewRef?.insertText(table)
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
                MarkdownTextView(text: $text) { tv in
                    DispatchQueue.main.async {
                        self.textViewRef = tv
                    }
                } onImageTapped: {
                    showPhotoPicker = true
                }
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
                    
                    // 新增：重命名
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
            .fileExporter(
                isPresented: $showExporter,
                document: TextDocument(content: ""),
                contentType: .plainText,
                defaultFilename: "未命名.md"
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
            .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotos, maxSelectionCount: 5, matching: .images)
            .onChange(of: selectedPhotos) { _, newItems in
                if !newItems.isEmpty {
                    // 当前文件所在的目录
                    let baseURL = activeFile?.url.deletingLastPathComponent()
                    textViewRef?.insertImages(from: newItems, baseURL: baseURL)
                    selectedPhotos = [] // 重置，方便下次选
                }
            }
            .onAppear {
                let loaded = Persistence.load()
                openFiles = loaded.files
                activeFileID = loaded.activeID ?? loaded.files.first?.id
                text = activeFile?.content ?? ""
                
                // 重置所有可能卡住的状态
                showImporter = false
                showExporter = false
                showFileSwitcher = false
                showTableAlert = false
                showRenameAlert = false
                showPhotoPicker = false
                
                if let active = activeFile {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        self.restoreCursor(for: active, forceKeyboard: false)
                    }
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase != .active {
                    debounceTask?.cancel()
                    
                    if let index = openFiles.firstIndex(where: { $0.id == activeFileID }) {
                        // 改成原生属性
                        openFiles[index].cursorPosition = textViewRef?.selectedRange.location ?? 0
                        openFiles[index].lastAccessTime = Date()
                    }
                    
                    flushCurrentFile()
                    Persistence.save(files: openFiles, activeID: activeFileID)
                }
            }
            .onChange(of: text) { _, _ in
                debounceTask?.cancel()
                debounceTask = Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    guard !Task.isCancelled else { return }
                    flushCurrentFile()
                    Persistence.save(files: openFiles, activeID: activeFileID)
                }
            }
            .onChange(of: activeFileID) { _, _ in
                Persistence.save(files: openFiles, activeID: activeFileID)
            }
            .onChange(of: openFiles) { _, _ in
                Persistence.save(files: openFiles, activeID: activeFileID)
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

        let file = OpenedFile(id: UUID(), url: url, bookmark: bookmark, content: content)
        openFiles.append(file)
        activeFileID = file.id
        text = content
    }

    private func openNewFile(at url: URL) {
        guard url.startAccessingSecurityScopedResource() else { return }
        defer { url.stopAccessingSecurityScopedResource() }

        let content = ""
        try? content.write(to: url, atomically: true, encoding: .utf8)
        guard let bookmark = try? url.bookmarkData(options: .minimalBookmark) else { return }

        let file = OpenedFile(id: UUID(), url: url, bookmark: bookmark, content: content)
        openFiles.append(file)
        activeFileID = file.id
        text = content
    }
}
