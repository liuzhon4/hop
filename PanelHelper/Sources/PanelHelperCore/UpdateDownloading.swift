import Foundation

public enum DownloadHostPolicy {
    public static func isAllowed(_ host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }
}

public struct DownloadedUpdate: Equatable, Sendable {
    public let zipURL: URL
    public let signatureFileURL: URL?

    public init(zipURL: URL, signatureFileURL: URL?) {
        self.zipURL = zipURL
        self.signatureFileURL = signatureFileURL
    }
}

public protocol UpdateDownloading: Sendable {
    func download(
        asset: ReleaseAsset,
        signatureURL: URL?,
        into directory: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadedUpdate
}

public final class URLSessionUpdateDownloader: NSObject, UpdateDownloading, @unchecked Sendable {
    private let configuration: URLSessionConfiguration

    public init(configuration: URLSessionConfiguration? = nil) {
        if let configuration {
            self.configuration = configuration.copy() as! URLSessionConfiguration
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 120
            config.httpCookieStorage = nil
            config.httpCookieAcceptPolicy = .never
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.configuration = config
        }
        super.init()
    }

    public func download(
        asset: ReleaseAsset,
        signatureURL: URL?,
        into directory: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadedUpdate {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            let zipURL = try await runDownload(
                url: asset.downloadURL,
                destination: directory.appendingPathComponent(asset.name),
                progress: progress
            )
            var signatureFileURL: URL?
            if let signatureURL {
                signatureFileURL = try await runDownload(
                    url: signatureURL,
                    destination: zipURL.appendingPathExtension("sig"),
                    progress: { _ in }
                )
            }
            return DownloadedUpdate(zipURL: zipURL, signatureFileURL: signatureFileURL)
        } catch {
            try? manager.removeItem(at: directory)
            throw error
        }
    }

    private func runDownload(
        url: URL,
        destination: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let config = configuration.copy() as! URLSessionConfiguration
        let attempt = DownloadAttempt(destination: destination, progress: progress)
        let session = URLSession(configuration: config, delegate: attempt, delegateQueue: nil)
        attempt.session = session
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let task = session.downloadTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                attempt.setContinuation(continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }
}

private final class DownloadAttempt: NSObject, URLSessionDownloadDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    let destination: URL
    let progress: @Sendable (Double) -> Void
    var session: URLSession?

    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var finishedLocation: URL?
    private var completed = false
    private var redirectRejected = false

    init(destination: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    func setContinuation(_ continuation: CheckedContinuation<URL, Error>) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let value = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        progress(value)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if manager.fileExists(atPath: destination.path) {
                try manager.removeItem(at: destination)
            }
            try manager.moveItem(at: location, to: destination)
            lock.lock()
            finishedLocation = destination
            lock.unlock()
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let location = finishedLocation
        let rejected = redirectRejected
        lock.unlock()
        if let error {
            if rejected {
                finish(.failure(UpdateCheckError.invalidDownloadURL))
                return
            }
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                finish(.failure(CancellationError()))
            } else {
                finish(.failure(error))
            }
            return
        }
        guard let location else {
            finish(.failure(UpdateCheckError.invalidResponse))
            return
        }
        progress(1.0)
        finish(.success(location))
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if DownloadHostPolicy.isAllowed(request.url?.host) {
            completionHandler(request)
        } else {
            lock.lock()
            redirectRejected = true
            lock.unlock()
            completionHandler(nil)
            task.cancel()
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        lock.lock()
        if completed {
            lock.unlock()
            return
        }
        completed = true
        let continuation = self.continuation
        self.continuation = nil
        let session = self.session
        self.session = nil
        lock.unlock()
        continuation?.resume(with: result)
        session?.invalidateAndCancel()
    }
}
