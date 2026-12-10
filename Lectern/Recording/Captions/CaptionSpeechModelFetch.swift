//
//  CaptionSpeechModelFetch.swift
//  Lectern
//
//  Downloads one file of a speech model. A download that stops part way leaves
//  resume data beside the file, and the next attempt carries on from there.
//

import Foundation

nonisolated enum CaptionSpeechModelFetch {
    /// Holds the task so that cancelling can reach it, whenever it comes.
    private final class Download: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionDownloadTask?
        private var observation: NSKeyValueObservation?
        private var isCancelled = false

        func start(_ task: URLSessionDownloadTask, progress: @escaping @Sendable (Int64) -> Void) {
            lock.withLock {
                self.task = task
                observation = task.observe(\.countOfBytesReceived) { task, _ in
                    progress(task.countOfBytesReceived)
                }
                task.resume()
                if isCancelled {
                    task.cancel()
                }
            }
        }

        func cancel(savingResumeDataTo url: URL) {
            lock.withLock {
                isCancelled = true
                task?.cancel { data in
                    try? data?.write(to: url)
                }
            }
        }
    }

    /// - Parameter progress: The bytes of this file received so far.
    /// - Returns: The downloaded file, in `directory`.
    @concurrent
    static func fetch(
        _ remote: URL,
        named name: String,
        into directory: URL,
        session: URLSession,
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> URL {
        let target = directory.appendingPathComponent(name + ".download")
        let resumeURL = directory.appendingPathComponent(name + ".resume")
        let resumeData = try? Data(contentsOf: resumeURL)
        try? FileManager.default.removeItem(at: resumeURL)

        let download = Download()
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let finished: @Sendable (URL?, URLResponse?, Error?) -> Void = { location, response, error in
                        if let error {
                            let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
                            try? data?.write(to: resumeURL)
                            continuation.resume(throwing: error)
                            return
                        }
                        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
                        guard let location, (200...299).contains(status) else {
                            continuation.resume(throwing: URLError(.badServerResponse))
                            return
                        }
                        // The system deletes its copy when this returns.
                        continuation.resume(with: Result {
                            try? FileManager.default.removeItem(at: target)
                            try FileManager.default.moveItem(at: location, to: target)
                            return target
                        })
                    }
                    let task = resumeData.map { session.downloadTask(withResumeData: $0, completionHandler: finished) }
                        ?? session.downloadTask(with: remote, completionHandler: finished)
                    download.start(task, progress: progress)
                }
            } onCancel: {
                download.cancel(savingResumeDataTo: resumeURL)
            }
        } catch {
            try Task.checkCancellation()
            // The address a download resumes from can expire: start over once.
            if resumeData != nil, (error as? URLError)?.code == .badServerResponse {
                return try await fetch(remote, named: name, into: directory, session: session, progress: progress)
            }
            throw error
        }
    }
}
