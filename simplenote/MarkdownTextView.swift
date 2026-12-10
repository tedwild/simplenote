import SwiftUI
import UIKit

struct MarkdownTextView: UIViewRepresentable {
    @Binding var text: String
    /// 当此值变化时，把光标恢复到该位置（UTF-16 offset）。传 nil 表示不恢复。
    var restoreCursor: Int? = nil
    var onTextViewCreated: (UITextView) -> Void = { _ in }
    var onImageTapped: () -> Void = {}
    /// 光标/选区变化时回调（旁路，不触发 SwiftUI 重渲染）。
    var onCursorChanged: (Int) -> Void = { _ in }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.font = .preferredFont(forTextStyle: .body)
        textView.backgroundColor = .clear
        textView.alwaysBounceVertical = true
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)

        textView.smartDashesType = .no
        textView.smartQuotesType = .no

        context.coordinator.textView = textView
        context.coordinator.lastRestoredCursor = restoreCursor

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
        let scrollToBottomItem = UIBarButtonItem(image: UIImage(systemName: "arrow.down.to.line"), style: .plain, target: context.coordinator, action: #selector(Coordinator.scrollToBottomTapped))

        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 44))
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
            scrollToBottomItem,
            UIBarButtonItem(image: UIImage(systemName: "keyboard.chevron.compact.down"), style: .plain, target: context.coordinator, action: #selector(Coordinator.dismissKeyboard))
        ]

        textView.inputAccessoryView = toolbar
        onTextViewCreated(textView)
        return textView
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text {
            uiView.text = text
        }
        // 仅在 restoreCursor 变化时恢复，避免每次更新都打光标
        if let target = restoreCursor, target != context.coordinator.lastRestoredCursor {
            context.coordinator.lastRestoredCursor = target
            let len = (uiView.text as NSString).length
            let clamped = max(0, min(target, len))
            let range = NSRange(location: clamped, length: 0)
            // 内容已同步，异步设置一次确保布局完成
            DispatchQueue.main.async {
                uiView.selectedRange = range
                uiView.scrollRangeToVisible(range)
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, UITextViewDelegate {
        var parent: MarkdownTextView
        weak var textView: UITextView?
        var lastRestoredCursor: Int? = nil

        init(_ parent: MarkdownTextView) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            guard textView.markedTextRange == nil else { return }
            if parent.text != textView.text {
                parent.text = textView.text
            }
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            // 旁路回调，不触发 SwiftUI 重渲染
            parent.onCursorChanged(textView.selectedRange.location)
        }

        @objc func imageTapped() {
            textView?.resignFirstResponder()
            parent.onImageTapped()
        }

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
                    let currentPrefixLen = (currentPrefix as NSString).length
                    textView.undoManager?.beginUndoGrouping()
                    if lineStr == currentPrefix {
                        let deleteRange = NSRange(location: range.location - currentPrefixLen, length: currentPrefixLen)
                        if let textRange = convertNSRangeToTextRange(textView, range: deleteRange) {
                            textView.replace(textRange, withText: "\n")
                        }
                    } else {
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
            let len = (tv.text as NSString).length
            let bottomRange = NSRange(location: len, length: 0)
            tv.scrollRangeToVisible(bottomRange)
        }

        private func performEdit(
            _ tv: UITextView,
            range: NSRange,
            replacement: String,
            newSelectionLocation: Int?,
            newSelectionLength: Int = 0
        ) {
            tv.undoManager?.beginUndoGrouping()
            if let textRange = convertNSRangeToTextRange(tv, range: range) {
                tv.replace(textRange, withText: replacement)
                if let loc = newSelectionLocation {
                    tv.selectedRange = NSRange(location: loc, length: newSelectionLength)
                }
            }
            tv.undoManager?.endUndoGrouping()
            tv.delegate?.textViewDidChange?(tv)
            tv.becomeFirstResponder()
        }

        func toggleList(_ tv: UITextView, prefix: String) {
            let range = tv.selectedRange
            let nsText = tv.text as NSString

            if range.length > 0 {
                let selectedText = nsText.substring(with: range)
                let lines = selectedText.components(separatedBy: "\n")
                let newLines = lines.map { $0.isEmpty ? $0 : prefix + $0 }
                let newText = newLines.joined(separator: "\n")

                performEdit(
                    tv,
                    range: range,
                    replacement: newText,
                    newSelectionLocation: range.location,
                    newSelectionLength: (newText as NSString).length
                )
            } else {
                insertAtLineStart(tv, prefix: prefix)
            }
        }

        func wrapSelection(_ tv: UITextView, prefix: String, suffix: String) {
            let range = tv.selectedRange
            let nsText = tv.text as NSString

            if range.length > 0 {
                let selectedText = nsText.substring(with: range)
                let replacement = prefix + selectedText + suffix
                performEdit(
                    tv,
                    range: range,
                    replacement: replacement,
                    newSelectionLocation: range.location + (replacement as NSString).length
                )
            } else {
                let replacement = prefix + suffix
                performEdit(
                    tv,
                    range: range,
                    replacement: replacement,
                    newSelectionLocation: range.location + (prefix as NSString).length
                )
            }
        }

        func insertAtLineStart(_ tv: UITextView, prefix: String) {
            let range = tv.selectedRange
            let nsText = tv.text as NSString
            var lineStart = 0

            if range.location > 0 {
                let beforeCursor = nsText.substring(to: range.location) as NSString
                let lastNewline = beforeCursor.range(of: "\n", options: .backwards)
                if lastNewline.location != NSNotFound {
                    lineStart = lastNewline.location + lastNewline.length
                }
            }

            performEdit(
                tv,
                range: NSRange(location: lineStart, length: 0),
                replacement: prefix,
                newSelectionLocation: range.location + (prefix as NSString).length
            )
        }

        func insertPlainText(_ tv: UITextView, text: String) {
            let range = tv.selectedRange
            performEdit(
                tv,
                range: range,
                replacement: text,
                newSelectionLocation: range.location + (text as NSString).length
            )
        }

        private func convertNSRangeToTextRange(_ tv: UITextView, range: NSRange) -> UITextRange? {
            guard let start = tv.position(from: tv.beginningOfDocument, offset: range.location),
                  let end = tv.position(from: start, offset: range.length) else { return nil }
            return tv.textRange(from: start, to: end)
        }
    }
}
