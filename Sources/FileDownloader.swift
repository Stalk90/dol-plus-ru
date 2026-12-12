import Foundation

/// Downloads release assets and resumes interrupted transfers.
///
/// Resume data is kept in the temporary directory, so a dropped 130 MB image
/// pack continues where it stopped instead of starting over.
final class FileDownloader: NSObject, URLSessionDownloadDelegate {
    enum DownloadError: Error {
        case badResponse
        case rangeUnsupported
        case badChunk
    }
    private var continuation: CheckedContinuation<URL, Error>?
    private var progressHandler: ((Double) -> Void)?
    private var resumeURL: URL?
    private var task: URLSessionDownloadTask?
    private var received: Int64 = 0
    private var expected: Int64 = 0

    private lazy var session: URLSession = {
        URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    }()

    func download(
        from url: URL,
        resumeKey: String,
        progress: @escaping (Double) -> Void
    ) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            self.progressHandler = progress
            self.received = 0
            self.expected = 0

            let resume = FileManager.default.temporaryDirectory
                .appendingPathComponent("resume-\(resumeKey).data")
            self.resumeURL = resume

            let task: URLSessionDownloadTask
            if let data = try? Data(contentsOf: resume), !data.isEmpty {
                task = session.downloadTask(withResumeData: data)
            } else {
                task = session.downloadTask(with: url)
            }
            task.taskDescription = resumeKey
            self.task = task
            task.resume()
        }
    }

    /// Downloads a small JSON asset (the HTML chunk table).
    func fetchData(_ url: URL, timeout: TimeInterval = 30) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("DoLPlusLauncher", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw DownloadError.badResponse
        }
        return data
    }

    /// Fetches one chunk range. Throws when the server ignores the Range header
    /// or returns the wrong bytes, so callers can fall back.
    func fetchChunk(url: URL, chunk: ChunkList.Chunk) async throws -> Data {
        let end = chunk.offset + chunk.size - 1
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("bytes=\(chunk.offset)-\(end)", forHTTPHeaderField: "Range")
        request.setValue("DoLPlusLauncher", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 206 else {
            throw DownloadError.rangeUnsupported
        }
        guard data.count == chunk.size,
              FileDigest.sha256(of: data) == chunk.sha256 else {
            throw DownloadError.badChunk
        }
        return data
    }

    /// Stops the transfer and keeps resume data for the next attempt.
    func pause() {
        task?.cancel(byProducingResumeData: { [weak self] data in
            guard let self, let data, let resumeURL = self.resumeURL else { return }
            try? data.write(to: resumeURL, options: .atomic)
        })
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        received = totalBytesWritten
        if totalBytesExpectedToWrite > 0 {
            expected = totalBytesExpectedToWrite
        }
        let total = expected > 0 ? expected : max(totalBytesWritten, 1)
        progressHandler?(min(Double(received) / Double(total), 1.0))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let name = downloadTask.taskDescription ?? "asset"
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("DoLDownload-\(name)-\(UUID().uuidString).zip")

        do {
            try FileManager.default.moveItem(at: location, to: destination)
            if let resumeURL {
                try? FileManager.default.removeItem(at: resumeURL)
            }
            continuation?.resume(returning: destination)
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
        progressHandler = nil
        received = 0
        expected = 0
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error, let continuation else { return }
        let userInfo = (error as NSError).userInfo
        if let data = userInfo[NSURLSessionDownloadTaskResumeData] as? Data,
           let resumeURL {
            try? data.write(to: resumeURL, options: .atomic)
        }
        continuation.resume(throwing: error)
        self.continuation = nil
        progressHandler = nil
    }
}
