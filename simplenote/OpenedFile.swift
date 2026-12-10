import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct OpenedFile: Identifiable, Codable, Equatable {
    var id: UUID
    var url: URL
    var bookmark: Data
    var content: String
    var isDirty: Bool = false
    var cursorPosition: Int = 0
    var lastAccessTime: Date = Date()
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
