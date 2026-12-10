//
//  RecordingWaveform.swift
//  Lectern
//
//  How loud a take is from moment to moment, small enough to keep beside it.
//

import Foundation

nonisolated enum RecordingWaveform {
    static let valuesPerSecond = 50.0

    /// Builds the values from sound handed over in pieces of any size. Each is
    /// the loudest sample of 20 ms, as its square root from 0 to 255 so that
    /// quiet speech still shows.
    struct Builder {
        private let samplesPerValue: Int
        private var peak: Float = 0
        private var count = 0
        private(set) var values = Data()

        init(sampleRate: Int) {
            samplesPerValue = max(1, Int(Double(sampleRate) / RecordingWaveform.valuesPerSecond))
        }

        mutating func append(_ samples: [Float]) {
            for sample in samples {
                peak = max(peak, abs(sample))
                count += 1
                if count == samplesPerValue {
                    finishValue()
                }
            }
        }

        mutating func finish() -> Data {
            if count > 0 {
                finishValue()
            }
            return values
        }

        private mutating func finishValue() {
            values.append(UInt8((min(max(peak, 0), 1).squareRoot() * 255).rounded()))
            peak = 0
            count = 0
        }
    }

    /// The loudest value between two times of the sound, or 0 outside it.
    static func level(in values: Data, from start: Double, to end: Double) -> UInt8 {
        let first = max(0, Int(start * valuesPerSecond))
        let last = min(values.count, max(first + 1, Int((end * valuesPerSecond).rounded(.up))))
        guard first < last, end > 0 else { return 0 }
        var loudest: UInt8 = 0
        for index in first..<last {
            loudest = max(loudest, values[values.startIndex + index])
        }
        return loudest
    }
}
