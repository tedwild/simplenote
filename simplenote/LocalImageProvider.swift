import SwiftUI
import Markdown

struct LocalImageProvider: ImageProvider {
    func makeImage(url: URL?) -> some View {
        Group {
            if let url = url?.absoluteURL,
               let uiImage = UIImage(contentsOfFile: url.path) {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                // 加载失败时显示占位符，方便你判断是路径问题还是渲染问题
                Image(systemName: "photo")
                    .foregroundColor(.secondary)
            }
        }
    }
}
