
import SwiftUI
import UIKit

@MainActor
final class CodeEditorControls: ObservableObject {
    weak var editor: UITextView?
    private var lastMatch: NSRange?

    func undo() { editor?.undoManager?.undo() }
    func redo() { editor?.undoManager?.redo() }

    func find(_ term: String) -> Bool {
        guard let editor = editor, !term.isEmpty else { return false }
        let text = (editor.text ?? "") as NSString
        let selected = editor.selectedRange
        let start = selected.location <= text.length ? selected.location + min(selected.length, text.length - selected.location) : 0
        var range = text.range(of: term, options: [.caseInsensitive], range: NSRange(location: start, length: text.length - start))
        if range.location == NSNotFound { range = text.range(of: term, options: [.caseInsensitive]) }
        guard range.location != NSNotFound else { lastMatch = nil; return false }
        lastMatch = range
        editor.selectedRange = range
        editor.scrollRangeToVisible(range)
        return true
    }

    func replace(_ term: String, with replacement: String, all: Bool) throws -> Bool {
        guard let editor = editor, editor.isEditable, !term.isEmpty else { return false }
        let value = (editor.text ?? "") as NSString
        guard editor.selectedRange.location <= value.length, editor.selectedRange.length <= value.length - editor.selectedRange.location else { return false }
        // Every intermediate replacement is bounded before constructing the final buffer.
        var matches = [NSRange]()
        if all {
            var start = 0
            while start < value.length {
                let match = value.range(of: term, options: [.caseInsensitive], range: NSRange(location: start, length: value.length - start))
                guard match.location != NSNotFound else { break }
                matches.append(match)
                start = NSMaxRange(match)
            }
        } else {
            if lastMatch != editor.selectedRange ||
                value.substring(with: editor.selectedRange).compare(term, options: [.caseInsensitive]) != .orderedSame {
                guard find(term) else { return false }
            }
            matches = [editor.selectedRange]
        }
        guard !matches.isEmpty else { return false }
        let removed = matches.reduce(0) { $0 + value.substring(with: $1).utf8.count }
        let retained = (editor.text ?? "").utf8.count - removed
        let available = TextDocument.maxBytes - retained
        guard available >= 0, replacement.utf8.count <= available / matches.count else { throw TextProblem.size }
        let result = NSMutableString(capacity: retained + replacement.utf8.count * matches.count)
        var offset = 0
        for match in matches {
            if match.location > offset {
                result.append(value.substring(with: NSRange(location: offset, length: match.location - offset)))
            }
            result.append(replacement)
            offset = NSMaxRange(match)
        }
        if offset < value.length { result.append(value.substring(from: offset)) }
        let selection = NSRange(location: matches[0].location + replacement.utf16.count, length: 0)
        Self.apply(result as String, selection: selection, to: editor)
        lastMatch = nil
        return true
    }

    static func apply(_ value: String, selection: NSRange, to editor: UITextView) {
        let old = editor.text ?? ""
        let selected = editor.selectedRange
        editor.undoManager?.registerUndo(withTarget: editor) { target in
            MainActor.assumeIsolated { apply(old, selection: selected, to: target) }
        }
        editor.textStorage.replaceCharacters(in: NSRange(location: 0, length: editor.textStorage.length), with: value)
        editor.selectedRange = selection
        editor.delegate?.textViewDidChange?(editor)
    }
}

struct CodeTextView: UIViewRepresentable {
    @Binding var text: String
    let language: TextLanguage
    let editable: Bool
    let fontSize: CGFloat
    let controls: CodeEditorControls

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> CodeCanvas {
        let canvas = CodeCanvas()
        canvas.editor.delegate = context.coordinator
        controls.editor = canvas.editor
        context.coordinator.canvas = canvas
        canvas.editor.text = text
        configure(canvas)
        context.coordinator.recolor()
        return canvas
    }

    func updateUIView(_ canvas: CodeCanvas, context: Context) {
        context.coordinator.parent = self
        configure(canvas)
        if !(canvas.editor.text ?? "").utf8.elementsEqual(text.utf8) {
            canvas.editor.text = text
            canvas.editor.undoManager?.removeAllActions()
            context.coordinator.recolor()
        }
    }

    private func configure(_ canvas: CodeCanvas) {
        canvas.editor.isEditable = editable
        let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        if canvas.editor.font != font {
            canvas.editor.font = font
            canvas.editor.typingAttributes = [.font: font, .foregroundColor: UIColor.label]
            canvas.gutter.setNeedsDisplay()
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CodeTextView
        weak var canvas: CodeCanvas?
        private var syntaxJob: Task<Void, Never>?

        init(_ parent: CodeTextView) { self.parent = parent }
        deinit { syntaxJob?.cancel() }

        func scrollViewDidScroll(_ scrollView: UIScrollView) { canvas?.gutter.setNeedsDisplay() }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text ?? ""
            recolor()
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String) -> Bool {
            let text = (textView.text ?? "") as NSString
            let removed = text.substring(with: range).utf8.count
            let spare = TextDocument.maxBytes - (textView.text ?? "").utf8.count + removed
            guard replacement.utf8.count <= spare, !replacement.utf8.contains(0) else { return false }
            guard replacement == "\n" else { return true }
            let line = text.lineRange(for: NSRange(location: range.location, length: 0))
            let prefix = text.substring(with: NSRange(location: line.location, length: range.location - line.location))
            let indent = prefix.prefix { $0 == " " || $0 == "\t" }
            let newline = text.range(of: "\r\n").location == NSNotFound ? "\n" : "\r\n"
            guard !indent.isEmpty || newline == "\r\n" else { return true }
            let inserted = newline + indent
            guard inserted.utf8.count <= spare else { return false }
            CodeEditorControls.apply(text.replacingCharacters(in: range, with: inserted),
                                     selection: NSRange(location: range.location + inserted.utf16.count, length: 0),
                                     to: textView)
            return false
        }

        func recolor() {
            syntaxJob?.cancel()
            guard let canvas = canvas else { return }
            let snapshot = canvas.editor.text ?? ""
            let language = parent.language
            syntaxJob = Task { @MainActor [weak canvas] in
                do { try await Task.sleep(nanoseconds: 160_000_000) } catch { return }
                let worker = Task.detached(priority: .utility) { TextSyntax.layout(snapshot, language: language) }
                let layout = await withTaskCancellationHandler(operation: {
                    await worker.value
                }, onCancel: { worker.cancel() })
                guard !Task.isCancelled, let canvas = canvas else { return }
                canvas.gutter.lines = layout
                let storage = canvas.editor.textStorage
                let length = storage.length
                let selection = canvas.editor.selectedRange
                let typing = canvas.editor.typingAttributes
                storage.beginEditing()
                storage.addAttribute(.foregroundColor, value: UIColor.label, range: NSRange(location: 0, length: length))
                for token in layout.tokens where NSMaxRange(token.range) <= length {
                    storage.addAttribute(.foregroundColor, value: Self.color(token.style), range: token.range)
                }
                storage.endEditing()
                if canvas.editor.selectedRange != selection { canvas.editor.selectedRange = selection }
                canvas.editor.typingAttributes = typing
                canvas.gutter.setNeedsDisplay()
            }
        }

        private static func color(_ style: TextSyntax.Style) -> UIColor {
            switch style {
            case .comment: return .secondaryLabel
            case .string: return UIColor { $0.userInterfaceStyle == .dark ? .systemGreen : UIColor(red: 0.08, green: 0.40, blue: 0.24, alpha: 1) }
            case .keyword: return UIColor { $0.userInterfaceStyle == .dark ? .systemPurple : UIColor(red: 0.49, green: 0.12, blue: 0.58, alpha: 1) }
            case .number: return UIColor { $0.userInterfaceStyle == .dark ? .systemOrange : UIColor(red: 0.60, green: 0.31, blue: 0.04, alpha: 1) }
            case .markup: return .systemBlue
            }
        }
    }
}

final class CodeCanvas: UIView {
    let editor = UITextView()
    let gutter = CodeGutter()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemGroupedBackground
        editor.backgroundColor = .systemBackground
        editor.autocorrectionType = .no
        editor.spellCheckingType = .no
        editor.autocapitalizationType = .none
        editor.smartQuotesType = .no
        editor.smartDashesType = .no
        editor.smartInsertDeleteType = .no
        editor.alwaysBounceVertical = true
        editor.textContainer.widthTracksTextView = true
        editor.textContainerInset = UIEdgeInsets(top: 10, left: 6, bottom: 12, right: 6)
        editor.accessibilityIdentifier = "code-editor"
        gutter.editor = editor
        gutter.isAccessibilityElement = false
        for view in [gutter, editor] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            gutter.leadingAnchor.constraint(equalTo: leadingAnchor),
            gutter.widthAnchor.constraint(equalToConstant: 55),
            gutter.topAnchor.constraint(equalTo: topAnchor),
            gutter.bottomAnchor.constraint(equalTo: bottomAnchor),
            editor.leadingAnchor.constraint(equalTo: gutter.trailingAnchor),
            editor.trailingAnchor.constraint(equalTo: trailingAnchor),
            editor.topAnchor.constraint(equalTo: topAnchor),
            editor.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        gutter.setNeedsDisplay()
    }
}

final class CodeGutter: UIView {
    weak var editor: UITextView?
    var lines = TextSyntax.Layout(lineStarts: [0], tokens: [])

    override func draw(_ rect: CGRect) {
        guard let editor = editor else { return }
        UIColor.secondarySystemGroupedBackground.setFill()
        UIRectFill(bounds)
        let manager = editor.layoutManager
        let container = editor.textContainer
        let top = editor.textContainerInset.top - editor.contentOffset.y
        let visible = CGRect(x: 0, y: -top, width: max(1, editor.bounds.width), height: bounds.height)
        let glyphs = manager.glyphRange(forBoundingRect: visible, in: container)
        let font = UIFont.monospacedDigitSystemFont(ofSize: max(10, (editor.font?.pointSize ?? 14) - 2), weight: .regular)
        func drawNumber(_ number: Int, y: CGFloat) {
            let text = String(number) as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.secondaryLabel]
            text.draw(at: CGPoint(x: max(1, bounds.width - 6 - text.size(withAttributes: attributes).width), y: y),
                      withAttributes: attributes)
        }
        if glyphs.length > 0 {
            manager.enumerateLineFragments(forGlyphRange: glyphs) { line, used, _, glyphRange, _ in
                let character = manager.characterIndexForGlyph(at: glyphRange.location)
                let number = self.lines.line(at: character)
                if self.lines.lineStarts[number - 1] == character {
                    drawNumber(number, y: top + used.minY + (used.height - font.lineHeight) / 2)
                }
            }
        }
        if editor.textStorage.length == 0 || lines.lineStarts.last == editor.textStorage.length {
            let extra = manager.extraLineFragmentRect
            if !extra.isEmpty && top + extra.minY < bounds.height {
                drawNumber(lines.lineStarts.count, y: top + extra.minY + (extra.height - font.lineHeight) / 2)
            }
        }
    }
}
