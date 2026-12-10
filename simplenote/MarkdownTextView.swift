import SwiftUI
import UIKit

struct MarkdownTextView: UIViewRepresentable {
    @Binding var text: String
    var onTextViewCreated: (UITextView) -> Void = { _ in }
    var onImageTapped: () -> Void = {}

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.font = .preferredFont(forTextStyle: .body)
        textView.backgroundColor = .clear
        textView.alwaysBounceVertical = true
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        
        // 关闭智能标点
        textView.smartDashesType = .no
        textView.smartQuotesType = .no
        
        context.coordinator.textView = textView
        
        // 构建菜单
        let listMenu = UIMenu(title: "列表", options: .displayInline, children: [
            UIAction(title: "无序列表", image: UIImage(systemName: "list.bullet")) { _ in
                context.coordinator.toggleList(textView, prefix: "- ")
            },
            UIAction(title: "有序列表", image: UIImage(systemName: "list.number")) { _ in
                context.coordinator.toggleList(textView, prefix: "1. ")
            },
            UIAction(title: "待办列表", image: UIImage(systemName: "checklist")) { _ in
                context.coordinator.toggleList(textView, prefix: "- [ ] ")
            }
        ])
        
        let codeMenu = UIMenu(title: "代码", options: .displayInline, children: [
            UIAction(title: "行内代码") { _ in context.coordinator.wrapSelection(textView, prefix: "`", suffix: "`") },
            UIAction(title: "代码块") { _ in context.coordinator.wrapSelection(textView, prefix: "\n```\n", suffix: "\n```\n") }
        ])
        
        // 构建菜单（加上了表格）
        let moreMenu = UIMenu(title: "", children: [
            listMenu,
            codeMenu,
            UIAction(title: "表格", image: UIImage(systemName: "tablecells")) { _ in
                context.coordinator.tableTapped()
            },
            UIAction(title: "插入图片", image: UIImage(systemName: "photo")) { _ in
                context.coordinator.imageTapped()
            },
            UIAction(title: "链接", image: UIImage(systemName: "link")) { _ in
                context.coordinator.insertPlainText(textView, text: "[]()")
                if let currentRange = textView.selectedTextRange {
                    if let backPosition = textView.position(from: currentRange.start, offset: -1) {
                        textView.selectedTextRange = textView.textRange(from: backPosition, to: backPosition)
                    }
                }
            }
        ])
        
        let moreItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: moreMenu)
        let dividerItem = UIBarButtonItem(image: UIImage(systemName: "minus"), style: .plain, target: context.coordinator, action: #selector(Coordinator.dividerTapped))
        // 新增：跳转到底部按钮
        let scrollToBottomItem = UIBarButtonItem(image: UIImage(systemName: "arrow.down.to.line"), style: .plain, target: context.coordinator, action: #selector(Coordinator.scrollToBottomTapped))
        
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 44))
        // 重新排列工具栏
        toolbar.items = [
            UIBarButtonItem(image: UIImage(systemName: "arrow.uturn.backward"), style: .plain, target: context.coordinator, action: #selector(Coordinator.undoTapped)),
            UIBarButtonItem(image: UIImage(systemName: "arrow.uturn.forward"), style: .plain, target: context.coordinator, action: #selector(Coordinator.redoTapped)),
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(image: UIImage(systemName: "number"), style: .plain, target: context.coordinator, action: #selector(Coordinator.hashTapped)),
            UIBarButtonItem(image: UIImage(systemName: "bold"), style: .plain, target: context.coordinator, action: #selector(Coordinator.boldTapped)),
            UIBarButtonItem(image: UIImage(systemName: "italic"), style: .plain, target: context.coordinator, action: #selector(Coordinator.italicTapped)),
            dividerItem,
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            moreItem,
            scrollToBottomItem, // <-- 加在这里
            UIBarButtonItem(image: UIImage(systemName: "keyboard.chevron.compact.down"), style: .plain, target: context.coordinator, action: #selector(Coordinator.dismissKeyboard))
        ]
        
        textView.inputAccessoryView = toolbar
        onTextViewCreated(textView)
        return textView
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text && uiView.text.isEmpty && !text.isEmpty {
            uiView.text = text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, UITextViewDelegate {
        var parent: MarkdownTextView
        weak var textView: UITextView?

        init(_ parent: MarkdownTextView) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            if parent.text != textView.text {
                parent.text = textView.text
            }
        }
        
        @objc func imageTapped() {
            textView?.resignFirstResponder() // 收起键盘
            parent.onImageTapped()           // 通知 SwiftUI 弹相册
        }
        
        // --- 核心：拦截回车，自动延续/取消列表 ---
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == "\n" {
                let nsText = textView.text as NSString
                let lineRange = nsText.lineRange(for: NSRange(location: range.location, length: 0))
                let lineStr = nsText.substring(with: lineRange).trimmingCharacters(in: .newlines)
                
                var prefixToAdd = ""
                var currentPrefix = ""
                
                if lineStr.hasPrefix("- [ ] ") { currentPrefix = "- [ ] "; prefixToAdd = "- [ ] " }
                else if lineStr.hasPrefix("- ") { currentPrefix = "- "; prefixToAdd = "- " }
                else if lineStr.hasPrefix("* ") { currentPrefix = "* "; prefixToAdd = "* " }
                else if let match = lineStr.range(of: #"^\d+\. "#, options: .regularExpression) {
                    currentPrefix = String(lineStr[match])
                    let numStr = currentPrefix.dropLast(2)
                    if let num = Int(numStr) {
                        prefixToAdd = "\(num + 1). "
                    }
                }
                
                if !prefixToAdd.isEmpty {
                    textView.undoManager?.beginUndoGrouping()
                    if lineStr == currentPrefix {
                        // 当前行只有前缀，直接回车 -> 取消列表
                        let deleteRange = NSRange(location: range.location - currentPrefix.count, length: currentPrefix.count)
                        if let textRange = convertNSRangeToTextRange(textView, range: deleteRange) {
                            textView.replace(textRange, withText: "\n")
                        }
                    } else {
                        // 正常换行并带上新前缀
                        if let textRange = convertNSRangeToTextRange(textView, range: range) {
                            textView.replace(textRange, withText: "\n" + prefixToAdd)
                        }
                    }
                    textView.undoManager?.endUndoGrouping()
                    textView.delegate?.textViewDidChange?(textView)
                    return false
                }
            }
            return true
        }
        
        // --- 工具栏动作 ---
        @objc func undoTapped() { textView?.undoManager?.undo() }
        @objc func redoTapped() { textView?.undoManager?.redo() }
        @objc func boldTapped() { if let tv = textView { wrapSelection(tv, prefix: "**", suffix: "**") } }
        @objc func italicTapped() { if let tv = textView { wrapSelection(tv, prefix: "<i>", suffix: "</i>") } }
        @objc func hashTapped() { if let tv = textView { insertAtLineStart(tv, prefix: "# ") } }
        @objc func dismissKeyboard() { textView?.resignFirstResponder() }
        
        @objc func dividerTapped() {
            if let tv = textView { insertPlainText(tv, text: "\n------\n") }
        }
        
        @objc func tableTapped() {
            textView?.resignFirstResponder()
            NotificationCenter.default.post(name: NSNotification.Name("ShowTableAlert"), object: nil)
        }
        @objc func scrollToBottomTapped() {
            guard let tv = textView else { return }
            let bottomRange = NSRange(location: tv.text.count, length: 0)
            tv.scrollRangeToVisible(bottomRange)
        }
        
        // 专门处理多行列表批量加前缀
        func toggleList(_ tv: UITextView, prefix: String) {
            let range = tv.selectedRange
            let nsText = tv.text as NSString
            tv.undoManager?.beginUndoGrouping()
            
            if range.length > 0 {
                let selectedText = nsText.substring(with: range)
                let lines = selectedText.components(separatedBy: "\n")
                let newLines = lines.map { $0.isEmpty ? $0 : prefix + $0 }
                let newText = newLines.joined(separator: "\n")
                
                if let textRange = convertNSRangeToTextRange(tv, range: range) {
                    tv.replace(textRange, withText: newText)
                    tv.selectedRange = NSRange(location: range.location, length: newText.count)
                }
            } else {
                insertAtLineStart(tv, prefix: prefix)
            }
            tv.undoManager?.endUndoGrouping()
            tv.delegate?.textViewDidChange?(tv)
            tv.becomeFirstResponder()
        }

        func wrapSelection(_ tv: UITextView, prefix: String, suffix: String) {
            let range = tv.selectedRange
            let nsText = tv.text as NSString
            tv.undoManager?.beginUndoGrouping()
            
            if range.length > 0 {
                let selectedText = nsText.substring(with: range)
                if let textRange = convertNSRangeToTextRange(tv, range: range) {
                    tv.replace(textRange, withText: prefix + selectedText + suffix)
                    tv.selectedRange = NSRange(location: range.location + prefix.count + selectedText.count + suffix.count, length: 0)
                }
            } else {
                if let textRange = convertNSRangeToTextRange(tv, range: range) {
                    tv.replace(textRange, withText: prefix + suffix)
                    tv.selectedRange = NSRange(location: range.location + prefix.count, length: 0)
                }
            }
            
            tv.undoManager?.endUndoGrouping()
            tv.delegate?.textViewDidChange?(tv)
            tv.becomeFirstResponder()
        }
        
        func insertAtLineStart(_ tv: UITextView, prefix: String) {
            let range = tv.selectedRange
            let nsText = tv.text as NSString
            var lineStart = 0
            
            if range.location > 0 {
                let beforeCursor = nsText.substring(to: range.location)
                if let lastNewline = beforeCursor.range(of: "\n", options: .backwards) {
                    lineStart = beforeCursor.distance(from: beforeCursor.startIndex, to: lastNewline.upperBound)
                }
            }
            
            tv.undoManager?.beginUndoGrouping()
            if let textRange = convertNSRangeToTextRange(tv, range: NSRange(location: lineStart, length: 0)) {
                tv.replace(textRange, withText: prefix)
                tv.selectedRange = NSRange(location: range.location + prefix.count, length: 0)
            }
            tv.undoManager?.endUndoGrouping()
            tv.delegate?.textViewDidChange?(tv)
            tv.becomeFirstResponder()
        }
        
        func insertPlainText(_ tv: UITextView, text: String) {
            let range = tv.selectedRange
            tv.undoManager?.beginUndoGrouping()
            if let textRange = convertNSRangeToTextRange(tv, range: range) {
                tv.replace(textRange, withText: text)
                tv.selectedRange = NSRange(location: range.location + text.count, length: 0)
            }
            tv.undoManager?.endUndoGrouping()
            tv.delegate?.textViewDidChange?(tv)
            tv.becomeFirstResponder()
        }
        
        private func convertNSRangeToTextRange(_ tv: UITextView, range: NSRange) -> UITextRange? {
            guard let start = tv.position(from: tv.beginningOfDocument, offset: range.location),
                  let end = tv.position(from: start, offset: range.length) else { return nil }
            return tv.textRange(from: start, to: end)
        }
    }
}
