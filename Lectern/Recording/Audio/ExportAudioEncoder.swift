//
//  ExportAudioEncoder.swift
//  Lectern
//
//  Encodes a working file as AAC in an .m4a, at the rate, channels and bit rate
//  asked for. AVFoundation's M4A preset chooses its own.
//

import AVFoundation
import Foundation

nonisolated enum ExportAudioEncoder {
    static func encode(_ input: URL, to output: URL, settings: ExportAudioFormat) async throws {
        let asset = AVURLAsset(url: input)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw ExportAudioError.unreadable(input.lastPathComponent)
        }
        let reader = try AVAssetReader(asset: asset)
        let source = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(source)

        try? FileManager.default.removeItem(at: output)
        let writer = try AVAssetWriter(outputURL: output, fileType: .m4a)
        let sink = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: settings.sampleRate,
            AVNumberOfChannelsKey: settings.channels,
            AVEncoderBitRateKey: settings.bitRate,
            // Otherwise the rate drifts well under what was asked for.
            AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_Constant
        ])
        sink.expectsMediaDataInRealTime = false
        guard writer.canAdd(sink) else { throw ExportAudioError.unwritable("AAC is not accepted") }
        writer.add(sink)

        guard reader.startReading(), writer.startWriting() else {
            throw ExportAudioError.unwritable((reader.error ?? writer.error)?.localizedDescription ?? "did not start")
        }
        writer.startSession(atSourceTime: .zero)

        while let buffer = source.copyNextSampleBuffer() {
            try Task.checkCancellation()
            while !sink.isReadyForMoreMediaData, writer.status == .writing {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            guard sink.append(buffer) else {
                throw ExportAudioError.unwritable(writer.error?.localizedDescription ?? "a piece was refused")
            }
        }
        guard reader.status == .completed else {
            throw ExportAudioError.unreadable(reader.error?.localizedDescription ?? "reading stopped early")
        }

        sink.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw ExportAudioError.unwritable(writer.error?.localizedDescription ?? "did not finish")
        }
    }
}
