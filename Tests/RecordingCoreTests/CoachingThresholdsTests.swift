import Foundation

func testCoachingThresholdDefaults() throws {
    let defaults = CoachingThresholds()
    try expect(defaults.paceTargetLow == 170 && defaults.paceTargetHigh == 190, "The calm band is 170 to 190")
    try expect(defaults.paceTooFast == 200 && defaults.paceTooSlow == 130, "Fast above 200, slow below 130")
    try expect(defaults.pauseCountsFrom == 0.25, "A pause counts from a quarter of a second")
    try expect(defaults.clamped() == defaults, "The defaults are inside their own ranges and in order")

    let decoded = try JSONDecoder().decode(CoachingThresholds.self, from: Data("{}".utf8))
    try expect(decoded == defaults, "Nothing recorded means the defaults")
}

func testCoachingThresholdsAreClamped() throws {
    var wild = CoachingThresholds()
    wild.paceTargetLow = 5
    wild.paceTargetHigh = 5000
    wild.paceTooFast = 20
    wild.paceTooSlow = 900
    wild.sentenceOverOwnPace = 0.1
    wild.shortestJudgedSentence = 0
    wild.pauseCountsFrom = -1
    wild.hesitationFrom = 0.8
    wild.sentenceEndPauseShare = 3
    wild.fillersPerMinute = -4
    wild.skippedBelow = 0.9
    wild.changedBelow = 0.1
    wild.shortestRun = .nan
    let fixed = wild.clamped()

    try expect(CoachingThresholds.paceTargetRange.contains(fixed.paceTargetLow), "A low target is pulled into range")
    try expect(CoachingThresholds.paceTargetRange.contains(fixed.paceTargetHigh), "A high target is pulled into range")
    try expect(fixed.paceTooSlow <= fixed.paceTargetLow, "Slow stays under the calm band: \(fixed)")
    try expect(fixed.paceTargetLow <= fixed.paceTargetHigh, "The band is low to high")
    try expect(fixed.paceTooFast >= fixed.paceTargetHigh, "Fast stays over the calm band: \(fixed)")
    try expect(fixed.sentenceOverOwnPace == 1.0, "A factor under 1 is pulled up to 1")
    try expect(fixed.shortestJudgedSentence == 3, "A sentence length is pulled into range")
    try expect(fixed.pauseCountsFrom == 0.15, "A negative pause is pulled up")
    try expect(fixed.hesitationFrom >= fixed.pauseCountsFrom, "A hesitation is never shorter than a pause")
    try expect(fixed.sentenceEndPauseShare == 1.0, "A share over 1 is pulled down")
    try expect(fixed.fillersPerMinute == 0, "A negative rate is pulled up to 0")
    try expect(fixed.skippedBelow <= fixed.changedBelow, "Skipped sits below changed: \(fixed)")
    try expect(fixed.shortestRun == CoachingThresholds().shortestRun, "A number that is not a number takes the default")
    try expect(fixed.clamped() == fixed, "Clamping twice changes nothing")
}

func testCoachingThresholdsReadWhatIsStored() throws {
    // A file written before a key existed, with one value out of range and
    // one of the wrong kind.
    let old = #"{"paceTooFast":240,"paceTargetLow":1,"shortestRun":"soon","somethingNew":true}"#
    let thresholds = try JSONDecoder().decode(CoachingThresholds.self, from: Data(old.utf8))
    try expect(thresholds.paceTooFast == 240, "A stored value is read")
    try expect(thresholds.paceTargetLow == CoachingThresholds.paceTargetRange.lowerBound, "A stored value out of range is pulled in")
    try expect(thresholds.shortestRun == CoachingThresholds().shortestRun, "A value of the wrong kind takes the default")
    try expect(thresholds.hesitationFrom == CoachingThresholds().hesitationFrom, "A missing key takes its default")
}

func testCoachingThresholdStore() throws {
    let memory = MemoryPreferenceStore()
    let store = CoachingThresholdStore(store: memory)
    try expect(store.thresholds == CoachingThresholds(), "Nothing stored reads as the defaults")

    // Remembering the defaults writes nothing: an untouched app has no trace.
    store.remember(CoachingThresholds())
    try expect(memory.data(forKey: CoachingThresholdStore.key) == nil, "The defaults are not written")

    var changed = CoachingThresholds()
    changed.paceTooFast = 220
    changed.fillersPerMinute = 5
    store.remember(changed)
    try expect(memory.data(forKey: CoachingThresholdStore.key) != nil, "A changed value is written")
    try expect(store.thresholds == changed, "It reads back as it was kept")

    var wild = changed
    wild.paceTooFast = 9999
    store.remember(wild)
    try expect(store.thresholds.paceTooFast == CoachingThresholds.paceTooFastRange.upperBound, "A value is kept inside its range")

    // Changing a value back to the default takes the key away.
    store.remember(CoachingThresholds())
    try expect(memory.data(forKey: CoachingThresholdStore.key) == nil, "Back at the defaults the key is gone")

    store.remember(changed)
    store.reset()
    try expect(memory.data(forKey: CoachingThresholdStore.key) == nil, "Reset removes the key")
    try expect(store.thresholds == CoachingThresholds(), "Reset reads as the defaults")

    // A view that watches the key itself reads the same data the same way.
    try expect(CoachingThresholdStore.thresholds(from: nil) == CoachingThresholds(), "No data is the defaults")
    try expect(CoachingThresholdStore.thresholds(from: Data()) == CoachingThresholds(), "Empty data is the defaults")
    store.remember(changed)
    try expect(CoachingThresholdStore.thresholds(from: memory.data(forKey: CoachingThresholdStore.key)) == changed, "Stored data reads as it was kept")
    store.reset()

    // A stored file that cannot be read is the defaults, not a crash.
    memory.set(Data("not json".utf8), forKey: CoachingThresholdStore.key)
    try expect(store.thresholds == CoachingThresholds(), "A damaged file reads as the defaults")
}
