//
//  CaptionSpeechModelDownloader.swift
//  Lectern
//
//  Gets the English speech model onto the Mac when asked in Settings, and keeps
//  track of whether it is there. An export never starts a download: until the
//  model is installed, captions use the built-in one.
//

import Combine
import Foundation

@MainActor
final class CaptionSpeechModelDownloader: ObservableObject {
    static let shared = CaptionSpeechModelDownloader()

    /// Asked for before a download starts, which is about twice the model.
    private static let requiredSpace = CaptionParakeetModel.byteCount * 2

    enum State: Equatable {
        case checking
        case notInstalled
        case downloading(Double)
        case installing
        case installed
        case damaged(String)
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .downloading, .installing: return true
            default: return false
            }
        }
    }

    @Published private(set) var state: State
    /// A download or a copy, which carries on if Settings is closed.
    private var work: Task<Void, Never>?
    private var check: Task<Void, Never>?

    private init() {
        state = CaptionParakeetModel.installedDirectory() == nil ? .notInstalled : .installed
    }

    /// Reads the installed files, so that Settings does not call a damaged
    /// model installed.
    func refresh() {
        guard work == nil else { return }
        check?.cancel()

        guard let directory = CaptionParakeetModel.installedDirectory() else {
            // Keep saying why the last attempt did not work.
            if case .failed = state { return }
            state = .notInstalled
            return
        }

        state = .checking
        check = Task {
            do {
                try await Self.verify(directory)
                if !Task.isCancelled { state = .installed }
            } catch {
                if !Task.isCancelled { state = .damaged(error.localizedDescription) }
            }
        }
    }

    func download() {
        let session = URLSession(configuration: .ephemeral)
        let total = Double(CaptionParakeetModel.byteCount)

        start(.downloading(0)) {
            defer { session.finishTasksAndInvalidate() }
            let directory = CaptionParakeetModel.installDirectory
            try await CaptionSpeechModelStore.install(
                CaptionParakeetModel.files,
                at: directory,
                requiredSpace: Self.requiredSpace
            ) { file, partial in
                // The smaller files come first and are already in hand.
                let before = CaptionParakeetModel.files
                    .filter { $0.byteCount < file.byteCount }
                    .reduce(0) { $0 + $1.byteCount }
                return try await CaptionSpeechModelFetch.fetch(
                    CaptionParakeetModel.downloadBase.appendingPathComponent(file.name),
                    named: file.name,
                    into: partial,
                    session: session
                ) { received in
                    Task { @MainActor in
                        CaptionSpeechModelDownloader.shared.report(Double(before + Int(received)) / total)
                    }
                }
            }
        }
    }

    func importFolder(_ folder: URL) {
        start(.installing) {
            try await CaptionSpeechModelStore.importFolder(
                folder,
                files: CaptionParakeetModel.files,
                to: CaptionParakeetModel.installDirectory
            )
        }
    }

    /// What has been downloaded is kept, to carry on from next time.
    func cancel() {
        work?.cancel()
    }

    func remove() {
        guard work == nil else { return }
        check?.cancel()
        do {
            try CaptionSpeechModelStore.remove(at: CaptionParakeetModel.installDirectory)
            state = .notInstalled
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func report(_ fraction: Double) {
        // A report can arrive after the download has ended.
        guard case .downloading(let previous) = state, fraction > previous else { return }
        state = .downloading(min(1, fraction))
    }

    private func start(_ first: State, _ body: @escaping @Sendable () async throws -> Void) {
        guard work == nil else { return }
        check?.cancel()
        state = first

        work = Task {
            do {
                try await body()
                state = .installed
            } catch is CancellationError {
                state = .notInstalled
            } catch let error as URLError {
                state = .failed("Download stopped: \(error.localizedDescription)")
            } catch {
                state = .failed(error.localizedDescription)
            }
            work = nil
            // Cancelling a new copy leaves one installed before in place.
            if case .notInstalled = state {
                refresh()
            }
        }
    }

    @concurrent
    private nonisolated static func verify(_ directory: URL) async throws {
        try CaptionSpeechModelStore.verify(CaptionParakeetModel.files, in: directory)
    }
}
