import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

enum DAV {
    static let collection = """
    <d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>
    """
    static let basicList = """
    <d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontenttype/><d:getcontentlength/>
    <d:getlastmodified/><d:getetag/><d:creationdate/></d:prop></d:propfind>
    """
    static let props = """
    <d:prop><d:resourcetype/><d:getcontenttype/><d:getcontentlength/>
    <d:getlastmodified/><d:getetag/><oc:favorite/><d:creationdate/>
    <oc:owner-display-name/><oc:fileid/><oc:permissions/><oc:checksums/></d:prop>
    """
    static let namespaces = #"xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns""#
    static let list = "<d:propfind \(namespaces)>\(props)</d:propfind>"
    static let stars = """
    <oc:filter-files \(namespaces)>\(props)
    <oc:filter-rules><oc:favorite>1</oc:favorite></oc:filter-rules></oc:filter-files>
    """
    static func star(_ value: Bool) -> String {
        """
        <d:propertyupdate \(namespaces)><d:set><d:prop><oc:favorite>\(value ? 1 : 0)</oc:favorite>
        </d:prop></d:set></d:propertyupdate>
        """
    }
    static func photos(_ uid: String, limit: Int) -> String {
        let escaped = uid.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        return """
        <d:searchrequest \(namespaces)><d:basicsearch><d:select>\(props)</d:select>
        <d:from><d:scope><d:href>/files/\(escaped)</d:href><d:depth>infinity</d:depth></d:scope></d:from>
        <d:where><d:like><d:prop><d:getcontenttype/></d:prop><d:literal>image/%</d:literal></d:like></d:where>
        <d:orderby><d:order><d:prop><d:getlastmodified/></d:prop><d:descending/></d:order></d:orderby>
        <d:limit><d:nresults>\(limit)</d:nresults></d:limit></d:basicsearch></d:searchrequest>
        """
    }
}

final class MultiStatus: NSObject, XMLParserDelegate {
    private let root: URL
    private var rows = [Entry]()
    private var seen = Set<String>()
    private var values = [String:String]()
    private var pending = [String:String]()
    private var href = "", text = ""
    private var valid = false, inProps = false, succeeded = false
    private var failure: Error?
    private let writing: Bool
    private let recovery: Bool
    private let includeRoot: Bool
    private let dates: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    init(root: URL, writing: Bool = false, recovery: Bool = false, includeRoot: Bool = false) {
        self.root = root
        self.writing = writing
        self.recovery = recovery
        self.includeRoot = includeRoot
    }

    func read(_ data: Data) throws -> [Entry] {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        let parsed = parser.parse()
        if let failure = failure { throw failure }
        guard parsed, valid, !writing || succeeded else { throw CloudError.response }
        return rows
    }

    private func recoveryProperties() -> Entry.RecoveryProperties {
        func property(_ key: String) -> String? {
            values[key].flatMap { $0.isEmpty ? nil : $0 }
        }
        let deletedAt = property("trashbin-deletion-time").flatMap {
            Int64($0).map { Date(timeIntervalSince1970: Double($0)) } ?? dates.date(from: $0)
        }
        return Entry.RecoveryProperties(trashName: property("trashbin-filename"),
            originalLocation: property("trashbin-original-location"), deletedAt: deletedAt,
            versionLabel: property("version-label"), size: property("getcontentlength").flatMap { Int64($0) })
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String:String] = [:]) {
        text = ""
        switch name {
        case "multistatus": valid = namespaceURI == "DAV:"
        case "response": values = [:]; href = ""
        case "propstat": pending = [:]; inProps = true
        case "collection": pending["folder"] = "1"
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "href" where !inProps: href = value
        case "status":
            let code = value.split(separator: " ").dropFirst().first.flatMap { Int($0) } ?? 0
            if (200..<300).contains(code) {
                pending["ok"] = "1"
                succeeded = true
            } else if writing || !inProps {
                failure = CloudError.http(code)
            }
        case "propstat":
            if pending["ok"] != nil { values.merge(pending) { _, b in b } }
            inProps = false
        case "response":
            guard !writing, !values.isEmpty else { return }
            do {
                guard !href.isEmpty else { throw CloudError.response }
                let path = try Paths.relative(href, root: root)
                guard includeRoot || !path.isEmpty else { return }
                guard seen.insert(path).inserted else { return }
                rows.append(Entry(path: path, folder: values["folder"] != nil,
                    size: Int64(values["getcontentlength"] ?? "") ?? 0,
                    mime: values["getcontenttype"] ?? "",
                    modified: values["getlastmodified"].flatMap { dates.date(from: $0) },
                    favorite: values["favorite"] == "1", etag: values["getetag"] ?? "",
                    details: Entry.Details(
                        created: values["creationdate"].flatMap { ISO8601DateFormatter().date(from: $0) ?? dates.date(from: $0) },
                        owner: values["owner-display-name"].flatMap { $0.isEmpty ? nil : $0 },
                        fileID: values["fileid"].flatMap { $0.isEmpty ? nil : $0 },
                        permissions: values["permissions"].flatMap { $0.isEmpty ? nil : $0 },
                        checksums: values["checksum"]?.split(whereSeparator: \.isWhitespace).map(String.init)),
                    recovery: recovery ? recoveryProperties() : nil))

            } catch { failure = error }
        case "checksum" where inProps && !value.isEmpty:
            pending["checksum"] = [pending["checksum"], value].compactMap { $0 }.joined(separator: " ")
        default: if inProps { pending[name] = value }
        }
        text = ""
    }
}
