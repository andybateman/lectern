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

    /// One of the working files to be put together: where it starts in the
    /// whole, in frames, and how much louder or quieter it goes in.
    struct Part {
        var url: URL
        var startFrame: Int
        var factor: Float
    }

    /// Adds the files together into one of `frames`, each from its own start,
    /// a block at a time. Where they do not meet there is silence.
    static func sum(_ parts: [Part], channels: Int, frames: Int, to url: URL) throws {
        let files = try parts.map { part -> (file: AVAudioFile, part: Part) in
            try (AVAudioFile(forReading: part.url, commonFormat: .pcmFormatFloat32, interleaved: false), part)
        }
        let blockFormat = try format(channels: channels)
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: blockFormat,
            frameCapacity: AVAudioFrameCount(blockFrames)
        ) else {
            throw ExportAudioError.unreadable("no buffer to put the sound together")
        }
        try write(to: url, channels: channels) { append in
            var position = 0
            while position < frames {
                try Task.checkCancellation()
                let count = min(blockFrames, frames - position)
                var block = [[Float]](repeating: [Float](repeating: 0, count: count), count: channels)
                for (file, part) in files {
                    let lower = max(position, part.startFrame)
                    let upper = min(position + count, part.startFrame + Int(file.length))
                    guard upper > lower else { continue }
                    let wanted = AVAudioFramePosition(lower - part.startFrame)
                    if file.framePosition != wanted { file.framePosition = wanted }
                    // A read may hand back less than it was asked for.
                    var done = 0
                    while done < upper - lower {
                        try file.read(into: buffer, frameCount: AVAudioFrameCount(upper - lower - done))
                        let have = Int(buffer.frameLength)
                        guard have > 0, let data = buffer.floatChannelData else { break }
                        let offset = lower - position + done
                        for channel in 0..<channels {
                            let source = data[min(channel, Int(buffer.format.channelCount) - 1)]
                            for frame in 0..<have {
                                block[channel][offset + frame] += source[frame] * part.factor
                            }
                        }
                        done += have
                    }
                }
                try append(block)
                position += count
            }
        }
    }

    /// Adds the next frames of a file to `samples`, as many as it has of them.
    static func add(from file: AVAudioFile, to samples: inout [[Float]]) throws {
        let wanted = samples.first?.count ?? 0
        guard wanted > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(wanted))
        else { return }
        var done = 0
        while done < wanted, file.framePosition < file.length {
            try file.read(into: buffer, frameCount: AVAudioFrameCount(wanted - done))
            let have = Int(buffer.frameLength)
            guard have > 0, let data = buffer.floatChannelData else { break }
            for channel in samples.indices {
                let source = data[min(channel, Int(buffer.format.channelCount) - 1)]
                for frame in 0..<have { samples[channel][done + frame] += source[frame] }
            }
            done += have
        }
    }
}
