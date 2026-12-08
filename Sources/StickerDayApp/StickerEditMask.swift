import CoreGraphics
import Foundation

enum StickerEditError: LocalizedError {
    case empty, unavailable

    var errorDescription: String? {
        switch self {
        case .empty: "贴纸已擦空，请恢复一部分或重置。"
        case .unavailable: "暂时无法调整贴纸，请重试。"
        }
    }
}

// A private grayscale draft. White reveals the original cutout, including its soft alpha.
final class StickerEditMask {
    private let context: CGContext
    private(set) var isAutomatic: Bool

    init(base: CGImage, previous: CGImage?) throws {
        let bounds = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        guard let context = CGContext(data: nil, width: base.width, height: base.height,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw StickerEditError.unavailable }
        self.context = context
        isAutomatic = previous == nil
        if let previous { context.draw(previous, in: bounds) }
        else {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(bounds)
        }
        // The brush and CGImage crop rectangles use top-left image coordinates.
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.setLineCap(.round)
    }

    func paint(from start: CGPoint, to end: CGPoint, diameter: CGFloat, restore: Bool) {
        let gray: CGFloat = restore ? 1 : 0
        if start == end {
            context.setFillColor(gray: gray, alpha: 1)
            context.fillEllipse(in: CGRect(x: end.x - diameter / 2, y: end.y - diameter / 2,
                                           width: diameter, height: diameter))
        } else {
            context.setStrokeColor(gray: gray, alpha: 1)
            context.setLineWidth(diameter)
            context.beginPath()
            context.move(to: start)
            context.addLine(to: end)
            context.strokePath()
        }
        isAutomatic = false
    }

    func reset() {
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        isAutomatic = true
    }

    func snapshot() throws -> CGImage {
        guard let image = context.makeImage() else { throw StickerEditError.unavailable }
        return image
    }
}
