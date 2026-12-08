#if canImport(Vision)
import Foundation
import CoreImage
import Vision
import ImageIO
import UniformTypeIdentifiers
import StickerDayModels

struct PhotoSubjectCandidate: Identifiable, Sendable {
    let id: Int
    let thumbnail: CGImage
}

struct StickerPhotoAnalysis: Sendable {
    let photo: CGImage
    let candidates: [PhotoSubjectCandidate]
}

enum StickerPhotoError: LocalizedError {
    case unreadablePhoto, noSubject, unavailableSubject, renderFailed

    var errorDescription: String? {
        switch self {
        case .unreadablePhoto: return "照片未能读取，请重新拍摄。"
        case .noSubject: return "没有识别到清晰主体。请让物品靠近中央、减少遮挡后重拍。"
        case .unavailableSubject: return "没有选中主体，请点照片中的物品或下方缩略图。"
        case .renderFailed: return "暂时无法生成贴纸，请重新选择主体或重拍。"
        }
    }
}

/// Vision and Core Image run on this actor, away from the UI's main actor.
actor StickerPhotoProcessor {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var observation: VNInstanceMaskObservation?
    private var handler: VNImageRequestHandler?
    private var selectionMap: SubjectSelectionMap?

    func preparePhoto(data: Data) throws -> CGImage {
        try Task.checkCancellation()
        guard var source = CIImage(data: data, options: [.applyOrientationProperty: true]),
              !source.extent.isEmpty else { throw StickerPhotoError.unreadablePhoto }
        source = source.transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
        let scale = min(1, 1600 / max(source.extent.width, source.extent.height))
        source = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let photo = context.createCGImage(source, from: source.extent.integral) else {
            throw StickerPhotoError.unreadablePhoto
        }
        return photo
    }

    func analyze(data: Data) throws -> StickerPhotoAnalysis {
        let photo = try preparePhoto(data: data)
        let request = VNGenerateForegroundInstanceMaskRequest()
        let imageHandler = VNImageRequestHandler(cgImage: photo, orientation: .up)
        try imageHandler.perform([request])
        try Task.checkCancellation()
        guard let result = request.results?.first, !result.allInstances.isEmpty else {
            throw StickerPhotoError.noSubject
        }

        let buffer = result.instanceMask
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent8 else {
            throw StickerPhotoError.renderFailed
        }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(buffer) else { throw StickerPhotoError.renderFailed }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let bytes = address.assumingMemoryBound(to: UInt8.self)
        var labels: [UInt8] = []
        labels.reserveCapacity(width * height)
        var boxes: [Int: CGRect] = [:]
        for y in 0..<height {
            for x in 0..<width {
                let label = bytes[y * stride + x]
                labels.append(label)
                guard label != 0 else { continue }
                let pixel = CGRect(x: x, y: y, width: 1, height: 1)
                boxes[Int(label)] = boxes[Int(label)].map { $0.union(pixel) } ?? pixel
            }
        }
        let candidates = result.allInstances.compactMap { id -> PhotoSubjectCandidate? in
            guard let box = boxes[id] else { return nil }
            let rect = CGRect(x: box.minX / CGFloat(width) * CGFloat(photo.width),
                              y: box.minY / CGFloat(height) * CGFloat(photo.height),
                              width: box.width / CGFloat(width) * CGFloat(photo.width),
                              height: box.height / CGFloat(height) * CGFloat(photo.height)).integral
            guard let thumbnail = photo.cropping(to: rect) else { return nil }
            return PhotoSubjectCandidate(id: id, thumbnail: thumbnail)
        }
        guard !candidates.isEmpty else { throw StickerPhotoError.noSubject }
        observation = result
        handler = imageHandler
        selectionMap = SubjectSelectionMap(width: width, height: height, labels: labels)
        return StickerPhotoAnalysis(photo: photo, candidates: candidates)
    }

    func subject(at point: CGPoint) -> Int? {
        selectionMap?.instanceID(normalizedX: point.x, normalizedY: point.y)
    }

    func makeSticker(subjectID: Int) throws -> CGImage {
        try renderOutline(subjectCutout(subjectID: subjectID))
    }

    func editableCutout(subjectID: Int) throws -> CGImage {
        let cutout = try subjectCutout(subjectID: subjectID)
        guard let image = context.createCGImage(cutout, from: cutout.extent,
            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()) else { throw StickerEditError.unavailable }
        return image
    }

    private func subjectCutout(subjectID: Int) throws -> CIImage {
        try Task.checkCancellation()
        guard let observation, let handler, observation.allInstances.contains(subjectID) else {
            throw StickerPhotoError.unavailableSubject
        }
        let buffer = try observation.generateMaskedImage(ofInstances: IndexSet(integer: subjectID),
            from: handler, croppedToInstancesExtent: true)
        return CIImage(cvPixelBuffer: buffer)
    }

    func editedSticker(base: CGImage, mask: CGImage) throws -> CGImage {
        try Task.checkCancellation()
        guard let edited = base.masking(mask),
              let raster = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8,
                bytesPerRow: base.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = raster.data else { throw StickerEditError.unavailable }
        raster.draw(edited, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var left = base.width, top = base.height, right = -1, bottom = -1
        for y in 0..<base.height {
            let row = pixels.advanced(by: y * raster.bytesPerRow)
            for x in 0..<base.width where row[4 * x + 3] > 0 {
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = y
            }
        }
        guard right >= left else { throw StickerEditError.empty }
        let bounds = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        guard let trimmed = raster.makeImage()?.cropping(to: bounds) else { throw StickerEditError.unavailable }
        return try outlinedSticker(from: trimmed)
    }

    func outlinedSticker(from image: CGImage) throws -> CGImage {
        try renderOutline(CIImage(cgImage: image))
    }

    // Encode once on the processing actor, before enabling the save button.
    // The UI must not compress an image synchronously when the user taps save.
    func encodedPNG(from image: CGImage) throws -> Data {
        try Task.checkCancellation()
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw StickerPhotoError.renderFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw StickerPhotoError.renderFailed }
        try Task.checkCancellation()
        return data as Data
    }

    private func renderOutline(_ cutout: CIImage) throws -> CGImage {
        let dimension = max(cutout.extent.width, cutout.extent.height)
        let border = dimension * 0.04
        let inkEdge = max(1, dimension * 0.003)
        let padding = ceil(border + inkEdge + 4)
        let frame = CGRect(x: 0, y: 0, width: cutout.extent.width + padding * 2,
                           height: cutout.extent.height + padding * 2)
        let clear = CIImage(color: .clear).cropped(to: frame)
        let foreground = cutout.transformed(by: CGAffineTransform(translationX: padding, y: padding))
            .composited(over: clear)
        // Turn alpha into a grayscale mask, then dilate it to form a white paper edge.
        let mask = foreground.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
        let whiteMask = mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: border])
        let inkMask = mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: border + inkEdge])
        let inkOutline = CIImage(color: CIColor(red: 0.22, green: 0.17, blue: 0.13, alpha: 0.65)).cropped(to: frame)
            .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: inkMask])
        let outline = CIImage(color: .white).cropped(to: frame)
            .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: whiteMask])
        let sticker = foreground.composited(over: outline.composited(over: inkOutline)).cropped(to: frame)
        let scale = min(1, 768 / max(frame.width, frame.height))
        let output = sticker.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let outputFrame = CGRect(x: 0, y: 0, width: min(768, ceil(frame.width * scale)), height: min(768, ceil(frame.height * scale)))
        guard let image = context.createCGImage(output, from: outputFrame,
            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()) else { throw StickerPhotoError.renderFailed }
        try Task.checkCancellation()
        return image
    }
}
#endif
