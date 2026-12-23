import Foundation

// The pitch tracker on made-up sound: tones and glides of a known pitch, noise
// that has none, and the cleaning of a track. Nothing here is a voice.

enum SyntheticVoice {
    static let rate = 16_000.0

    /// A voice-like sound: the harmonics of a pitch that may move, each
    /// quieter than the one below. `hertz` gives the pitch at a time in seconds.
    static func voice(
        seconds: Double,
        harmonics: ClosedRange<Int> = 1...8,
        amplitude: Double = 0.3,
        hertz: (Double) -> Double
    ) -> [Float] {
        let count = Int(seconds * rate)
        var phase = 0.0
        var samples = [Float](repeating: 0, count: count)
        for index in 0..<count {
            phase += hertz(Double(index) / rate) / rate
            var value = 0.0
            for harmonic in harmonics {
                value += sin(2 * Double.pi * Double(harmonic) * phase) / Double(harmonic)
            }
            samples[index] = Float(amplitude * value)
        }
        return samples
    }

    static func tone(_ frequency: Double, seconds: Double, harmonics: ClosedRange<Int> = 1...8, amplitude: Double = 0.3) -> [Float] {
        voice(seconds: seconds, harmonics: harmonics, amplitude: amplitude) { _ in frequency }
    }

    /// Steady noise from a fixed sequence, so a run is always the same.
    static func noise(seconds: Double, amplitude: Double = 0.2) -> [Float] {
        var state: UInt32 = 12345
        return (0..<Int(seconds * rate)).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(amplitude) * (Float(state >> 8) / Float(1 << 24) * 2 - 1)
        }
    }

    static func quiet(seconds: Double) -> [Float] {
        noise(seconds: seconds, amplitude: 0.0005)
    }

    /// The tracks of some sound, fed in pieces of the given size.
    static func tracks(of samples: [Float], pieces: Int = 4_000) -> ProsodyTracks {
        var builder = ProsodyBuilder()
        var start = 0
        while start < samples.count {
            builder.append(Array(samples[start..<min(samples.count, start + pieces)]))
            start += pieces
        }
        return builder.finish(sourceByteCount: 1, sourceModified: Date(timeIntervalSince1970: 0), audioStart: 0)
    }

    static func semitones(_ a: Double, over b: Double) -> Double {
        12 * log2(a / b)
    }
}

func testPitchTrackerFindsSteadyTones() throws {
    for frequency in [80.0, 120, 200, 300, 400] {
        let tracks = SyntheticVoice.tracks(of: SyntheticVoice.tone(frequency, seconds: 0.8))
        let error = SyntheticVoice.semitones(tracks.medianHertz, over: frequency)
        try expect(abs(error) < 0.2, "\(frequency) Hz is found to within 0.2 semitone: median \(tracks.medianHertz)")
        let voiced = tracks.pitch.filter { $0 != ProsodyTracks.unvoiced }
        try expect(voiced.count >= 60, "Most of the frames have a pitch at \(frequency) Hz: \(voiced.count) of \(tracks.frameCount)")
        try expect(voiced.allSatisfy { abs(Int($0)) <= 3 }, "A steady tone stays within 0.3 semitone of its own median at \(frequency) Hz")
    }

    // The lowest and highest of a voice.
    for frequency in [70.0, 380] {
        let tracks = SyntheticVoice.tracks(of: SyntheticVoice.tone(frequency, seconds: 0.8))
        try expect(abs(SyntheticVoice.semitones(tracks.medianHertz, over: frequency)) < 0.3, "\(frequency) Hz tracks: \(tracks.medianHertz)")
    }

    // A pitch whose first harmonic is missing is still the pitch.
    let hollow = SyntheticVoice.tracks(of: SyntheticVoice.tone(150, seconds: 0.8, harmonics: 2...6))
    try expect(abs(SyntheticVoice.semitones(hollow.medianHertz, over: 150)) < 0.3, "A missing first harmonic is found: \(hollow.medianHertz)")
}

func testPitchTrackerIsTheSameInAnyPieces() throws {
    let samples = SyntheticVoice.tone(130, seconds: 0.6) + SyntheticVoice.quiet(seconds: 0.2) + SyntheticVoice.tone(170, seconds: 0.4)
    let whole = SyntheticVoice.tracks(of: samples, pieces: samples.count)
    let small = SyntheticVoice.tracks(of: samples, pieces: 777)
    try expect(whole == small, "The tracks do not depend on how the sound arrived")
    try expect(whole.frameCount == samples.count / PitchTracker.hop, "One frame for each 10 ms: \(whole.frameCount)")
}

func testPitchTrackerFollowsGlides() throws {
    func change(from start: Double, to end: Double) -> Double {
        // Steady, then a glide over 0.4 s, then steady again.
        let samples = SyntheticVoice.voice(seconds: 1.1) { time in
            if time < 0.3 { return start }
            if time > 0.7 { return end }
            return start + (end - start) * (time - 0.3) / 0.4
        }
        let tracks = SyntheticVoice.tracks(of: samples)
        let before = tracks.semitones(at: 25) ?? .nan
        let after = tracks.semitones(at: 80) ?? .nan
        return after - before
    }
    let truth = 12 * log2(180.0 / 120)
    try expect(abs(change(from: 120, to: 180) - truth) < 1, "A rise of \(truth) semitones is followed: \(change(from: 120, to: 180))")
    try expect(abs(change(from: 180, to: 120) + truth) < 1, "A fall is followed: \(change(from: 180, to: 120))")
    try expect(abs(change(from: 150, to: 150)) < 0.3, "A level stretch is level: \(change(from: 150, to: 150))")
}

func testPitchTrackerHasNoPitchInNoise() throws {
    let tracks = SyntheticVoice.tracks(of: SyntheticVoice.noise(seconds: 1.0))
    let voiced = tracks.pitch.filter { $0 != ProsodyTracks.unvoiced }
    try expect(voiced.isEmpty, "Noise has no pitch: \(voiced.count) frames found")
    try expect(tracks.medianHertz == 0, "And so no median")

    let silent = SyntheticVoice.tracks(of: [Float](repeating: 0, count: 16_000))
    try expect(silent.pitch.allSatisfy { $0 == ProsodyTracks.unvoiced }, "Silence has none either")
    try expect(silent.level.allSatisfy { $0 == -1000 }, "And it is the quietest level")

    // A voice with a room round it: the quiet frames are not pitch.
    let spoken = SyntheticVoice.quiet(seconds: 0.5) + SyntheticVoice.tone(140, seconds: 0.6) + SyntheticVoice.quiet(seconds: 0.5)
    let both = SyntheticVoice.tracks(of: spoken)
    try expect(both.pitch[10] == ProsodyTracks.unvoiced && both.pitch[150] == ProsodyTracks.unvoiced, "The room has no pitch")
    try expect(both.pitch[80] != ProsodyTracks.unvoiced, "The voice does")
}

func testPitchTrackerLevelIsInDecibels() throws {
    // A tone of known strength: the mean square of a sine of amplitude a is a squared over two.
    let samples = (0..<16_000).map { Float(0.1 * sin(2 * Double.pi * 200 * Double($0) / 16_000)) }
    let tracks = SyntheticVoice.tracks(of: samples)
    let expected = 10 * log10(0.1 * 0.1 / 2)
    try expect(abs((tracks.decibels(at: 50) ?? 0) - expected) < 0.2, "-23 dB: \(tracks.decibels(at: 50) ?? 0) and \(expected)")
    let doubled = SyntheticVoice.tracks(of: samples.map { $0 * 2 })
    try expect(abs((doubled.decibels(at: 50) ?? 0) - expected - 6.02) < 0.2, "Twice the amplitude is 6 dB more")
}

func testPitchTrackerCleansTheTrack() throws {
    // One odd frame in a steady voice is taken out.
    var steady = [Double?](repeating: 0, count: 30)
    steady[15] = 12
    let one = ProsodyPitch.clean(steady)
    try expect(one[15] == 0, "A single octave jump is smoothed away: \(String(describing: one[15]))")

    // A jump that does not last is dropped; one that holds stays.
    var short = [Double?](repeating: 0, count: 30)
    for index in 14..<17 { short[index] = 9 }
    let brief = ProsodyPitch.clean(short)
    try expect(brief[15] == nil, "A jump of three frames does not hold: \(String(describing: brief[15]))")
    try expect(brief[5] == 0 && brief[25] == 0, "The steady parts stay")
    var held = [Double?](repeating: 0, count: 12)
    held += [Double?](repeating: 9, count: 12)
    let kept = ProsodyPitch.clean(held)
    try expect(kept[5] == 0 && kept[20] == 9, "A jump that holds is a new pitch: \(kept)")

    // A stretch under 50 ms is not a voice; a gap is not filled in.
    var blips: [Double?] = [nil, nil, 1, 1, 1, nil, nil, 2, 2, 2, 2, 2, 2, nil]
    blips = ProsodyPitch.clean(blips)
    try expect(blips[2] == nil && blips[3] == nil, "Three frames are not enough")
    try expect(blips[9] == 2 && blips[5] == nil, "Six are, and the gap stays a gap")
}

func testPitchTrackerOctaveJumpsAreNarrowedAway() throws {
    // A frame whose first candidates are an octave low and high is put right by the narrowed range.
    let own = PitchCandidate(lag: 100, dip: 0.1)
    var frames = [[PitchCandidate]](repeating: [own], count: 60)
    frames[30] = [PitchCandidate(lag: 50, dip: 0.12), own]
    frames[31] = [PitchCandidate(lag: 200, dip: 0.05)]
    let decibels = [Double](repeating: -20, count: 60)
    let track = ProsodyPitch.track(candidates: frames, decibels: decibels)
    try expect(abs(track.medianHertz - 160) < 0.5, "The voice is 160 Hz: \(track.medianHertz)")
    try expect(track.semitones[30] == 0, "An octave up at one frame is the voice's own lag: \(String(describing: track.semitones[30]))")
    try expect(track.semitones[31] == nil || abs(track.semitones[31] ?? 0) < 0.01, "An octave down does not become the pitch")
}
