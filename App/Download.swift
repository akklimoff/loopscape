import CryptoKit
import Foundation

/// Blocking downloads for the queues that keep the clip tools and the app itself up to date.
enum Download {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 15 * 60
        return URLSession(configuration: configuration)
    }()

    /// A file URL, which a rehearsed update comes from, is answered without a status.
    private static func status(of response: URLResponse?) -> Int {
        (response as? HTTPURLResponse)?.statusCode ?? (response?.url?.isFileURL == true ? 200 : 0)
    }

    static func data(_ url: URL) throws -> Data {
        let done = DispatchSemaphore(value: 0)
        var result: Result<Data, Error> = .failure(Failure(description: "\(url.lastPathComponent): no reply"))
        session.dataTask(with: url) { data, response, error in
            defer { done.signal() }
            if let error { return result = .failure(error) }
            let status = status(of: response)
            guard status == 200, let data else {
                return result = .failure(Failure(description: "\(url.lastPathComponent): status \(status)"))
            }
            result = .success(data)
        }.resume()
        done.wait()
        return try result.get()
    }

    static func file(_ url: URL, into directory: URL,
                     progress: @escaping (Double) -> Void) throws -> URL {
        let done = DispatchSemaphore(value: 0)
        var result: Result<URL, Error> = .failure(Failure(description: "\(url.lastPathComponent): no reply"))
        let kept = directory.appendingPathComponent(".\(url.lastPathComponent)")
        let task = session.downloadTask(with: url) { location, response, error in
            defer { done.signal() }
            if let error { return result = .failure(error) }
            let status = status(of: response)
            guard status == 200, let location else {
                return result = .failure(Failure(description: "\(url.lastPathComponent): status \(status)"))
            }
            do {
                try? FileManager.default.removeItem(at: kept)
                try FileManager.default.moveItem(at: location, to: kept)
                result = .success(kept)
            } catch {
                result = .failure(error)
            }
        }
        let observation = task.progress.observe(\.fractionCompleted) { reported, _ in
            progress(reported.fractionCompleted)
        }
        task.resume()
        done.wait()
        observation.invalidate()
        return try result.get()
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
