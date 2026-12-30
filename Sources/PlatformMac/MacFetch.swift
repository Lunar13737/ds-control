// What a newer version needs of macOS (UpdateFlow, DSAudio): loading a file, and the signature's arithmetic.
import CryptoKit
import Foundation

public enum MacFetch {
    /// Loads `address` into `file` and waits for it. It goes by the system's proxy, keeps no cookies and says nothing about this computer.
    /// `progress`: so far, of how much (0: not known); false stops it.
    public static func file(_ address: URL, to file: URL, progress: @escaping (Int64, Int64) -> Bool) -> Bool {
        guard address.scheme == "https" else { return false }
        let load = Load(file, progress), configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.httpAdditionalHeaders = ["User-Agent": "DS-Control"]
        let session = URLSession(configuration: configuration, delegate: load, delegateQueue: nil)
        session.downloadTask(with: address).resume()
        load.done.wait()
        session.finishTasksAndInvalidate()
        return load.kept
    }
    /// ECDSA on P-256 over the SHA-256 of `data`; `signature` is r and s, `key` x and y.
    public static func signed(_ data: Data, _ signature: Data, by key: Data) -> Bool {
        guard let key = try? P256.Signing.PublicKey(rawRepresentation: key), let signature = try? P256.Signing.ECDSASignature(rawRepresentation: signature) else { return false }
        return key.isValidSignature(signature, for: data)
    }

    private final class Load: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let file: URL, progress: (Int64, Int64) -> Bool, done = DispatchSemaphore(value: 0)
        var kept = false
        init(_ file: URL, _ progress: @escaping (Int64, Int64) -> Bool) { self.file = file; self.progress = progress }
        /// Never on to an address without encryption.
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url?.scheme == "https" ? request : nil)
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData written: Int64, totalBytesWritten done: Int64, totalBytesExpectedToWrite all: Int64) {
            if !progress(done, max(0, all)) { downloadTask.cancel() }
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo temporary: URL) {
            guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { return }
            try? FileManager.default.removeItem(at: file)
            kept = (try? FileManager.default.moveItem(at: temporary, to: file)) != nil
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { done.signal() }
    }
}
