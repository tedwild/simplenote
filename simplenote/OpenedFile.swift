import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct OpenedFile: Identifiable, Codable, Equatable {
    var id: UUID
    var url: URL
    var bookmark: Data
    var content: String
    var isDirty: Bool = false
    /// 上次我们写盘（或读取磁盘）时记录的磁盘修改时间，用于检测外部修改。
    var lastKnownModDate: Date? = nil
    /// 光标在文本中的 UTF-16 offset，切换文件/退出时恢复用。
    var cursorPosition: Int = 0
    /// 最近一次切换到该文件的时间，用于"10 分钟内切回自动跳转并弹键盘"。
    var lastAccessedAt: Date? = nil
}

struct TextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }

    var content: String

    init(content: String) {
        self.content = content
    }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents,
           let string = String(data: data, encoding: .utf8) {
            content = string
        } else {
            content = ""
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: content.data(using: .utf8)!)
    }
}
