import Foundation

enum OperationAccess {
    case exclusive
    case file(path: String, writing: Bool)

    func conflicts(with other: Self) -> Bool {
        guard case .file(let left, let leftWrites) = self, case .file(let right, let rightWrites) = other
        else { return true }
        guard leftWrites || rightWrites else { return false }
        let a = Self.components(left)
        let b = Self.components(right)
        return a.starts(with: b) || b.starts(with: a)
    }

    private static func components(_ path: String) -> [String] {
        path.split(separator: "/").map {
            String($0).precomposedStringWithCanonicalMapping
                .folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        }
    }

    func canStart(while active: [Self], limit: Int) -> Bool {
        active.count < max(1, min(3, limit)) && !active.contains(where: { conflicts(with: $0) })
    }
}

struct OperationProgress {
    let fraction: Double?
    let rate: Double
    let remaining: Double?

    init(completed: Int64, total: Int64, delta: Int64, seconds: Double) {
        let processed = max(0, completed)
        fraction = total > 0 ? min(1, Double(processed) / Double(total)) : nil
        rate = seconds > 0 && seconds.isFinite ? Double(max(0, delta)) / seconds : 0
        remaining = total > 0 && rate > 0 && rate.isFinite
            ? Double(max(0, total - min(total, processed))) / rate
            : nil
    }
}
