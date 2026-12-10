//
//  CaptionParakeetModel.swift
//  Lectern
//
//  The files of the English speech model, where they come from and where they
//  are looked for. The model is too large to ship with the app, so it is placed
//  on the Mac apart from it: NVIDIA Parakeet TDT 0.6B v2 (CC BY 4.0), in the
//  int8 export of the sherpa-onnx project.
//

import Foundation

nonisolated struct CaptionSpeechModelFile: Equatable, Sendable {
    var name: String
    var byteCount: Int
    var sha256: String
}

nonisolated enum CaptionParakeetModel {
    static let id = CaptionSpeechEngineID.parakeetV2.rawValue
    static let displayName = "Parakeet TDT 0.6B v2 (English)"
    static let credit = "NVIDIA Parakeet TDT 0.6B v2, CC BY 4.0. ONNX export by the sherpa-onnx project."

    /// The commit the files are downloaded from, so that they cannot change
    /// under the app.
    static let revision = "84b478d541cdbf0c296a7ab5f1e20a6f8f998114"
    static let downloadBase = URL(
        string: "https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8/resolve/\(revision)"
    )!

    /// The speech library does not survive a damaged file, so a model is only
    /// loaded once every file matches its hash.
    static let files = [
        CaptionSpeechModelFile(
            name: "encoder.int8.onnx",
            byteCount: 652_282_309,
            sha256: "92a10bd9c23936ea0566c29f963bc57c2a5df4261b6a8921c39abea66557ca8b"
        ),
        CaptionSpeechModelFile(
            name: "decoder.int8.onnx",
            byteCount: 7_257_753,
            sha256: "4d097bae3bac5c96018d5293ba39f1b657296102b142affda40378f38b020f41"
        ),
        CaptionSpeechModelFile(
            name: "joiner.int8.onnx",
            byteCount: 1_739_080,
            sha256: "77a29f3e5ac7d37074e0af465391b80f314015d5b97f0f90c6c7767f1d56f428"
        ),
        CaptionSpeechModelFile(
            name: "tokens.txt",
            byteCount: 9_384,
            sha256: "ec182b70dd42113aff6c5372c75cac58c952443eb22322f57bbd7f53977d497d"
        )
    ]

    static var byteCount: Int {
        files.reduce(0) { $0 + $1.byteCount }
    }

    /// `~/Library/Application Support/Lectern/SpeechModels/<id>`, where a
    /// download or a chosen folder is installed.
    static var installDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Lectern/SpeechModels", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
    }

    /// The installed folder, then a copy inside the app.
    static var searchDirectories: [URL] {
        let bundled = Bundle.main.resourceURL?
            .appendingPathComponent("SherpaOnnxModels", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
        return [installDirectory, bundled].compactMap { $0 }
    }

    /// The first folder that holds all of the files at their full sizes. This
    /// is quick enough for the interface; the contents are checked against
    /// their hashes before the model is loaded.
    static func installedDirectory(
        in directories: [URL] = searchDirectories,
        files: [CaptionSpeechModelFile] = files
    ) -> URL? {
        directories.first { CaptionSpeechModelStore.isComplete(files, in: $0) }
    }
}
