//
//  ExportAudioFile.swift
//  Lectern
//
//  The uncompressed working files an export's sound passes through, read and
//  written a piece at a time so that a long take costs no memory.
//

import AVFoundation
import Foundation

nonisolated enum ExportAudioError: LocalizedError {
    case unreadable(String)
    case unwritable(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let reason): return "The sound could not be read: \(reason)"
        case .unwritable(let reason): return "The sound could not be written: \(reason)"
        }
    }
}

nonisolated enum ExportAudioFile {
    static let blockFrames = 24_000

    static func format(channels: Int) throws -> AVAudioFormat {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: ExportAudioPlan.sampleRate,
            channels: AVAudioChannelCount(channels),
            interleaved: false
        ) else {
            throw ExportAudioError.unwritable("no format for \(channels) channels")
        }
        return format
    }

    /// Writes a 48 kHz float file. It is complete once `body` has returned.
    static func write(
        to url: URL,
        channels: Int,
        _ body: (_ append: ([[Float]]) throws -> Void) throws -> Void
    ) throws {
        let format = try format(channels: channels)
        let file = try AVAudioFile(
            forWriting: url,
            // A file's samples are interleaved; the buffers here are not.
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ],
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        try body { samples in
            guard let frames = samples.first?.count, frames > 0 else { return }
            try file.write(from: buffer(of: samples, format: format))
        }
    }

    static func buffer(of samples: [[Float]], format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let frames = samples.first?.count ?? 0
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(frames, 1))),
              let data = buffer.floatChannelData
        else {
            throw ExportAudioError.unwritable("no buffer of \(frames) frames")
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0..<Int(format.channelCount) {
            let source = samples[min(channel, samples.count - 1)]
            source.withUnsafeBufferPointer { pointer in
                if let base = pointer.baseAddress {
                    data[channel].update(from: base, count: frames)
                }
            }
        }
        return buffer
    }

    static func samples(of buffer: AVAudioPCMBuffer) -> [[Float]] {
        guard let data = buffer.floatChannelData else { return [] }
        return (0..<Int(buffer.format.channelCount)).map {
            Array(UnsafeBufferPointer(start: data[$0], count: Int(buffer.frameLength)))
        }
    }

    /// Hands a file's sound to `body` in order. Compressed files are decoded.
    static func read(_ url: URL, _ body: ([[Float]]) throws -> Void) throws {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat,
            frameCapacity: AVAudioFrameCount(blockFrames)
        ) else {
            throw ExportAudioError.unreadable(url.lastPathComponent)
        }
        while file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            try body(samples(of: buffer))
        }
    }
}
