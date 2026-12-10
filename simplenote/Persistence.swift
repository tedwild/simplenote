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
            // 如果解析失败（比如旧版本数据格式不兼容），清除旧数据
            UserDefaults.standard.removeObject(forKey: filesKey)
            UserDefaults.standard.removeObject(forKey: activeKey)
            return ([], nil)
        }

        let resolvedFiles = storedFiles.compactMap { file -> OpenedFile? in
            var isStale = false
            guard let url = try? URL(
                resolvingBookmarkData: file.bookmark,
                options: .withoutUI,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ), FileManager.default.fileExists(atPath: url.path) else {
                return nil
            }

            // 解析路径必须和存储路径一致，否则视为文件已被移动或删除
            guard url.path == file.url.path else {
                return nil
            }
            
            var updatedFile = file
            updatedFile.url = url
            if isStale, let newBookmark = try? url.bookmarkData(options: .minimalBookmark) {
                updatedFile.bookmark = newBookmark
            }
            return updatedFile
        }

        let idString = UserDefaults.standard.string(forKey: activeKey)
        let activeID = idString.flatMap { UUID(uuidString: $0) }
        let validActiveID = resolvedFiles.contains(where: { $0.id == activeID }) ? activeID : resolvedFiles.first?.id
        return (resolvedFiles, validActiveID)
    }
}
