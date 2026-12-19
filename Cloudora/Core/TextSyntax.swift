
import Foundation

enum TextSyntax {
    enum Style: Int, CaseIterable {
        case comment, string, keyword, number, markup
    }

    struct Token {
        let range: NSRange
        let style: Style
    }

    struct Layout {
        let lineStarts: [Int]
        let tokens: [Token]

        func line(at offset: Int) -> Int {
            var low = 0
            var high = lineStarts.count
            while low < high {
                let mid = low + (high - low) / 2
                if lineStarts[mid] <= offset { low = mid + 1 } else { high = mid }
            }
            return max(1, low)
        }
    }

    static func layout(_ text: String, language: TextLanguage) -> Layout {
        var lines = [0]
        var offset = 0
        var sawCR = false
        for char in text.utf16 {
            if char == 10 {
                if sawCR { lines[lines.count - 1] = offset + 1 }
                else { lines.append(offset + 1) }
            } else if char == 13 {
                lines.append(offset + 1)
            }
            sawCR = char == 13
            offset += 1
        }
        let patterns = grammar(language)
        guard !patterns.isEmpty, !Task.isCancelled else { return Layout(lineStarts: lines, tokens: []) }
        let expression = patterns.map { "(" + $0.pattern + ")" }.joined(separator: "|")
        guard let regex = try? NSRegularExpression(pattern: expression, options: [.anchorsMatchLines]) else {
            return Layout(lineStarts: lines, tokens: [])
        }
        var result = [Token]()
        regex.enumerateMatches(in: text, range: NSRange(location: 0, length: offset)) { match, _, stop in
            if Task.isCancelled || result.count >= 12_000 {
                stop.pointee = true
                return
            }
            guard let match = match else { return }
            for (index, rule) in patterns.enumerated() {
                let range = match.range(at: index + 1)
                if range.location != NSNotFound {
                    result.append(Token(range: range, style: rule.style))
                    break
                }
            }
        }
        return Layout(lineStarts: lines, tokens: result)
    }

    private typealias Rule = (style: Style, pattern: String)

    private static func grammar(_ language: TextLanguage) -> [Rule] {
        let quotes = #"\"(?:\\[^\r\n]|[^\"\\\r\n])*\"|'(?:\\[^\r\n]|[^'\\\r\n])*'"#
        let number = #"\b(?:0x[0-9A-Fa-f]+|\d+(?:\.\d+)?)\b"#
        let slashComment = #"//[^\r\n]*|/\*[\s\S]*?(?:\*/|\z)"#
        let hashComment = #"#[^\r\n]*"#
        switch language {
        case .plain: return []
        case .json:
            return [(.string, quotes), (.keyword, #"\b(?:true|false|null)\b"#), (.number, number)]
        case .yaml, .ini, .config:
            return [(.comment, hashComment + #"|^[ \t]*;[^\r\n]*"#), (.string, quotes),
                    (.markup, #"^[ \t]*[A-Za-z0-9_.-]+[ \t]*[:=]|^\[[^\]\r\n]+\]"#), (.number, number)]
        case .xml, .html:
            return [(.comment, #"<!--[\s\S]*?(?:-->|\z)"#), (.string, quotes),
                    (.markup, #"</?[A-Za-z_][A-Za-z0-9_.:-]*|/?>|&[A-Za-z0-9#]+;"#)]
        case .css:
            return [(.comment, #"/\*[\s\S]*?(?:\*/|\z)"#), (.string, quotes),
                    (.markup, #"[-A-Za-z]+(?=\s*:)|#[0-9A-Fa-f]{3,8}\b|@[A-Za-z-]+"#), (.number, number)]
        case .javascript, .swift:
            return [(.comment, slashComment), (.string, quotes),
                    (.keyword, #"\b(?:let|var|const|func|function|class|struct|protocol|enum|import|return|if|else|guard|switch|case|break|for|while|throw|throws|try|catch|async|await|self|this|nil|null|true|false|public|private|extension|new|export)\b"#),
                    (.number, number)]
        case .python, .shell:
            return [(.comment, hashComment), (.string, quotes),
                    (.keyword, #"\b(?:def|class|import|from|return|yield|if|elif|else|for|while|try|except|finally|raise|with|as|lambda|None|True|False|then|fi|do|done|case|esac|export|local|function|in)\b"#),
                    (.number, number)]
        case .markdown:
            return [(.comment, #"<!--[\s\S]*?(?:-->|\z)"#),
                    (.markup, #"^[ \t]{0,3}#{1,6}[ \t][^\r\n]*|\[[^\]\r\n]+\]\([^\)\r\n]*\)|\*\*[^\r\n*]+\*\*"#),
                    (.string, "\\x60[^\\x60\\r\\n]+\\x60")]
        case .log:
            return [(.keyword, #"\b(?:DEBUG|INFO|WARN|WARNING|ERROR|FATAL|CRITICAL)\b"#), (.number, number)]
        }
    }
}
