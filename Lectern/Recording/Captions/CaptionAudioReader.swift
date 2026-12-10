//
//  CaptionAudioReader.swift
//  Lectern
//
//  Reads the sound of a video as the 16 kHz mono samples the speech models and
//  the voice detector take.
//

import AVFoundation
import Foundation

nonisolated enum CaptionAudioReaderError: LocalizedError {
    case audioUnreadable(String)

    var errorDescription: String? {
        switch self {
        case .audioUnreadable(let reason):
            return "The audio could not be read: \(reason)"
        }
    }
}

nonisolated struct CaptionAudioReader {
    static let sampleRate = 16_000

    /// Length of the video, in seconds.
    let duration: Double
    private let asset: AVURLAsset
    private let audioTracks: [AVAssetTrack]

    /// Returns nil if the video has no audio track.
    static func open(_ videoURL: URL) async throws -> CaptionAudioReader? {
        let asset = AVURLAsset(url: videoURL)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else { return nil }
        let duration = try await asset.load(.duration).seconds
        return CaptionAudioReader(duration: duration, asset: asset, audioTracks: audioTracks)
    }

    /// Hands all of the audio to `body`, in order and in pieces. Returns where
    /// the audio begins on the video's timeline.
    @discardableResult
    func read(progress: RecordingExportPassProgress? = nil, _ body: ([Float]) -> Void) throws -> Double {
        let reader = try AVAssetReader(asset: asset)
        // Decode only: the sample rate and channels are left as they are and
        // converted below (see CaptionAudioResampler for why).
        let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw CaptionAudioReaderError.audioUnreadable("unsupported audio track")
        }
        reader.add(output)

        guard reader.startReading() else {
            throw CaptionAudioReaderError.audioUnreadable(reader.error?.localizedDescription ?? "reader failed to start")
        }

        var resampler: CaptionAudioResampler?
        var audioStart: Double?

        while let sampleBuffer = output.copyNextSampleBuffer() {
            // A long take is a lot of sound: stop as soon as nobody wants it.
            try Task.checkCancellation()

            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer),
                  let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
                  let format = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription)?.pointee
            else { continue }

            if audioStart == nil {
                let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                audioStart = time.isNumeric ? max(0, time.seconds) : 0
            }

            let byteCount = CMBlockBufferGetDataLength(blockBuffer)
            var samples = [Float](repeating: 0, count: byteCount / MemoryLayout<Float>.size)
            guard !samples.isEmpty else { continue }
            let status = samples.withUnsafeMutableBytes { bytes -> OSStatus in
                guard let baseAddress = bytes.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(
                    blockBuffer,
                    atOffset: 0,
                    dataLength: bytes.count,
                    destination: baseAddress
                )
            }
            guard status == kCMBlockBufferNoErr else { continue }

            // Mix the channels down to one, then bring it to the models' rate.
            let channelCount = max(1, Int(format.mChannelsPerFrame))
            var mono = [Float](repeating: 0, count: samples.count / channelCount)
            for frame in mono.indices {
                var sum: Float = 0
                for channel in 0..<channelCount {
                    sum += samples[frame * channelCount + channel]
                }
                mono[frame] = sum / Float(channelCount)
            }

            if resampler == nil {
                resampler = CaptionAudioResampler(inputRate: format.mSampleRate, outputRate: Double(Self.sampleRate))
            }
            if let converted = resampler?.process(mono) {
                body(converted)
            }
            let heard = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            if duration > 0 {
                progress?(heard / duration)
            }
        }

        guard reader.status == .completed else {
            throw CaptionAudioReaderError.audioUnreadable(reader.error?.localizedDescription ?? "reading stopped early")
        }

        if let remainder = resampler?.finish() {
            body(remainder)
        }
        return audioStart ?? 0
    }
}
