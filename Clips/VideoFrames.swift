import CoreGraphics
import Foundation
import ImageIO

/// What a video's preview pictures tell without a yt-dlp run: whether it moves or is an album
/// cover uploaded as a video, and whether it may be a blur. YouTube keeps three small frames of
/// every video, from a quarter, a half and three quarters in; on a cover all three are the same.
enum VideoFrames {
    /// Mean brightness change between frames, out of 255. Covers measured 0–3.4, lyrics over a
    /// photograph 4–9, filmed or animated video from 12 up.
    static let stillBelow = 3.5
    static let calmBelow = 12.0
    private static let width = 40, height = 30

    /// A video whose frames cannot be had is left out of the result.
    static func motion(of videoIDs: [String]) -> [String: Double] {
        var result: [String: Double] = [:]
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: videoIDs.count) { index in
            guard let motion = motion(of: videoIDs[index]) else { return }
            lock.lock()
            result[videoIDs[index]] = motion
            lock.unlock()
        }
        return result
    }

    private static func motion(of videoID: String) -> Double? {
        var frames = [[UInt8]?](repeating: nil, count: 3)
        let lock = NSLock()
        let group = DispatchGroup()
        for index in frames.indices {
            guard let url = URL(string: "https://i.ytimg.com/vi/\(videoID)/\(index + 1).jpg") else { return nil }
            group.enter()
            URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 5)) { data, _, _ in
                let frame = data.flatMap(brightness)
                lock.lock()
                frames[index] = frame
                lock.unlock()
                group.leave()
            }.resume()
        }
        group.wait()
        let known = frames.compactMap { $0 }.filter { !isBlank($0) }
        return known.count < 2 ? nil : change(between: known)
    }

    /// Some videos, official ones among them, have a plain grey picture in place of each frame.
    static func isBlank(_ frame: [UInt8]) -> Bool {
        guard let darkest = frame.min(), let lightest = frame.max() else { return true }
        return lightest - darkest < 8
    }

    /// No video short of 720p has a large preview, but neither do some older 1080p ones.
    static func withoutLargePreview(among videoIDs: [String]) -> Set<String> {
        var result: Set<String> = []
        let lock = NSLock()
        let group = DispatchGroup()
        for videoID in videoIDs {
            guard let url = URL(string: "https://i.ytimg.com/vi/\(videoID)/maxresdefault.jpg") else { continue }
            var request = URLRequest(url: url, timeoutInterval: 5)
            request.httpMethod = "HEAD"
            group.enter()
            URLSession.shared.dataTask(with: request) { _, response, _ in
                if (response as? HTTPURLResponse)?.statusCode == 404 {
                    lock.lock()
                    result.insert(videoID)
                    lock.unlock()
                }
                group.leave()
            }.resume()
        }
        group.wait()
        return result
    }

    static func change(between frames: [[UInt8]]) -> Double {
        var largest = 0.0
        for (index, first) in frames.enumerated() {
            for second in frames.dropFirst(index + 1) {
                let total = zip(first, second).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
                largest = max(largest, Double(total) / Double(max(first.count, 1)))
            }
        }
        return largest
    }

    static func brightness(of jpeg: Data) -> [UInt8]? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }
}
