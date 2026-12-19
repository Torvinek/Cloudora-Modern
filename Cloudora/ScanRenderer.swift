import UIKit
import ImageIO
import UniformTypeIdentifiers

enum ScanRenderer {
    static let maxPages = ScanPDF.maxPages

    static func cameraPage(_ image: UIImage, store: LocalStore) throws -> ScanPage {
        let pixels = image.size.width * image.scale
        let height = image.size.height * image.scale
        guard pixels > 0, height > 0 else { throw CloudError.unsupported }
        let maxSize = CGFloat(ScanQuality.high.maxPixels)
        let ratio = min(1, maxSize / max(pixels, height))
        let size = CGSize(width: max(1, (pixels * ratio).rounded()), height: max(1, (height * ratio).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let scaled = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cg = scaled.cgImage else { throw CloudError.unsupported }
        return try stage(cg, store: store)
    }

    static func importPage(_ url: URL, store: LocalStore) throws -> ScanPage {
        guard let image = ScanPDF.thumbnail(url, maxPixels: ScanQuality.high.maxPixels) else { throw CloudError.unsupported }
        return try stage(image, store: store)
    }

    private static func stage(_ cg: CGImage, store: LocalStore) throws -> ScanPage {
        let file = try store.stage("page.jpg")
        do { try ScanPDF.writeJPEG(cg, to: file, quality: 0.94) }
        catch {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            throw error
        }
        return ScanPage(file: file)
    }

}
