import AppKit
import AVFoundation
import CoreImage

/// AVAssetImageGenerator cannot read an HLS asset, so the still is one of the frames the
/// player is already decoding; waiting for the first one doubles as the first-frame signal
/// that lifts the curtain.
enum StreamStill {
    /// Longer than a stream may stall: one that never starts fails and gives way to the pack
    /// before the curtain could open on a black layer.
    static let timeout: TimeInterval = ScreenWallpaper.stallTimeout + 5
    private static let interval: TimeInterval = 0.1

    static func firstFrame(of player: AVPlayer, isPositioned: @escaping () -> Bool,
                           completion: @escaping (CVPixelBuffer?) -> Void) {
        guard let item = player.currentItem else { return completion(nil) }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes:
            [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(output)
        poll(item: item, output: output, isPositioned: isPositioned,
             until: Date().addingTimeInterval(timeout), completion: completion)
    }

    /// The grab starts right after play(stream:at:), while the seek to the start position is
    /// still pending; until it completes the output keeps handing back the frame it held from
    /// before the seek, and the clock leaves zero sooner than that frame changes. So the seek's
    /// completion, not currentTime(), is what the still waits for.
    private static func poll(item: AVPlayerItem, output: AVPlayerItemVideoOutput,
                             isPositioned: @escaping () -> Bool, until deadline: Date,
                             completion: @escaping (CVPixelBuffer?) -> Void) {
        let time = item.currentTime()
        if isPositioned(),
           output.hasNewPixelBuffer(forItemTime: time),
           let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
            item.remove(output)
            completion(buffer)
            return
        }
        guard Date() < deadline else {
            item.remove(output)
            completion(nil)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
            poll(item: item, output: output, isPositioned: isPositioned, until: deadline,
                 completion: completion)
        }
    }

    static func write(_ buffer: CVPixelBuffer, to file: URL) -> Bool {
        let image = CIImage(cvPixelBuffer: buffer)
        guard let frame = CIContext().createCGImage(image, from: image.extent, format: .RGBA8,
                                                    colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!),
              let jpeg = NSBitmapImageRep(cgImage: frame)
                  .representation(using: .jpeg, properties: [.compressionFactor: 0.9])
        else { return false }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        return (try? jpeg.write(to: file, options: .atomic)) != nil
    }
}
