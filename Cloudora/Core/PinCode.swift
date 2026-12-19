import Foundation

enum PinCode {
    static let length = 6

    static func append(_ digit: Int, to value: inout String) {
        guard (0...9).contains(digit), value.utf8.count < length else { return }
        value += String(digit)
    }

    static func digits(_ value: String) -> String {
        String(decoding: value.utf8.filter { (48...57).contains($0) }.prefix(length), as: UTF8.self)
    }

    static func valid(_ value: String) -> Bool { value.utf8.count == length && digits(value) == value }

    static func matches(_ candidate: String, _ expected: String) -> Bool {
        guard candidate.utf8.count == expected.utf8.count else { return false }
        return zip(candidate.utf8, expected.utf8).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    static func delay(after failures: Int) -> Int {
        guard failures >= 5 else { return 0 }
        return 30 * min(10, failures - 4)
    }
}

struct PinPromptState {
    private(set) var offersPIN = true
    private var automaticAttempted = false

    mutating func beginLock(enrolled: Bool) {
        offersPIN = !enrolled
        automaticAttempted = false
    }

    mutating func claimAutomaticAttempt() -> Bool {
        guard !offersPIN, !automaticAttempted else { return false }
        automaticAttempted = true
        return true
    }

    mutating func deferAutomaticAttempt() { automaticAttempted = false }
    mutating func revealPIN() { offersPIN = true }
}
