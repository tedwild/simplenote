import SwiftUI
import PhotosUI

extension UITextView {
    /// 处理来自相册的图片。
    /// - Parameters:
    ///   - baseURL: 目标 assets 目录的父目录（activeFile 所在目录）
    ///   - fileURL: activeFile 的文件 URL，用于申请 security scope
    ///   - token: 用于防重入；只有最后一次发起的插入会真正落地
    ///   - currentToken: 读取当前最新 token 的闭包（由外部持有）
    /// 失败时通过 NotificationCenter 回传，由 ContentView 弹提示。
    func insertImages(
        from items: [PhotosPickerItem],
        baseURL: URL?,
        fileURL: URL?,
        token: UUID,
        currentToken: @escaping () -> UUID
    ) {
        guard let baseURL = baseURL else { return }

        let scopeURL = fileURL ?? baseURL
        let accessed = scopeURL.startAccessingSecurityScopedResource()
        defer { if accessed { scopeURL.stopAccessingSecurityScopedResource() } }

        Task {
            for item in items {
                // 每次循环检查 token，若已被新一次选择覆盖则放弃
                guard currentToken() == token else { return }

                guard let data = try? await item.loadTransferable(type: Data.self),
                      let uiImage = UIImage(data: data),
                      let jpegData = uiImage.jpegData(compressionQuality: 0.6) else {
                    notifyImageInsertFailure()
                    continue
                }

                let assetsDir = baseURL.appendingPathComponent("assets")
                if !FileManager.default.fileExists(atPath: assetsDir.path) {
                    do {
                        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true, attributes: nil)
                    } catch {
                        print("创建 assets 目录失败: \(error)")
                        notifyImageInsertFailure()
                        continue
                    }
                }

                let timestamp = Int(Date().timeIntervalSince1970)
                let random = Int.random(in: 1000...9999)
                let fileName = "image_\(timestamp)_\(random).jpg"
                let destURL = assetsDir.appendingPathComponent(fileName)

                do {
                    try jpegData.write(to: destURL)
                } catch {
                    print("保存图片失败: \(error)")
                    notifyImageInsertFailure()
                    continue
                }

                await MainActor.run {
                    // 落地前再检查一次 token
                    guard currentToken() == token else { return }
                    let markdownLink = "\n![图片](assets/\(fileName))\n"
                    self.insertText(markdownLink)
                    self.becomeFirstResponder()
                }
            }
        }
    }

    private func notifyImageInsertFailure() {
        NotificationCenter.default.post(name: NSNotification.Name("ImageInsertFailed"), object: nil)
    }
}
