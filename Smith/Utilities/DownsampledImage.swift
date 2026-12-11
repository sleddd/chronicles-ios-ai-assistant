import SwiftUI
import ImageIO
import SmithCore

/// Pictures decoded at the size they are shown, not the size they were taken, and kept for
/// the next redraw: a photo's bytes are read once per size instead of on every body.
enum DownsampledImage {
    /// The decoded pictures, by their bytes and the size they were made for. The system
    /// empties it when memory runs short.
    private static let decodedPictures: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = maximumCachedPictures
        return cache
    }()
    private static let maximumCachedPictures = 120

    /// The picture in `data`, its longest side at most `longestSidePixels`.
    static func image(_ data: Data, longestSidePixels: CGFloat) -> Image? {
        let pixelSize = Int(longestSidePixels.rounded(.up))
        let cacheKey = "\(data.count)-\(data.hashValue)-\(pixelSize)" as NSString
        return cachedOrDecoded(cacheKey, pixelSize: pixelSize) { data }
    }

    /// The picture in a data URL (an entry's picture as Chronicles keeps it), its longest side
    /// at most `longestSidePixels`; the text is only decoded when the picture isn't kept already.
    static func image(dataURL: String, longestSidePixels: CGFloat) -> Image? {
        let pixelSize = Int(longestSidePixels.rounded(.up))
        let cacheKey = "url-\(dataURL.utf8.count)-\(dataURL.hashValue)-\(pixelSize)" as NSString
        return cachedOrDecoded(cacheKey, pixelSize: pixelSize) { JournalLibrary.pictureData(dataURL) }
    }

    private static func cachedOrDecoded(_ cacheKey: NSString, pixelSize: Int, pictureData: () -> Data?) -> Image? {
        if let cached = decodedPictures.object(forKey: cacheKey) { return Image(decorative: cached, scale: 1) }
        guard pixelSize > 0, let data = pictureData(), let decoded = downsample(data, pixelSize: pixelSize) else { return nil }
        decodedPictures.setObject(decoded, forKey: cacheKey)
        return Image(decorative: decoded, scale: 1)
    }

    private static func downsample(_ data: Data, pixelSize: Int) -> CGImage? {
        // Not decoded up front: only the small copy is ever made
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            // Turned the way the camera meant, as UIImage and NSImage would show it
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize,
        ] as [CFString: Any] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions)
    }
}
