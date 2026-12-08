import SwiftUI
import StickerDayModels

#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct CustomStickerArtwork: View {
    let sticker: Sticker
    let size: CGFloat

    var body: some View {
        Group {
            if let image = loadImage() {
                image.resizable().scaledToFit()
            } else {
                Image(systemName: "photo.badge.exclamationmark")
                    .font(.system(size: size * 0.4))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(sticker.name)
    }

    private func loadImage() -> Image? {
        guard let store = try? LocalStickerAssetStore.defaultStore(),
              let url = store.fileURL(for: sticker.value) else { return nil }
        #if os(iOS)
        if let cached = StickerImageCache.images.object(forKey: url.path as NSString) {
            return Image(uiImage: cached)
        }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale) * 4
        StickerImageCache.images.setObject(image, forKey: url.path as NSString, cost: cost)
        return Image(uiImage: image)
        #else
        return NSImage(contentsOf: url).map { Image(nsImage: $0) }
        #endif
    }
}

#if os(iOS)
private enum StickerImageCache {
    static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 80
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()
}
#endif
