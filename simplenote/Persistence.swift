import Foundation

enum Persistence {
    private static let filesKey = "openFiles"
    private static let activeKey = "activeFileID"

    static func save(files: [OpenedFile], activeID: UUID?) {
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(files) {
            UserDefaults.standard.set(data, forKey: filesKey)
        }
        UserDefaults.standard.set(activeID?.uuidString, forKey: activeKey)
    }

    static func load() -> (files: [OpenedFile], activeID: UUID?) {
        let decoder = JSONDecoder()
        guard let data = UserDefaults.standard.data(forKey: filesKey),
              let storedFiles = try? decoder.decode([OpenedFile].self, from: data) else {
            UserDefaults.standard.removeObject(forKey: filesKey)
            UserDefaults.standard.removeObject(forKey: activeKey)
            return ([], nil)
        }

        let resolvedFiles: [OpenedFile] = storedFiles.compactMap { file -> OpenedFile? in
            var isStale = false
            guard let url = try? URL(
                resolvingBookmarkData: file.bookmark,
                options: .withoutUI,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) else {
                return nil
            }

            // 关键修复：在检查文件是否存在前，必须先申请安全作用域权限，否则在真机上会因为没权限而误判
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }

            guard FileManager.default.fileExists(atPath: url.path) else {
                return nil
            }
            
            // 路径变更（被移动）也视为不可达
            guard url.path == file.url.path else {
                return nil
            }

            var updatedFile = file
            updatedFile.url = url
            if isStale, let newBookmark = try? url.bookmarkData(options: .minimalBookmark) {
                updatedFile.bookmark = newBookmark
            }

            // 外部修改检测：磁盘比上次已知新 → 以磁盘内容为准
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let diskModDate = attrs?[.modificationDate] as? Date
            if let disk = diskModDate {
                if let stored = file.lastKnownModDate, disk > stored {
                    if let diskContent = try? String(contentsOf: url, encoding: .utf8) {
                        updatedFile.content = diskContent
                    }
                }
                updatedFile.lastKnownModDate = disk
            }
            return updatedFile
        }

        let idString = UserDefaults.standard.string(forKey: activeKey)
        let activeID = idString.flatMap { UUID(uuidString: $0) }
        let validActiveID = resolvedFiles.contains(where: { $0.id == activeID }) ? activeID : resolvedFiles.first?.id
        return (resolvedFiles, validActiveID)
    }
}
