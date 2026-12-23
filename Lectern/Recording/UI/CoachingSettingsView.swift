//
//  CoachingSettingsView.swift
//  Lectern
//
//  The Practice tab of Settings: where the coaching card draws its lines. They
//  decide when the card says "try", not what is measured, so changing one
//  changes the card of a take already open.
//

import SwiftUI

struct CoachingSettingsView: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    /// Watched so that the view follows the choice.
    @AppStorage(CoachingThresholdStore.key) private var stored = Data()
    @AppStorage(PracticeSettingsStore.key) private var practiceStored = Data()
    @AppStorage(CoachingProminenceStore.key) private var prominenceStored = Data()
    @State private var confirmsDeleteAll = false

    private static let introduction = "The Coaching card, in Review and after a practice run, says there is something to try when a run goes past one. "
        + "They set when it speaks, not what is measured."

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    private var thresholds: CoachingThresholds {
        CoachingThresholdStore.thresholds(from: stored)
    }

    private var practice: PracticeSettings {
        PracticeSettingsStore.settings(from: practiceStored)
    }

    /// Keeps a practice setting, and takes away at once what it no longer keeps.
    private func changePractice(_ edit: (inout PracticeSettings) -> Void) {
        var next = practice
        edit(&next)
        PracticeSettingsStore().remember(next)
        let settings = next.clamped()
        Task.detached(priority: .utility) {
            PracticeStore().cleanUp(settings: settings)
        }
    }

    private var prominence: CoachingProminence {
        CoachingProminenceStore.settings(from: prominenceStored)
    }

    private func changeProminence(_ edit: (inout CoachingProminence) -> Void) {
        var next = prominence
        edit(&next)
        CoachingProminenceStore().remember(next)
    }

    private func change(_ edit: (inout CoachingThresholds) -> Void) {
        var next = thresholds
        edit(&next)
        CoachingThresholdStore().remember(next)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(t(Self.introduction))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                group("Coaching in Review") {
                    Toggle(t("Open Review on Coaching"), isOn: Binding(
                        get: { prominence.opensReviewOnCoaching },
                        set: { value in changeProminence { $0.opensReviewOnCoaching = value } }
                    ))
                    .help(t("Review opens with Coaching first and a strip of things to try across the top, when a card can be made"))
                    Toggle(t("Show a coaching summary after each take"), isOn: Binding(
                        get: { prominence.showsSummaryAfterEachTake },
                        set: { value in changeProminence { $0.showsSummaryAfterEachTake = value } }
                    ))
                    .help(t("A short summary on Review when a Record stops, when a card can be made. It does not delay Review or the export"))
                }

                group("Practice runs") {
                    Toggle(t("Keep the video of the last run"), isOn: Binding(
                        get: { practice.keepLastVideo },
                        set: { value in changePractice { $0.keepLastVideo = value } }
                    ))
                    .help(t("Off deletes the video as soon as the card is made and keeps only the numbers"))
                    keptRuns
                    keptDays
                    HStack {
                        Button(t("Delete all practice data…")) { confirmsDeleteAll = true }
                        Spacer()
                    }
                }

                group("Pace") {
                    number("Calm pace from", \.paceTargetLow, CoachingThresholds.paceTargetRange, 5, "words a minute")
                    number("Calm pace to", \.paceTargetHigh, CoachingThresholds.paceTargetRange, 5, "words a minute")
                    number("Fast above", \.paceTooFast, CoachingThresholds.paceTooFastRange, 5, "words a minute")
                    number("Slow below", \.paceTooSlow, CoachingThresholds.paceTooSlowRange, 5, "words a minute")
                    number("A sentence is fast from", \.sentenceRushedAt, CoachingThresholds.sentenceRushedRange, 10, "words a minute")
                    number("And beats the run's pace by", \.sentenceOverOwnPace, CoachingThresholds.sentenceOverOwnPaceRange, 0.05, "times", digits: 2)
                    sentenceLength
                    number("Name line beats the rest by", \.keyLineOverOwnPace, CoachingThresholds.keyLineOverOwnPaceRange, 0.05, "times", digits: 2)
                }

                group("Pauses") {
                    number("A pause counts from", \.pauseCountsFrom, CoachingThresholds.pauseCountsFromRange, 0.05, "s", digits: 2)
                    number("A stop inside a sentence from", \.hesitationFrom, CoachingThresholds.hesitationFromRange, 0.1, "s", digits: 1)
                    number("Sentence ends with a pause", \.sentenceEndPauseShare, CoachingThresholds.sentenceEndPauseShareRange, 0.05, "at least", digits: 2)
                    number("Pause before a name", \.namePauseBefore, CoachingThresholds.namePauseRange, 0.05, "s at least", digits: 2)
                    number("Pause after a name", \.namePauseAfter, CoachingThresholds.namePauseRange, 0.05, "s at least", digits: 2)
                }

                group("Voice") {
                    number("Flat below", \.pitchFlatBelow, CoachingThresholds.pitchFlatRange, 0.1, "semitones", digits: 1)
                    number("Lively from", \.pitchLivelyFrom, CoachingThresholds.pitchLivelyRange, 0.1, "semitones", digits: 1)
                    number("An ending is level within", \.endingLevelBand, CoachingThresholds.endingLevelBandRange, 0.1, "semitones", digits: 1)
                    risingCount
                    number("And at least this share", \.risingEndingsShare, CoachingThresholds.risingEndingsShareRange, 0.05, "of statements", digits: 2)
                    number("Needs at least", \.shortestPitchSample, CoachingThresholds.shortestPitchSampleRange, 1, "s of voice")
                    number("Volume very even below", \.loudnessSteadyBelow, CoachingThresholds.loudnessSteadyRange, 0.1, "dB spread", digits: 1)
                    number("Last word is quieter by", \.trailOffDrop, CoachingThresholds.trailOffDropRange, 0.5, "dB", digits: 1)
                    number("Trailing off flagged from", \.trailOffShare, CoachingThresholds.trailOffShareRange, 0.05, "of sentences", digits: 2)
                    number("Getting quieter from", \.loudnessDrift, CoachingThresholds.loudnessDriftRange, 0.5, "dB, end against start", digits: 1)
                }

                group("Words") {
                    number("Ums and uhs a minute", \.fillersPerMinute, CoachingThresholds.fillersPerMinuteRange, 0.5, "at most", digits: 1)
                    number("A line is skipped below", \.skippedBelow, CoachingThresholds.skippedBelowRange, 0.05, "of its words said", digits: 2)
                    number("A line is changed below", \.changedBelow, CoachingThresholds.changedBelowRange, 0.05, "of its words said", digits: 2)
                }

                group("Eyes") {
                    number("Looking at the lens within", \.lookingWithinDegrees, CoachingThresholds.lookingWithinDegreesRange, 1, "degrees, eye pitch and yaw")
                    number("Facing the lens within", \.facingWithinDegrees, CoachingThresholds.facingWithinDegreesRange, 1, "degrees, head pitch and yaw")
                    number("Fine from", \.lookingShareFrom, CoachingThresholds.lookingShareFromRange, 0.05, "of the time your face is found", digits: 2)
                    Text(t("Untuned: first guesses. The head angle is used only when Locked Gaze cannot run, and says where your head points, not your eyes."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                group("Whole run") {
                    number("Too short to judge under", \.shortestRun, CoachingThresholds.shortestRunRange, 1, "s of speech")
                }

                HStack {
                    Button(t("Reset to defaults")) {
                        CoachingThresholdStore().reset()
                        CoachingProminenceStore().reset()
                    }
                    .disabled(thresholds == CoachingThresholds() && prominence == CoachingProminence())
                    Spacer()
                }
            }
            .padding(16)
        }
        .confirmationDialog(
            t("Delete all practice data?"),
            isPresented: $confirmsDeleteAll,
            titleVisibility: .visible
        ) {
            Button(t("Delete"), role: .destructive) {
                PracticeStore().deleteAll()
            }
            Button(t("Cancel"), role: .cancel) {}
        } message: {
            Text(t("This deletes every practice report and any kept video. Your takes and projects are not touched."))
        }
    }

    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t(title))
                .font(.system(size: 13, weight: .medium))
            content()
        }
    }

    private func number(
        _ title: String,
        _ path: WritableKeyPath<CoachingThresholds, Double>,
        _ range: ClosedRange<Double>,
        _ step: Double,
        _ unit: String,
        digits: Int = 0
    ) -> some View {
        HStack(spacing: 8) {
            Text(t(title))
                .frame(width: 210, alignment: .leading)
            Slider(
                value: Binding(
                    get: { thresholds[keyPath: path] },
                    set: { value in change { $0[keyPath: path] = value } }
                ),
                in: range,
                step: step
            )
            .accessibilityLabel(t(title))
            Text(String(format: "%.\(digits)f", thresholds[keyPath: path]))
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)
            Text(t(unit))
                .foregroundStyle(.secondary)
                .frame(width: 120, alignment: .leading)
        }
        .font(.system(size: 12))
    }

    private var keptRuns: some View {
        HStack(spacing: 8) {
            Text(t("Reports kept for each page"))
                .frame(width: 210, alignment: .leading)
            Stepper(
                value: Binding(
                    get: { practice.runsPerPage },
                    set: { value in changePractice { $0.runsPerPage = value } }
                ),
                in: PracticeSettings.runsPerPageRange
            ) {
                Text("\(practice.runsPerPage) \(t("runs"))")
                    .monospacedDigit()
            }
            Spacer()
        }
        .font(.system(size: 12))
    }

    private var keptDays: some View {
        HStack(spacing: 8) {
            Text(t("Delete reports older than"))
                .frame(width: 210, alignment: .leading)
            Stepper(
                value: Binding(
                    get: { practice.keepDays },
                    set: { value in changePractice { $0.keepDays = value } }
                ),
                in: PracticeSettings.keepDaysRange,
                step: 5
            ) {
                Text("\(practice.keepDays) \(t("days"))")
                    .monospacedDigit()
            }
            Spacer()
        }
        .font(.system(size: 12))
    }

    private var risingCount: some View {
        HStack(spacing: 8) {
            Text(t("Rising endings flagged from"))
                .frame(width: 210, alignment: .leading)
            Stepper(
                value: Binding(
                    get: { thresholds.risingEndingsCount },
                    set: { value in change { $0.risingEndingsCount = value } }
                ),
                in: CoachingThresholds.risingEndingsCountRange
            ) {
                Text("\(thresholds.risingEndingsCount) \(t("statements"))")
                    .monospacedDigit()
            }
            Spacer()
        }
        .font(.system(size: 12))
    }

    private var sentenceLength: some View {
        HStack(spacing: 8) {
            Text(t("Shortest sentence judged"))
                .frame(width: 210, alignment: .leading)
            Stepper(
                value: Binding(
                    get: { thresholds.shortestJudgedSentence },
                    set: { value in change { $0.shortestJudgedSentence = value } }
                ),
                in: CoachingThresholds.shortestJudgedSentenceRange
            ) {
                Text("\(thresholds.shortestJudgedSentence) \(t("words"))")
                    .monospacedDigit()
            }
            Spacer()
        }
        .font(.system(size: 12))
    }
}
