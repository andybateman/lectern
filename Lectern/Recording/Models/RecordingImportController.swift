//
//  RecordingImportController.swift
//  Lectern
//
//  Runs the import of videos into a page's takes, one file at a time, and
//  tells the sidebar how far it has got.
//

import Combine
import Foundation

@MainActor
final class RecordingImportController: ObservableObject {
    /// The page the videos are imported for.
    struct Target: Sendable {
        let projectURL: URL
        let sessionName: String
        let pageTitle: String
        /// The page's script, with any fill-ins in place, or empty.
        let scriptText: String
    }

    struct Activity: Equatable {
        let fileName: String
        /// 1 for the first file of the batch.
        let position: Int
        let count: Int
        let fraction: Double
    }

    @Published private(set) var activity: Activity?
    /// What went wrong, for an alert. Cleared by whoever shows it.
    @Published var problem: String?

    private var task: Task<Void, Never>?

    var isImporting: Bool {
        task != nil
    }

    /// Imports each file as a take of the page. `onChange` is called after each
    /// take is added, so the list can be read again.
    func start(_ urls: [URL], into target: Target, onChange: @escaping () -> Void) {
        guard task == nil, !urls.isEmpty else { return }

        task = Task { [weak self] in
            var failures: [String] = []
            for (index, url) in urls.enumerated() {
                if Task.isCancelled { break }
                let fileName = url.lastPathComponent
                self?.activity = Activity(fileName: fileName, position: index + 1, count: urls.count, fraction: 0)

                do {
                    _ = try await RecordingVideoImporter.importTake(
                        from: url,
                        inProject: target.projectURL,
                        sessionName: target.sessionName,
                        pageTitle: target.pageTitle,
                        scriptText: target.scriptText,
                        progress: { fraction in
                            Task { @MainActor in self?.report(fraction, for: fileName) }
                        }
                    )
                    onChange()
                } catch RecordingImportError.cancelled {
                    break
                } catch is CancellationError {
                    break
                } catch {
                    failures.append("\(fileName): \(error.localizedDescription)")
                }
            }

            self?.activity = nil
            self?.task = nil
            if !failures.isEmpty {
                self?.problem = failures.joined(separator: "\n")
            }
        }
    }

    /// Stops after the file in hand is cleaned up. Takes already added stay.
    func cancel() {
        task?.cancel()
    }

    private func report(_ fraction: Double, for fileName: String) {
        guard let current = activity, current.fileName == fileName else { return }
        activity = Activity(
            fileName: current.fileName,
            position: current.position,
            count: current.count,
            fraction: max(current.fraction, fraction)
        )
    }
}
