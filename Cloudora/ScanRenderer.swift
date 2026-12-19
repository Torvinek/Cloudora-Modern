import UIKit
import ImageIO
import UniformTypeIdentifiers

struct ScanPage: Identifiable {
    let id = UUID()
    let file: URL
    var turns = 0
    var crop = ScanCrop()
}

enum ScanRenderer {
    static let maxPages = 24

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
        guard let image = thumbnail(url, maxPixels: ScanQuality.high.maxPixels) else { throw CloudError.unsupported }
        return try stage(image, store: store)
    }

    static func thumbnail(_ url: URL, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ] as CFDictionary)
    }

    private static func stage(_ cg: CGImage, store: LocalStore) throws -> ScanPage {
        let file = try store.stage("page.jpg")
        do { try writeJPEG(cg, to: file, quality: 0.94) }
        catch {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            throw error
        }
        return ScanPage(file: file)
    }

    private static func writeJPEG(_ image: CGImage, to url: URL, quality: Double) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CloudError.unsupported
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CloudError.unsupported }
    }

    static func pdf(pages: [ScanPage], quality: ScanQuality, to destination: URL,
                    progress: (Int) -> Void) throws {
        guard !pages.isEmpty, pages.count <= maxPages,
              let pdf = CGContext(destination as CFURL, mediaBox: nil, nil) else { throw CloudError.unsupported }
        defer { pdf.closePDF() }
        for (index, page) in pages.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let jpeg = destination.deletingLastPathComponent().appendingPathComponent("pdf-page-\(index).jpg")
                defer { try? FileManager.default.removeItem(at: jpeg) }
                guard let image = thumbnail(page.file, maxPixels: quality.maxPixels),
                      let cropped = image.cropping(to: page.crop.pixels(width: image.width, height: image.height))
                else { throw CloudError.unsupported }
                try writeJPEG(cropped, to: jpeg, quality: quality.compression)
                guard let provider = CGDataProvider(url: jpeg as CFURL),
                      let rendered = CGImage(jpegDataProviderSource: provider, decode: nil,
                                             shouldInterpolate: true, intent: .defaultIntent)
                else { throw CloudError.unsupported }
                let layout = ScanLayout.placement(width: rendered.width, height: rendered.height, quarterTurns: page.turns)
                var box = layout.page
                let media = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
                pdf.beginPDFPage([kCGPDFContextMediaBox as String: media] as CFDictionary)
                pdf.translateBy(x: box.midX, y: box.midY)
                pdf.rotate(by: -CGFloat(page.turns) * .pi / 2)
                pdf.draw(rendered, in: layout.image)
                pdf.endPDFPage()
            }
            progress(index + 1)
        }
    }
}
