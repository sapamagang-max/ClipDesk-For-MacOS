import Foundation
import ImageIO

enum ImageThumbnail {
    static let types: Set<String> = ["public.png", "public.tiff", "public.jpeg"]
    static let maxImageBytes = 20 * 1024 * 1024
    static let maxThumbnailBytes = 256 * 1024

    /// Reads dimensions and codec before any pixel decode. Multipage and animated images are excluded.
    static func checkedSource(_ bytes: Data, type: String) -> CGImageSource? {
        guard types.contains(type), !bytes.isEmpty, bytes.count <= maxImageBytes,
              let source = CGImageSourceCreateWithData(bytes as CFData, noCache),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetType(source) as String? == type,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, noCache) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              dimensionsAllowed(width: width, height: height)
        else { return nil }
        return source
    }

    static func dimensionsAllowed(width: Int, height: Int) -> Bool {
        (1...12_000).contains(width) && (1...12_000).contains(height) && width <= 40_000_000 / height
    }

    static func makePNG(from source: CGImageSource) -> Data? {
        guard let thumbnail = downsample(source, to: 256),
              let output = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil)
        else { return nil }
        // A rendered CGImage carries no original EXIF/GPS dictionaries into this output.
        CGImageDestinationAddImage(destination, thumbnail, nil)
        guard CGImageDestinationFinalize(destination), CFDataGetLength(output) <= maxThumbnailBytes
        else { return nil }
        return output as Data
    }

    static func displayImage(_ data: Data, size: Int = 64) -> CGImage? {
        guard data.count <= maxThumbnailBytes,
              let source = checkedSource(data, type: "public.png") else { return nil }
        return downsample(source, to: min(256, max(1, size)))
    }

    private static var noCache: CFDictionary { [kCGImageSourceShouldCache: false] as CFDictionary }

    private static func downsample(_ source: CGImageSource, to size: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}
