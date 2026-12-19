import Foundation

enum TextProblem: Error, LocalizedError {
    case size, encoding, readOnly, conflict

    var errorDescription: String? {
        switch self {
        case .size: return tr("textSizeLimit")
        case .encoding: return tr("textEncoding")
        case .readOnly: return tr("textNoValidator")
        case .conflict: return tr("textConflict")
        }
    }
}

enum TextLanguage: String {
    case plain = "TXT", json = "JSON", yaml = "YAML", xml = "XML", html = "HTML"
    case css = "CSS", javascript = "JavaScript", python = "Python", swift = "Swift"
    case markdown = "Markdown", ini = "INI", config = "CONF", log = "LOG", shell = "SH"

    init?(name: String) {
        switch (name as NSString).pathExtension.lowercased() {
        case "txt": self = .plain
        case "json": self = .json
        case "yaml", "yml": self = .yaml
        case "xml": self = .xml
        case "html", "htm": self = .html
        case "css": self = .css
        case "js", "mjs", "cjs": self = .javascript
        case "py": self = .python
        case "swift": self = .swift
        case "md", "markdown": self = .markdown
        case "ini": self = .ini
        case "conf": self = .config
        case "log": self = .log
        case "sh": self = .shell
        default: return nil
        }
    }
}

struct StrongETag: Equatable {
    let value: String

    init?(_ header: String?) {
        guard let value = header?.trimmingCharacters(in: .whitespaces),
              value.utf8.count >= 2, value.utf8.first == 34, value.utf8.last == 34,
              value.utf8.dropFirst().dropLast().allSatisfy({ $0 == 33 || (35...126).contains($0) })
        else { return nil }
        self.value = value
    }
}

struct TextDocument {
    static let maxBytes = 512 * 1024
    private static let bom = Data([0xef, 0xbb, 0xbf])
    let text: String
    let hasBOM: Bool
    let revision: StrongETag?

    init(file: URL, revision: StrongETag? = nil) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var data = Data()
        while data.count <= Self.maxBytes {
            let wants = min(64 * 1024, Self.maxBytes + 1 - data.count)
            guard let chunk = try handle.read(upToCount: wants), !chunk.isEmpty else { break }
            data.append(chunk)
        }
        try self.init(data: data, revision: revision)
    }

    init(data: Data, revision: StrongETag? = nil) throws {
        guard data.count <= Self.maxBytes else { throw TextProblem.size }
        hasBOM = data.starts(with: Self.bom)
        let bytes = hasBOM ? data.dropFirst(Self.bom.count) : data[...]
        guard !bytes.contains(0), let text = String(data: bytes, encoding: .utf8) else { throw TextProblem.encoding }
        self.text = text
        self.revision = revision
    }

    func bytes(for text: String) throws -> Data {
        guard text.utf8.count + (hasBOM ? Self.bom.count : 0) <= Self.maxBytes else { throw TextProblem.size }
        guard !text.utf8.contains(0) else { throw TextProblem.encoding }
        var data = hasBOM ? Self.bom : Data()
        data.append(contentsOf: text.utf8)
        return data
    }
}
