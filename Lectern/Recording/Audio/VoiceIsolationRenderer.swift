//
//  VoiceIsolationRenderer.swift
//  Lectern
//
//  Softens hum and hiss: a high pass, then Apple's voice isolation mixed with
//  the original. The audio unit holds the sound back without saying by how
//  much, so the delay is measured with a click and taken off again.
//

import AudioToolbox
import AVFoundation
import Foundation

nonisolated enum VoiceIsolationRenderer {
    static let highPassFrequency = 80.0
    private static let maximumFrames: AVAudioFrameCount = 4_096
    /// Longer than any delay seen, which is under a tenth of a second.
    private static let longestDelay = 19_200

    private static var component: AudioComponentDescription {
        AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_AUSoundIsolation,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
    }

    static var isAvailable: Bool {
        var description = component
        return AudioComponentFindNext(nil, &description) != nil
    }

    /// - Parameters:
    ///   - amount: How much of the isolated voice in the mix, from 0 to 1.
    ///   - workDirectory: Where its own working files may go.
    static func render(_ input: URL, to output: URL, amount: Double, workDirectory: URL) throws {
        guard isAvailable else { throw ExportAudioError.unreadable("voice isolation is not on this Mac") }
        let delay = try delay(workDirectory: workDirectory)

        // The unit is given two channels whatever the take has.
        let channels = try AVAudioFile(forReading: input).processingFormat.channelCount
        let filtered = workDirectory.appendingPathComponent("highpass.caf")
        var filters = Array(
            repeating: AudioBiquad.highPass(frequency: highPassFrequency, sampleRate: ExportAudioPlan.sampleRate),
            count: Int(channels)
        )
        var frames = 0
        try ExportAudioFile.write(to: filtered, channels: 2) { append in
            try ExportAudioFile.read(input) { samples in
                let passed = samples.indices.map { channel in
                    samples[channel].map { Float(filters[channel].process(Double($0))) }
                }
                frames += passed[0].count
                try append([passed[0], passed[passed.count - 1]])
            }
        }

        var skip = delay
        var remaining = frames
        try ExportAudioFile.write(to: output, channels: Int(channels)) { append in
            try run(filtered, amount: amount, frames: frames + delay) { rendered in
                let from = min(skip, rendered[0].count)
                skip -= from
                let count = min(rendered[0].count - from, remaining)
                guard count > 0 else { return }
                remaining -= count
                try append(rendered.prefix(Int(channels)).map { Array($0[from..<(from + count)]) })
            }
        }
    }

    /// How many frames the unit holds the sound back by.
    static func delay(workDirectory: URL) throws -> Int {
        let click = 12_000
        var samples = [Float](repeating: 0, count: Int(ExportAudioPlan.sampleRate))
        samples[click] = 0.9
        let url = workDirectory.appendingPathComponent("click.caf")
        try ExportAudioFile.write(to: url, channels: 2) { append in
            try append([samples, samples])
        }

        var heard: [Float] = []
        // Nothing but the original in the mix, so the click comes back whole.
        try run(url, amount: 0, frames: samples.count + longestDelay) { heard += $0[0] }
        guard let peak = heard.indices.max(by: { abs(heard[$0]) < abs(heard[$1]) }),
              abs(heard[peak]) > 0.45,
              peak >= click, peak - click <= longestDelay
        else {
            throw ExportAudioError.unreadable("the delay of voice isolation could not be measured")
        }
        return peak - click
    }

    /// Plays a stereo file through the unit as fast as it will go.
    private static func run(
        _ input: URL,
        amount: Double,
        frames: Int,
        _ body: ([[Float]]) throws -> Void
    ) throws {
        let file = try AVAudioFile(forReading: input, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let effect = AVAudioUnitEffect(audioComponentDescription: component)

        engine.attach(player)
        engine.attach(effect)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: maximumFrames)
        engine.connect(player, to: effect, format: format)
        engine.connect(effect, to: engine.mainMixerNode, format: format)

        let status = AudioUnitSetParameter(
            effect.audioUnit,
            kAUSoundIsolationParam_WetDryMixPercent,
            kAudioUnitScope_Global,
            0,
            AudioUnitParameterValue(min(max(amount, 0), 1) * 100),
            0
        )
        guard status == noErr else { throw ExportAudioError.unreadable("voice isolation refused its setting") }

        try engine.start()
        defer { engine.stop() }
        player.scheduleFile(file, at: nil)
        player.play()

        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: maximumFrames) else {
            throw ExportAudioError.unwritable("no render buffer")
        }
        var done = 0
        var stalls = 0
        while done < frames {
            try Task.checkCancellation()
            let wanted = min(maximumFrames, AVAudioFrameCount(frames - done))
            switch try engine.renderOffline(wanted, to: buffer) {
            case .success, .insufficientDataFromInputNode:
                guard buffer.frameLength > 0 else { throw ExportAudioError.unreadable("voice isolation gave nothing") }
                done += Int(buffer.frameLength)
                stalls = 0
                try body(ExportAudioFile.samples(of: buffer))
            case .cannotDoInCurrentContext:
                stalls += 1
                guard stalls < 100 else { throw ExportAudioError.unreadable("voice isolation stalled") }
            case .error:
                throw ExportAudioError.unreadable("voice isolation failed")
            @unknown default:
                throw ExportAudioError.unreadable("voice isolation failed")
            }
        }
    }
}
