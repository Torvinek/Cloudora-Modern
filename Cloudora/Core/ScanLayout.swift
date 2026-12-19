import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

enum ScanQuality: String, CaseIterable {
    case compact, standard, high

    var title: String { "scanQuality_" + rawValue }

    var maxPixels: Int {
        switch self {
        case .compact: return 1_100
        case .standard: return 1_750
        case .high: return 2_480
        }
    }

    var compression: Double {
        switch self {
        case .compact: return 0.55
        case .standard: return 0.76
        case .high: return 0.90
        }
    }
}

struct ScanCrop: Equatable {
    var left = 0.0, top = 0.0, right = 0.0, bottom = 0.0

    var normalized: CGRect {
        let x = min(max(left, 0), 0.45)
        let y = min(max(top, 0), 0.45)
        return CGRect(x: x, y: y, width: 1 - x - min(max(right, 0), 0.45),
                      height: 1 - y - min(max(bottom, 0), 0.45))
    }

    func pixels(width: Int, height: Int) -> CGRect {
        let n = normalized
        let x = (n.minX * Double(width)).rounded()
        let y = (n.minY * Double(height)).rounded()
        let right = (n.maxX * Double(width)).rounded()
        let bottom = (n.maxY * Double(height)).rounded()
        return CGRect(x: x, y: y, width: max(1, right - x), height: max(1, bottom - y))
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
    }
}

enum ScanLayout {
    static func placement(width: Int, height: Int, quarterTurns: Int) -> (page: CGRect, image: CGRect) {
        let portrait = quarterTurns.isMultiple(of: 2) ? height >= width : width >= height
        let box = CGRect(x: 0, y: 0, width: portrait ? 595 : 842, height: portrait ? 842 : 595)
        let upright = quarterTurns.isMultiple(of: 2) ? box : CGRect(x: 0, y: 0, width: box.height, height: box.width)
        let scale = min((upright.width - 32) / CGFloat(width), (upright.height - 32) / CGFloat(height))
        let w = CGFloat(width) * scale
        let h = CGFloat(height) * scale
        return (box, CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
    }
}
