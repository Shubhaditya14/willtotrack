import ImageIO
import SwiftUI
import UIKit

/// Loads bundled exercise media (flat at the app bundle root, see docs/DATA_MODEL.md).
/// Decoding runs off the main thread. Files are displayed as-is; nothing is re-encoded or enlarged
/// on disk.
nonisolated enum ExerciseMedia {
    static func url(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: nil)
    }

    /// A downscaled still for list rows.
    @concurrent
    static func thumbnail(named name: String, maxPixelSize: Int) async -> UIImage? {
        guard let url = url(name), let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            .map { UIImage(cgImage: $0) }
    }

    /// A full-size still (flipbook frames).
    @concurrent
    static func image(named name: String) async -> UIImage? {
        guard let url = url(name), let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)?.preparingForDisplay()
    }

    /// All frames of a GIF as one looping UIImage, using the GIF's own frame delays.
    @concurrent
    static func animatedGIF(named name: String) async -> UIImage? {
        guard let url = url(name), let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        else { return nil }
        var frames: [UIImage] = []
        var duration = 0.0
        for index in 0..<CGImageSourceGetCount(source) {
            guard let frame = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            frames.append(UIImage(cgImage: frame))
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime as String] as? Double)
                ?? (gif?[kCGImagePropertyGIFDelayTime as String] as? Double) ?? 0.1
            duration += max(delay, 0.02)
        }
        return frames.isEmpty ? nil : UIImage.animatedImage(with: frames, duration: duration)
    }
}

/// Keeps recently shown list thumbnails in memory.
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 400
    }

    func thumbnail(named name: String) async -> UIImage? {
        if let hit = cache.object(forKey: name as NSString) { return hit }
        guard let image = await ExerciseMedia.thumbnail(named: name, maxPixelSize: 132) else {
            return nil
        }
        cache.setObject(image, forKey: name as NSString)
        return image
    }
}

struct ExerciseThumbnail: View {
    let file: String?
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(.quaternary)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "figure.strengthtraining.traditional").foregroundStyle(.secondary)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: file) {
            image = nil
            if let file { image = await ThumbnailCache.shared.thumbnail(named: file) }
        }
    }
}

/// UIImageView plays animated UIImages; SwiftUI's Image does not.
struct AnimatedImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateUIView(_ view: UIImageView, context: Context) {
        view.image = image
    }
}
