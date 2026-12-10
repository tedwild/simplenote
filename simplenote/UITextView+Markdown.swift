import SwiftUI
import PhotosUI

extension UITextView {
    // 处理来自相册的图片
    func insertImages(from items: [PhotosPickerItem], baseURL: URL?) {
        guard let baseURL = baseURL else { return }
        
        // 异步处理所有选中的图片
        Task {
            for item in items {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let uiImage = UIImage(data: data),
                      let jpegData = uiImage.jpegData(compressionQuality: 0.6) else { continue }
                
                // 1. 准备 assets 文件夹路径
                let assetsDir = baseURL.appendingPathComponent("assets")
                if !FileManager.default.fileExists(atPath: assetsDir.path) {
                    try? FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true, attributes: nil)
                }
                
                // 2. 生成不重复的文件名
                let timestamp = Int(Date().timeIntervalSince1970)
                let random = Int.random(in: 1000...9999)
                let fileName = "image_\(timestamp)_\(random).jpg"
                let fileURL = assetsDir.appendingPathComponent(fileName)
                
                // 3. 写入磁盘
                do {
                    try jpegData.write(to: fileURL)
                    
                    // 4. 回到主线程，把 Markdown 引用插入编辑框
                    await MainActor.run {
                        let markdownLink = "\n![图片](assets/\(fileName))\n"
                        self.insertText(markdownLink)
                        self.delegate?.textViewDidChange?(self) // 触发 SwiftUI 文本同步
                        self.becomeFirstResponder()
                    }
                } catch {
                    print("保存图片失败: \(error)")
                }
            }
        }
    }
}
