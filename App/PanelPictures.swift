import AVFoundation
import ImageIO

final class PanelArt {
    let image: CGImage
    let tint: PanelTint

    init(image: CGImage) {
        self.image = image
        tint = ScenePalette(image: image).map { PanelTint($0) } ?? .neutral
    }
}

/// Small pictures of packs and clips. The posters beside the videos are up to 4K, so they are
/// decoded at the size they are shown in, off the main thread, and kept.
final class PanelPictures {
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private let cache = NSCache<NSString, PanelArt>()

    static func poster(beside video: URL) -> URL? {
        let bare = video.deletingPathExtension()
        return ["jpg", "jpeg", "png", "heic"].map { bare.appendingPathExtension($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// `file` is a picture, or a video that is shown by its poster or its first frame.
    func load(_ file: URL, width: Int, completion: @escaping (PanelArt?) -> Void) {
        queue.addOperation { [cache] in
            let changed = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
            let key = "\(file.path)|\(changed?.timeIntervalSince1970 ?? 0)|\(width)" as NSString
            var art = cache.object(forKey: key)
            if art == nil {
                art = (Self.picture(file, width: width) ?? Self.poster(beside: file).flatMap { Self.picture($0, width: width) }
                    ?? Self.firstFrame(file, width: width)).map(PanelArt.init)
                if let art { cache.setObject(art, forKey: key) }
            }
            DispatchQueue.main.async { completion(art) }
        }
    }

    private static func picture(_ file: URL, width: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: width,
        ] as [CFString: Any] as CFDictionary)
    }

    private static func firstFrame(_ file: URL, width: Int) -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: width, height: width)
        return try? generator.copyCGImage(at: .zero, actualTime: nil)
    }
}
