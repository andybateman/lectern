import AVFoundation
import Combine
import Foundation

/// A cut as the timeline shows it, in the order of the export.
struct RecordingEditBlock: Identifiable, Equatable {
    let cut: RecordingEditCut
    let number: Int
    /// Of the export.
    let outputStart: Double
    let outputEnd: Double
    /// The footage of the recording it starts and ends with.
    let sourceStart: Double
    let sourceEnd: Double

    var id: UUID { cut.id }
    var duration: Double { outputEnd - outputStart }
}

/// Where a drag has snapped to, in export time.
nonisolated struct RecordingSnapLine: Equatable, Sendable {
    let time: Double
    let kind: RecordingSnapTarget.Kind
}

/// A trim handle that the arrow keys move.
nonisolated struct RecordingTrimHandle: Equatable, Sendable {
    let cutID: UUID
    let edge: RecordingEditEdge
}

/// What the editor knows of the take's sound.
nonisolated enum RecordingEditSound: Equatable, Sendable {
    /// The waveform, and where in the recording it begins.
    struct Levels: Equatable, Sendable {
        let values: Data
        let audioStart: Double
    }

    case listening
    case heard(Levels)
    /// The take has no sound, or it could not be read.
    case none
}

/// The editor's state and the players that preview it. The editing itself is in
/// `RecordingEditOperations`; the playhead is a time of the raw recording.
@MainActor
final class RecordingEditSession: ObservableObject {
    static let joinPreviewSeconds = 1.5

    let capturedOutput: CapturedRecordingOutput
    /// The raw recording, for the frame under the playhead.
    let screenPlayer: AVPlayer
    let cameraPlayer: AVPlayer?
    /// The edit as it will export, for playing.
    let playbackScreenPlayer = AVPlayer()
    let playbackCameraPlayer: AVPlayer?
    let duration: Double
    let videoSize: CGSize
    let hasCamera: Bool

    @Published private(set) var edit: RecordingEditOperations {
        didSet {
            timeMap = edit.timeMap
            cutawaysDidChange(from: oldValue)
            clipsDidChange(from: oldValue)
        }
    }

    /// What is kept, worked out once for each change.
    private(set) var timeMap: RecordingEditTimeMap {
        didSet { pauseBands = RecordingPauses.bands(of: silences, in: timeMap) }
    }

    /// The places marked as fluffed while recording.
    private(set) var fluffMarks: [RecordingTakeMark] = []
    /// Why a mark has no cut to offer.
    @Published private(set) var fluffProblems: [UUID: String] = [:]
    @Published private(set) var isFindingFluffs = false
    /// Whether retakes are being taken out of this take.
    @Published private(set) var findsRetakes = false
    /// Retakes are to be looked for once the words are known: a new take whose
    /// switch is on, or one it was switched on for.
    private var looksForRetakesOnceHeard = false
    /// The words of the script this take was read from, empty if none was
    /// saved. Read once: the editor asks on every redraw.
    private(set) lazy var savedScriptWords: [CaptionScriptWord] = RecordingCaptionScript.existingURL(
        forRecordingAt: capturedOutput.outputURL,
        sessionDirectory: capturedOutput.sessionDirectory
    )
    .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    .map(CaptionText.scriptWords(from:)) ?? []
    /// The gaps that script left blank, and the words typed in for the others
    /// before the take. Read once, for the coaching card.
    private(set) lazy var savedScriptPlaceholders: [CaptionScriptPlaceholder] = RecordingCaptionScript.existingURL(
        forRecordingAt: capturedOutput.outputURL,
        sessionDirectory: capturedOutput.sessionDirectory
    )
    .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    .map { CaptionText.script(from: $0).placeholders } ?? []
    private(set) lazy var coachingFills: [CoachingFills.Fill] = CoachingFills.read(
        forRecordingAt: capturedOutput.outputURL,
        sessionDirectory: capturedOutput.sessionDirectory
    )
    /// The take's sound, once it has been listened to.
    @Published private(set) var sound = RecordingEditSound.listening
    /// Pause trimming, as chosen here or the last time.
    @Published var trimSettings = RecordingTrimPreferences().settings
    /// The ums heard in the take, and whether its words have been listened to.
    private(set) var fillerSuggestions: [RecordingFillerSuggestion] = []
    private(set) var hasWords = false
    /// The words of the take, for the transcript, once they are known.
    @Published private(set) var transcript: RecordingTranscript?
    /// The words are still being listened for.
    @Published private(set) var isFindingWords = false
    /// A take nobody has edited yet is trimmed once its sound is known.
    private var trimsWhenHeard: Bool
    /// The silences long enough to show, where the edit has them.
    private(set) var pauseBands: [RecordingPauseBand] = []
    /// The pause that was clicked, while it is still the marked range.
    private(set) var selectedPause: RecordingPauseBand?
    @Published var selectedCutID: UUID?
    /// The timed image that Delete and the inspector act on, if one is selected.
    @Published var selectedImageID: UUID?
    /// The cutaway that Delete and the inspector act on, if one is selected.
    @Published var selectedCutawayID: UUID?
    /// Whether each cutaway's clip is there, found when it is added or the edit is opened.
    @Published var cutawayClips: [UUID: CutawayClipState] = [:]
    /// The cutaway showing at the playhead, which the preview draws over the picture.
    @Published var shownCutaway: ShownCutaway?
    /// A third player, muted, for the picture of a cutaway's clip.
    let cutawayPreview = CutawayPreviewPlayer()
    /// Brings in a video as a take, for a cutaway.
    let clipImport = RecordingImportController()
    var cutawayClipTask: Task<Void, Never>?
    /// The clip played in sequence that Delete and the inspector act on, if one is selected.
    @Published var selectedClipID: UUID?
    /// Whether each clip's recording is there, found when it is added or the edit is opened.
    @Published var sequenceClipFiles: [UUID: CutawayClipState] = [:]
    /// The sound of each clip that was found, loaded when it was looked for.
    var sequenceClipSounds: [UUID: RecordingEditPreview.ClipSound] = [:]
    /// Where the playhead is, when it is inside a clip: the take has no time there.
    @Published var clipPlayhead: ClipPlayhead?
    var sequenceClipTask: Task<Void, Never>?
    /// Draws the safe area, the caption zone and the name caption's box over the preview.
    @Published var showsOverlayGuides = false
    /// The export choices, which the logo and the guides in the preview follow.
    @Published var previewSettings = RecordingExportSettings.default
    @Published private(set) var isPlaying = false
    /// Whether the picture is that of the players that play the edit.
    @Published private(set) var showsPlayback = false
    @Published private(set) var playheadTime: Double = 0 {
        didSet { updateCutawayPreview() }
    }

    /// The marked range, either end of which may still be missing.
    @Published private(set) var rangeStart: Double?
    @Published private(set) var rangeEnd: Double?
    /// Shown while a drag is held to something.
    @Published private(set) var snapLine: RecordingSnapLine?
    /// The handle that was clicked, for the arrow keys.
    @Published var focusedHandle: RecordingTrimHandle?
    /// Why the last command did nothing.
    @Published private(set) var notice: String?
    @Published private var history = RecordingEditHistory()

    /// How the picture is framed, for a take made without the screen: where
    /// its black bars are, and the crop chosen by hand for each shape.
    @Published var framing: RecordingTakeFraming?
    /// The shape the preview shows, which is the shape chosen for the export.
    @Published var previewAspect = RecordingExportAspectRatio.original
    /// Dragging and zooming the picture sets the crop.
    @Published var isReframing = false
    /// Where the speaker's face was, found once for the preview of a crop that
    /// follows them.
    @Published var faceSamples: [FaceSample]?
    /// The black bars of an imported take are being looked for.
    @Published var isLookingForBars = false
    var isFindingFaces = false
    var framingTask: Task<Void, Never>?

    private(set) var silences: [RecordingPause] = []
    /// Where words begin and end, for snapping.
    private var wordTimes: [Double] = []
    /// The playhead, in export time, when a drag of the pointer began.
    private var dragStartPlayhead: Double?
    private var listeningTask: Task<Void, Never>?
    private(set) var heardAnalysis: RecordingTakeAnalysis?
    /// What the coaching card, the strip and the summary share. Measures nothing until one wants it.
    let coaching = ReviewCoaching()
    /// The state a drag started from, while one is under way.
    private var interaction: RecordingEditSnapshot?
    private let screenAsset: AVURLAsset
    private let cameraAsset: AVURLAsset?
    /// What the playing players hold.
    private var preparedSegments: [RecordingAudioSegment] = []
    private var playbackStopOutput: Double?
    private var playbackGeneration = 0
    /// The players are running, rather than getting ready to.
    private var hasStarted = false
    /// Where this playing began, in export time.
    private var playbackFrom = 0.0
    /// The camera is not moved again before this.
    private var nextCameraCorrection = Date.distantPast
    private var noticeGeneration = 0
    private var timeObserverToken: Any?
    private var boundaryObserverToken: Any?
    private var endObserverToken: NSObjectProtocol?

    /// - Parameter initialDecision: The edit to start from, nil for the whole take.
    init(capturedOutput: CapturedRecordingOutput, initialDecision: RecordingEditDecision?) {
        self.capturedOutput = capturedOutput
        // Only a take with nothing saved: opening one never replaces its edit.
        trimsWhenHeard = initialDecision == nil
            && RecordingEditDraft.read(
                forRecordingAt: capturedOutput.outputURL,
                sessionDirectory: capturedOutput.sessionDirectory
            ) == nil
            && RecordingExportHistory.read(
                forRecordingAt: capturedOutput.outputURL,
                sessionDirectory: capturedOutput.sessionDirectory
            )?.lastExport == nil
        screenAsset = AVURLAsset(url: capturedOutput.outputURL)
        cameraAsset = capturedOutput.cameraURL.map { AVURLAsset(url: $0) }
        screenPlayer = AVPlayer(playerItem: AVPlayerItem(asset: screenAsset))
        cameraPlayer = cameraAsset.map { AVPlayer(playerItem: AVPlayerItem(asset: $0)) }
        playbackCameraPlayer = cameraAsset == nil ? nil : AVPlayer()
        // Required to start the camera at a chosen moment.
        playbackCameraPlayer?.automaticallyWaitsToMinimizeStalling = false

        let hasCamera = capturedOutput.cameraURL != nil
        let duration = Self.assetDuration(for: capturedOutput.outputURL)
        let videoSize = Self.assetVideoSize(for: capturedOutput.outputURL)
        self.hasCamera = hasCamera
        self.duration = duration
        self.videoSize = videoSize

        let wholeTake = Self.wholeTakeCut(for: capturedOutput, duration: duration, videoSize: videoSize)
        let operations = RecordingEditOperations(
            decision: initialDecision ?? RecordingEditDecision(cuts: [wholeTake]),
            wholeTake: wholeTake,
            hasCamera: hasCamera,
            grid: RecordingEditFrameGrid.load(
                videoURL: capturedOutput.outputURL,
                isCameraOnly: capturedOutput.isCameraOnlyRecording,
                duration: max(duration, 0.1)
            )
        )
        edit = operations
        timeMap = operations.timeMap
        selectedCutID = timeMap.pieces.first?.cut.id
        seekPlayers(to: timeMap.pieces.first?.sourceStart ?? 0)

        preparePlayback()
        loadFraming()
        refreshCutawayClips()
        refreshSequenceClips()

        timeObserverToken = playbackScreenPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.05, preferredTimescale: 600),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.playbackMoved()
            }
        }

        fluffMarks = RecordingTakeMarks.read(
            forRecordingAt: capturedOutput.outputURL,
            sessionDirectory: capturedOutput.sessionDirectory
        )
        isFindingFluffs = !fluffMarks.isEmpty
        // A take with an edit saved shows what that edit has, and opening it
        // changes nothing; a new one follows the choice last made.
        findsRetakes = trimsWhenHeard
            ? RecordingRetakePreferences().findsRetakes
            : operations.removals.contains { $0.reason == .retake }
        looksForRetakesOnceHeard = trimsWhenHeard && findsRetakes
        listen()
        findFluffsOnceHeard()
    }

    static func wholeTakeCut(
        for capturedOutput: CapturedRecordingOutput,
        duration: Double? = nil,
        videoSize: CGSize? = nil
    ) -> RecordingEditCut {
        let duration = duration ?? assetDuration(for: capturedOutput.outputURL)
        let videoSize = videoSize ?? assetVideoSize(for: capturedOutput.outputURL)
        return RecordingEditCut(
            startTime: 0,
            endTime: max(duration, 0.1),
            layoutMode: capturedOutput.cameraURL != nil ? .screenWithCamera : .screenFullScreen,
            cameraFrame: defaultCameraFrame(
                overlayMetadataURL: capturedOutput.overlayMetadataURL,
                videoSize: videoSize
            ),
            cameraShape: defaultCameraShape(overlayMetadataURL: capturedOutput.overlayMetadataURL)
        )
    }

    deinit {
        listeningTask?.cancel()
        framingTask?.cancel()
        cutawayClipTask?.cancel()
        sequenceClipTask?.cancel()
        if let timeObserverToken {
            playbackScreenPlayer.removeTimeObserver(timeObserverToken)
        }
        if let boundaryObserverToken {
            playbackScreenPlayer.removeTimeObserver(boundaryObserverToken)
        }
        if let endObserverToken {
            NotificationCenter.default.removeObserver(endObserverToken)
        }
    }

    // MARK: What is shown

    var blocks: [RecordingEditBlock] {
        var blocks: [RecordingEditBlock] = []
        for piece in timeMap.pieces {
            // The two halves of a cut with a clip between them are two blocks.
            if let last = blocks.last, last.id == piece.cut.id, abs(piece.outputStart - last.outputEnd) < 0.000_5 {
                blocks[blocks.count - 1] = RecordingEditBlock(
                    cut: last.cut,
                    number: last.number,
                    outputStart: last.outputStart,
                    outputEnd: piece.outputEnd,
                    sourceStart: last.sourceStart,
                    sourceEnd: piece.sourceEnd
                )
            } else {
                blocks.append(RecordingEditBlock(
                    cut: edit.cut(id: piece.cut.id) ?? piece.cut,
                    number: edit.cut(id: piece.cut.id)?.number ?? blocks.count + 1,
                    outputStart: piece.outputStart,
                    outputEnd: piece.outputEnd,
                    sourceStart: piece.sourceStart,
                    sourceEnd: piece.sourceEnd
                ))
            }
        }
        return blocks
    }

    /// The cut under the playhead, which is what the preview looks like.
    var shownCut: RecordingEditCut? {
        let id = timeMap.pieceIndex(atSource: playheadTime).map { timeMap.pieces[$0].cut.id }
        return id.flatMap { edit.cut(id: $0) } ?? selectedCut
    }

    /// The cut the layout controls, merge and delete act on.
    var selectedCut: RecordingEditCut? {
        selectedCutID.flatMap { edit.cut(id: $0) } ?? edit.visibleCutIDs.first.flatMap { edit.cut(id: $0) }
    }

    var outputPlayheadTime: Double {
        if let clipPlayhead, let block = timeMap.clipBlocks.first(where: { $0.id == clipPlayhead.id }) {
            return block.outputStart + min(max(0, clipPlayhead.offset), block.duration)
        }
        return timeMap.nearestOutputTime(forSource: playheadTime)
    }

    var selectedRange: (start: Double, end: Double)? {
        guard let rangeStart, let rangeEnd, rangeEnd > rangeStart else { return nil }
        return (rangeStart, rangeEnd)
    }

    var canMergeSelectedCut: Bool { edit.canMerge }
    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    var exportDecision: RecordingEditDecision {
        edit.decision
    }

    func perform(_ command: RecordingEditorCommand) {
        switch command {
        case .playPause: togglePlayback()
        case .split: split()
        case .delete: deleteSelection()
        case .deleteAll: deleteSelection(wholePause: true)
        case .undo: undo()
        case .redo: redo()
        case .markStart: markRangeStart()
        case .markEnd: markRangeEnd()
        case .clearRange:
            focusedHandle = nil
            clearRange()
        case .stepBackward: step(-1)
        case .stepForward: step(1)
        case .secondBackward: stepSeconds(-1)
        case .secondForward: stepSeconds(1)
        case .previousEdge: jumpToEdge(forwards: false)
        case .nextEdge: jumpToEdge(forwards: true)
        case .moveEarlier: moveSelectedCut(by: -1)
        case .moveLater: moveSelectedCut(by: 1)
        }
    }

    // MARK: Editing

    func updateSelectedCut(_ update: (inout RecordingEditCut) -> Void) {
        guard let id = selectedCut?.id else { return }
        updateLook(of: id, update)
    }

    func updateLook(of id: RecordingEditCut.ID, _ update: (inout RecordingEditCut) -> Void) {
        if interaction != nil {
            edit.updateLook(of: id, update)
        } else {
            apply { $0.updateLook(of: id, update) }
        }
    }

    func split() {
        focusedHandle = nil
        var second: UUID?
        guard apply({ second = try $0.split(at: playheadTime) }) else { return }
        selectedCutID = second
    }

    /// Plays a cut at another place, among those that show something.
    func moveCut(_ id: RecordingEditCut.ID, toPosition position: Int) {
        focusedHandle = nil
        guard apply({ try $0.moveCut(id, toPosition: position) }) else { return }
        selectedCutID = id
    }

    /// The selected cut, one place earlier or later.
    func moveSelectedCut(by places: Int) {
        guard let id = selectedCut?.id else { return }
        focusedHandle = nil
        guard apply({ try $0.moveCut(id, by: places) }) else { return }
        selectedCutID = id
    }

    var canMoveCut: Bool { edit.canMove }

    func mergeSelectedCut() {
        focusedHandle = nil
        guard let id = selectedCut?.id else { return }
        var merged: UUID?
        guard apply({ merged = try $0.merge(id) }) else { return }
        selectedCutID = merged
    }

    /// The marked range, or the selected cut when there is no range. A selected
    /// pause is shortened, unless the whole of it is asked for.
    func deleteSelection(wholePause: Bool = false) {
        endInteraction()
        focusedHandle = nil
        // A selected picture goes first: it is the thing that was clicked last.
        if deleteSelectedImage() { return }
        if deleteSelectedCutaway() { return }
        if deleteSelectedClip() { return }
        let lower: Double
        var joinOutput = 0.0
        if var range = selectedRange {
            if let band = selectedPause, !wholePause {
                guard let part = RecordingPauses.shortening(band) else {
                    show("This pause is already short. Option-Delete removes all of it.")
                    return
                }
                range = (
                    edit.grid.snap(timeMap.sourceTime(forOutput: part.start)),
                    edit.grid.snap(timeMap.sourceTime(forOutput: part.end, preferringEarlier: true))
                )
            }
            lower = range.start
            joinOutput = timeMap.nearestOutputTime(forSource: lower)
            guard apply({ try $0.delete(from: range.start, to: range.end) }) else { return }
        } else if rangeStart != nil || rangeEnd != nil {
            show("Mark both ends of the range with I and O, or press Escape.")
            return
        } else {
            guard let id = selectedCut?.id, let range = edit.keptRange(of: id) else { return }
            lower = range.start
            joinOutput = timeMap.nearestOutputTime(forSource: lower)
            guard apply({ try $0.delete(id) }) else { return }
        }

        // To the join, where what followed has moved up to.
        seek(toSource: timeMap.sourceTime(forOutput: min(joinOutput, timeMap.outputDuration)))
    }

    func restore(_ join: RecordingEditTimeMap.Join) {
        focusedHandle = nil
        guard apply({ $0.restore(from: join.sourceStart, to: join.sourceEnd) }) else { return }
        seek(toSource: join.sourceStart)
    }

    /// Starts a drag, which is one step to undo however far it goes.
    func beginInteraction() {
        endInteraction()
        pause()
        clearRange()
        interaction = snapshot
    }

    /// Moves a cut's edge, from where the drag found it.
    ///
    /// - Parameter snapReach: How near it must come to be drawn to something,
    ///   nil to leave it be.
    func trim(_ id: RecordingEditCut.ID, edge: RecordingEditEdge, to time: Double, snapReach: Double? = nil) {
        guard let interaction else { return }
        var next = interaction.operations
        let target = snapReach.flatMap { reach in
            RecordingSnapping.target(
                for: time,
                among: RecordingSnapping.targetsInRecording(
                    cuts: interaction.operations.cuts,
                    dragged: (id, edge),
                    silences: silences,
                    wordTimes: wordTimes,
                    playhead: interaction.playheadTime
                ),
                within: reach
            )
        }
        next.trim(id, edge: edge, to: target?.time ?? time)
        edit = next
        selectedCutID = id
        focusedHandle = RecordingTrimHandle(cutID: id, edge: edge)
        snapLine = nil

        guard let range = next.keptRange(of: id) else { return }
        showCutFrame(edge, of: range)

        // Not if a neighbour or the shortest length held it back.
        let landed = edge == .start ? range.start : range.end
        if let target, abs(landed - target.time) <= next.grid.frameDuration,
           let block = blocks.first(where: { $0.id == id }) {
            snapLine = RecordingSnapLine(
                time: edge == .start ? block.outputStart : block.outputEnd,
                kind: target.kind
            )
        }
    }

    /// Shows the frame being cut on.
    private func showCutFrame(_ edge: RecordingEditEdge, of range: (start: Double, end: Double)) {
        let frame = edge == .start ? range.start : max(range.start, range.end - edit.grid.frameDuration)
        playheadTime = frame
        seekPlayers(to: frame)
    }

    func focus(_ handle: RecordingTrimHandle) {
        pause()
        guard let range = edit.keptRange(of: handle.cutID) else { return }
        selectedCutID = handle.cutID
        focusedHandle = handle
        showCutFrame(handle.edge, of: range)
    }

    /// The arrow keys: the focused handle if there is one, else the playhead.
    private func step(_ frames: Int) {
        guard let handle = focusedHandle, let range = edit.keptRange(of: handle.cutID) else {
            focusedHandle = nil
            stepFrame(frames)
            return
        }
        let edge = handle.edge == .start ? range.start : range.end
        let target = edit.grid.step(from: edge, frames: frames)
        guard apply({ $0.trim(handle.cutID, edge: handle.edge, to: target) }),
              let moved = edit.keptRange(of: handle.cutID)
        else {
            return
        }
        selectedCutID = handle.cutID
        showCutFrame(handle.edge, of: moved)
    }

    func endInteraction() {
        snapLine = nil
        guard let before = interaction else { return }
        interaction = nil
        guard edit != before.operations else { return }
        history.record(before)
        save()
        // Pictures over the video change nothing the players play.
        if !edit.hasSameTimeline(as: before.operations) { preparePlayback() }
    }

    /// For the pictures: the edit as a drag began, and a way to change it while
    /// the drag goes on.
    var interactionOperations: RecordingEditOperations? { interaction?.operations }

    func changeDuringInteraction(_ next: RecordingEditOperations) {
        edit = next
    }

    func undo() {
        endInteraction()
        guard let previous = history.undo(from: snapshot) else { return }
        restore(previous)
    }

    func redo() {
        endInteraction()
        guard let next = history.redo(from: snapshot) else { return }
        restore(next)
    }

    private var snapshot: RecordingEditSnapshot {
        RecordingEditSnapshot(operations: edit, selectedCutID: selectedCutID, playheadTime: playheadTime)
    }

    private func restore(_ state: RecordingEditSnapshot) {
        pause()
        clearRange()
        edit = state.operations
        selectedCutID = state.selectedCutID
        playheadTime = state.playheadTime
        seekPlayers(to: state.playheadTime)
        save()
        preparePlayback()
    }

    /// Makes one change, which can be undone and is saved straight away.
    /// - Returns: False if nothing changed.
    @discardableResult
    func apply(_ change: (inout RecordingEditOperations) throws -> Void) -> Bool {
        endInteraction()
        let before = snapshot
        var next = edit
        do {
            try change(&next)
        } catch {
            show((error as? RecordingEditRefusal)?.message ?? error.localizedDescription)
            return false
        }
        guard next != edit else { return false }

        let timingChanged = next.timeMap.pieces.map { [$0.sourceStart, $0.sourceEnd] }
            != timeMap.pieces.map { [$0.sourceStart, $0.sourceEnd] }
        if timingChanged {
            pause()
            clearRange()
        }
        let sameTimeline = next.hasSameTimeline(as: edit)
        edit = next
        history.record(before)
        save()
        // Pictures over the video change nothing the players play.
        if !sameTimeline { preparePlayback() }

        // The playhead and selection must be on something that is still there.
        let kept = timeMap.nearestKeptSourceTime(to: playheadTime)
        if kept != playheadTime {
            seek(toSource: kept)
        }
        if !edit.visibleCutIDs.contains(where: { $0 == selectedCutID }) {
            selectedCutID = shownCut?.id
        }
        return true
    }

    private func save() {
        RecordingEditDraft.write(
            edit.decision,
            forRecordingAt: capturedOutput.outputURL,
            sessionDirectory: capturedOutput.sessionDirectory
        )
    }

    func show(_ message: String) {
        notice = message
        noticeGeneration += 1
        let generation = noticeGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            MainActor.assumeIsolated {
                guard self?.noticeGeneration == generation else { return }
                self?.notice = nil
            }
        }
    }

    // MARK: Range

    func markRangeStart() {
        focusedHandle = nil
        selectedImageID = nil
        selectedCutawayID = nil
        selectedClipID = nil
        selectedPause = nil
        rangeStart = playheadTime
        if let rangeEnd, rangeEnd <= playheadTime {
            self.rangeEnd = nil
        }
    }

    func markRangeEnd() {
        focusedHandle = nil
        selectedImageID = nil
        selectedCutawayID = nil
        selectedClipID = nil
        selectedPause = nil
        rangeEnd = playheadTime
        if let rangeStart, rangeStart >= playheadTime {
            self.rangeStart = nil
        }
    }

    /// A range dragged along the ruler, in export time.
    func selectRange(fromOutput first: Double, toOutput second: Double) {
        let lower = min(first, second)
        // A range is of the recording, so it stops where a cut was moved.
        let upper = min(max(first, second), timeMap.outputLimit(ofRangeFrom: lower))
        let start = edit.grid.snap(timeMap.sourceTime(forOutput: lower))
        let end = edit.grid.snap(timeMap.sourceTime(forOutput: upper, preferringEarlier: true))
        guard end > start else {
            clearRange()
            return
        }
        selectedPause = nil
        selectedImageID = nil
        selectedCutawayID = nil
        selectedClipID = nil
        rangeStart = start
        rangeEnd = end
    }

    func clearRange() {
        selectedPause = nil
        rangeStart = nil
        rangeEnd = nil
    }

    // MARK: Dragging the ruler and the playhead

    func beginPointerDrag() {
        dragStartPlayhead = outputPlayheadTime
    }

    func endPointerDrag() {
        dragStartPlayhead = nil
        snapLine = nil
    }

    /// Moves the playhead with the pointer, in export time.
    func dragPlayhead(toOutput time: Double, snapReach: Double?) {
        let snapped = snap(time, reach: snapReach, playhead: nil)
        scrub(toOutput: snapped.time)
        snapLine = snapped.line
    }

    /// A click on the ruler moves the playhead; a drag marks a range.
    func dragRuler(fromOutput start: Double, toOutput time: Double, marksRange: Bool, snapReach: Double?) {
        // The playhead moves with a drag, so only where it was can draw an end.
        let playhead = marksRange ? dragStartPlayhead : nil
        let end = snap(time, reach: snapReach, playhead: playhead)
        scrub(toOutput: end.time)
        if marksRange {
            selectRange(fromOutput: snap(start, reach: snapReach, playhead: playhead).time, toOutput: end.time)
        } else {
            clearRange()
        }
        snapLine = end.line
    }

    private func snap(_ time: Double, reach: Double?, playhead: Double?) -> (time: Double, line: RecordingSnapLine?) {
        guard let reach,
              let target = RecordingSnapping.target(
                for: time,
                among: RecordingSnapping.targetsInExport(
                    map: timeMap,
                    silences: silences,
                    wordTimes: wordTimes,
                    playhead: playhead
                ),
                within: reach
              )
        else {
            return (time, nil)
        }
        return (target.time, RecordingSnapLine(time: target.time, kind: target.kind))
    }

    // MARK: Pauses

    /// Marks a pause as the range, ready for Delete to shorten it.
    func selectPause(_ band: RecordingPauseBand) {
        pause()
        endInteraction()
        focusedHandle = nil
        selectedImageID = nil
        selectedCutawayID = nil
        selectedClipID = nil
        seek(toSource: band.sourceStart)
        selectedPause = band
        rangeStart = band.sourceStart
        rangeEnd = band.sourceEnd
    }

    /// Reads the sound in the background, for the waveform and the pauses, and
    /// then for the words if the English model would caption this take.
    private func listen() {
        let recordingURL = capturedOutput.outputURL
        let sessionDirectory = capturedOutput.sessionDirectory
        let engine = CaptionSpeechEngineSelector.decide(
            choice: .stored(),
            scriptHasChinese: RecordingExportOptionsView.scriptHasChinese(for: capturedOutput),
            englishModelInstalled: CaptionParakeetModel.installedDirectory() != nil
        ).engine
        let modelDirectory = engine == .parakeetV2 ? CaptionParakeetModel.installedDirectory() : nil
        isFindingWords = modelDirectory != nil
        listeningTask = Task.detached(priority: .utility) { [weak self] in
            var analysis = RecordingTakeAnalysis.read(
                forRecordingAt: recordingURL,
                sessionDirectory: sessionDirectory
            )
            if analysis == nil {
                do {
                    analysis = try await RecordingTakeAnalysis.listen(to: recordingURL)
                    try Task.checkCancellation()
                    analysis?.write(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory)
                } catch is CancellationError {
                    return
                } catch {
                    print("⚠️  Failed to read the sound for the editor: \(error.localizedDescription)")
                }
            }
            guard !Task.isCancelled else { return }
            await self?.heard(analysis)

            guard let modelDirectory, var analysis, !analysis.hasEnglishWords else {
                await self?.endFindingWords()
                return
            }
            do {
                // One speech pass at a time, shared with the captions of exports.
                guard let speech = try await CaptionSpeechService.shared.englishSpeech(
                    audioIn: recordingURL,
                    modelDirectory: modelDirectory
                ) else {
                    await self?.endFindingWords()
                    return
                }
                try Task.checkCancellation()
                analysis.add(
                    words: speech.words,
                    voice: speech.voice,
                    audioStart: speech.audioStart,
                    engine: speech.engine
                )
                analysis.write(forRecordingAt: recordingURL, sessionDirectory: sessionDirectory)
                await self?.heard(analysis)
                await self?.endFindingWords()
            } catch is CancellationError {
                return
            } catch {
                print("⚠️  Failed to find the words for snapping: \(error.localizedDescription)")
                await self?.endFindingWords()
            }
        }
    }

    private func heard(_ analysis: RecordingTakeAnalysis?) {
        heardAnalysis = analysis
        guard let analysis else {
            sound = .none
            return
        }
        silences = RecordingPauses.silences(
            voice: analysis.voice,
            audioStart: analysis.audioStart,
            duration: duration
        )
        pauseBands = RecordingPauses.bands(of: silences, in: timeMap)
        wordTimes = RecordingSnapping.wordTimes(of: analysis.words, audioStart: analysis.audioStart)
        hasWords = analysis.hasEnglishWords
        transcript = hasWords
            ? RecordingTranscript(words: analysis.words, audioStart: analysis.audioStart)
            : nil
        fillerSuggestions = fillers(in: analysis)
        sound = .heard(RecordingEditSound.Levels(values: analysis.levels, audioStart: analysis.audioStart))
        if trimsWhenHeard {
            trimsWhenHeard = false
            if trimSettings.trimsPauses { trimPauses() }
        }
    }

    private func endFindingWords() {
        isFindingWords = false
    }

    func stopListening() {
        listeningTask?.cancel()
    }

    // MARK: Fluffed lines

    private func findFluffsOnceHeard() {
        guard let listening = listeningTask else { return }
        Task { [weak self] in
            await listening.value
            guard !listening.isCancelled else { return }
            self?.findOnceHeard()
        }
    }

    /// The fluffed lines and then the retakes, in one step, so that a retake
    /// never covers what a marked fluff already takes out.
    private func findOnceHeard() {
        let fluffs = fluffMarks.isEmpty ? [] : fluffRemovals()
        let retakes = looksForRetakesOnceHeard ? retakeProposals(existing: edit.removals + fluffs) : []
        guard !fluffMarks.isEmpty || !retakes.isEmpty else { return }

        let trimsPauses = hasPauseTrims
        apply {
            $0.propose(fluffs)
            $0.replaceRetakes(retakes)
            if trimsPauses { try $0.replaceRemovals(retrimmed($0)) }
        }
    }

    private func fluffRemovals() -> [RecordingEditRemoval] {
        isFindingFluffs = false

        let proposals: [FluffProposal]
        if let analysis = heardAnalysis, analysis.hasEnglishWords {
            let script = RecordingCaptionScript.existingURL(
                forRecordingAt: capturedOutput.outputURL,
                sessionDirectory: capturedOutput.sessionDirectory
            )
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            proposals = FluffedLineLocator.proposals(
                marks: fluffMarks,
                analysis: analysis,
                script: CaptionText.scriptWords(from: script ?? "")
            )
        } else {
            proposals = fluffMarks.map {
                FluffProposal(mark: $0, problem: "Finding the line needs the English speech model.")
            }
        }

        fluffProblems = proposals.reduce(into: [:]) { problems, proposal in
            problems[proposal.id] = proposal.problem
        }
        return proposals.compactMap(\.removal)
    }

    /// Switches the looking for retakes, and remembers it for the next new take.
    /// Off takes every retake out of the edit, switched on or off.
    func setFindsRetakes(_ finds: Bool) {
        findsRetakes = finds
        looksForRetakesOnceHeard = finds
        RecordingRetakePreferences().remember(finds)

        let trimsPauses = hasPauseTrims
        let proposals = finds ? retakeProposals(existing: edit.removals) : []
        apply {
            if finds { $0.replaceRetakes(proposals) } else { $0.removeRetakes() }
            if trimsPauses { try $0.replaceRemovals(retrimmed($0)) }
        }
    }

    func setRemoval(_ id: RecordingEditRemoval.ID, enabled: Bool) {
        // A cut changes the pauses around it, so any pause trims are judged again.
        let trimsPauses = hasPauseTrims
        apply {
            try $0.setRemoval(id, enabled: enabled)
            if trimsPauses { try $0.replaceRemovals(retrimmed($0)) }
        }
    }

    /// Plays across the join of a cut that is on, or the footage of one that is off.
    func play(removal: RecordingEditRemoval) {
        pause()
        if let join = timeMap.joins.first(where: {
            $0.sourceStart <= removal.startTime + 0.05 && $0.sourceEnd >= removal.endTime - 0.05
        }) {
            playAcross(join)
        } else {
            seek(toSource: max(0, removal.startTime - 1))
            play()
        }
    }

    // MARK: Moving about

    func selectCut(_ id: RecordingEditCut.ID) {
        pause()
        focusedHandle = nil
        selectedImageID = nil
        selectedCutawayID = nil
        selectedClipID = nil
        if let range = edit.keptRange(of: id) {
            seek(toSource: range.start)
        }
        selectedCutID = id
    }

    /// Moves the playhead, selecting the cut it lands in.
    func seek(toSource time: Double) {
        clipPlayhead = nil
        let target = timeMap.nearestKeptSourceTime(to: min(max(0, time), max(duration, 0.1)))
        playheadTime = target
        seekPlayers(to: target)
        followPlayhead()
    }

    func scrub(toOutput time: Double) {
        pause()
        focusedHandle = nil
        if let block = timeMap.clipBlock(atOutput: time) {
            enterClip(block, atOutput: time)
            return
        }
        seek(toSource: edit.grid.snap(timeMap.sourceTime(forOutput: time)))
    }

    private func stepFrame(_ direction: Int) {
        pause()
        guard let index = timeMap.pieceIndex(atSource: playheadTime) else { return }
        let piece = timeMap.pieces[index]
        var target = edit.grid.step(from: playheadTime, frames: direction)

        // Over a join: on to the next piece, or back to the last frame of the one before.
        if direction > 0, target >= piece.sourceEnd - 0.0005, index + 1 < timeMap.pieces.count {
            target = timeMap.pieces[index + 1].sourceStart
        } else if direction < 0, playheadTime <= piece.sourceStart + 0.0005, index > 0 {
            let previous = timeMap.pieces[index - 1]
            target = max(previous.sourceStart, edit.grid.step(from: previous.sourceEnd, frames: -1))
        } else {
            target = min(max(target, piece.sourceStart), piece.sourceEnd)
        }
        seek(toSource: target)
    }

    private func stepSeconds(_ seconds: Double) {
        scrub(toOutput: outputPlayheadTime + seconds)
    }

    private func jumpToEdge(forwards: Bool) {
        let now = outputPlayheadTime
        let edge = forwards
            ? timeMap.edges.first { $0 > now + 0.001 }
            : timeMap.edges.last { $0 < now - 0.001 }
        guard let edge else { return }
        pause()
        focusedHandle = nil
        seek(toSource: timeMap.sourceTime(forOutput: edge))
    }

    private func followPlayhead() {
        guard let index = timeMap.pieceIndex(atSource: playheadTime) else { return }
        let id = timeMap.pieces[index].cut.id
        if selectedCutID != id {
            selectedCutID = id
        }
    }

    private func seekPlayers(
        _ players: [AVPlayer?]? = nil,
        to seconds: Double,
        completion: (@MainActor () -> Void)? = nil
    ) {
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        let seeks = DispatchGroup()
        for player in (players ?? [screenPlayer, cameraPlayer]).compactMap({ $0 }) {
            seeks.enter()
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                seeks.leave()
            }
        }
        if let completion {
            seeks.notify(queue: .main) {
                MainActor.assumeIsolated { completion() }
            }
        }
    }

    // MARK: Playing the edit

    /// Plays what will be exported, from the playhead.
    func play() {
        play(untilOutput: nil)
    }

    /// A little either side of a join, to hear how it sounds.
    func playAcross(_ join: RecordingEditTimeMap.Join) {
        play(
            fromOutput: join.outputTime - Self.joinPreviewSeconds,
            toOutput: join.outputTime + Self.joinPreviewSeconds
        )
    }

    /// One stretch of the export, in its times.
    func play(fromOutput start: Double, toOutput end: Double) {
        scrub(toOutput: max(0, start))
        play(untilOutput: end)
    }

    /// The join closest to the playhead.
    var nearestJoin: RecordingEditTimeMap.Join? {
        let now = outputPlayheadTime
        return timeMap.joins.min { abs($0.outputTime - now) < abs($1.outputTime - now) }
    }

    /// The take's stretches and the clips played in sequence, as sound segments.
    private var playbackSegments: [RecordingAudioSegment] {
        var segments = timeMap.pieces.map {
            RecordingAudioSegment(
                sourceStart: $0.sourceStart,
                duration: $0.cut.duration,
                outputStart: $0.outputStart
            )
        }
        for (number, clip) in edit.clips.enumerated() {
            guard let block = timeMap.clipBlocks.first(where: { $0.id == clip.id }) else { continue }
            segments.append(RecordingAudioSegment(
                source: number + 1,
                sourceStart: clip.clipStart,
                duration: block.duration,
                outputStart: block.outputStart
            ))
        }
        return segments.sorted { $0.outputStart < $1.outputStart }
    }

    /// Gives the playing players the edit as it now is, ahead of being needed.
    private func preparePlayback() {
        let segments = playbackSegments
        guard segments != preparedSegments else { return }
        preparedSegments = segments
        showsPlayback = false

        let screen = RecordingEditPreview.item(
            of: screenAsset,
            segments: segments,
            sourceDuration: duration,
            clipSounds: sequenceClipSoundsByNumber(),
            outputDuration: timeMap.outputDuration
        )
        let screenItem = AVPlayerItem(asset: screen.composition)
        screenItem.audioMix = screen.audioMix
        playbackScreenPlayer.replaceCurrentItem(with: screenItem)

        if let cameraAsset {
            let camera = AVMutableComposition()
            RecordingEditPreview.addPicture(of: cameraAsset, segments: segments.filter { $0.source == 0 }, to: camera)
            playbackCameraPlayer?.replaceCurrentItem(with: AVPlayerItem(asset: camera))
        }

        if let endObserverToken {
            NotificationCenter.default.removeObserver(endObserverToken)
        }
        endObserverToken = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: screenItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.playbackReachedEnd()
            }
        }
    }

    /// The notice also comes for a player left past a new stopping point, which
    /// is not the end of anything being played.
    private func playbackReachedEnd() {
        let output = CMTimeGetSeconds(playbackScreenPlayer.currentTime())
        guard hasStarted, output >= (playbackStopOutput ?? timeMap.outputDuration) - 0.1 else { return }
        pause()
    }

    private func play(untilOutput stop: Double?) {
        endInteraction()
        pause()
        focusedHandle = nil
        guard let start = timeMap.playbackStart(fromSource: playheadTime) else { return }
        preparePlayback()
        isPlaying = true
        playbackStopOutput = stop
        // From inside a clip, playing goes on from there.
        let insideClip = clipPlayhead != nil
        let from = insideClip ? outputPlayheadTime : timeMap.nearestOutputTime(forSource: start.source)
        if !insideClip { playheadTime = start.source }
        followPlayhead()

        // So that the look changes on the frame the next cut begins.
        let starts = timeMap.pieces.dropFirst().map {
            NSValue(time: CMTime(seconds: $0.outputStart, preferredTimescale: 600))
        } + timeMap.clipBlocks.map {
            NSValue(time: CMTime(seconds: $0.outputStart, preferredTimescale: 600))
        }
        if !starts.isEmpty {
            boundaryObserverToken = playbackScreenPlayer.addBoundaryTimeObserver(forTimes: starts, queue: .main) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.playbackMoved()
                }
            }
        }

        playbackGeneration += 1
        let generation = playbackGeneration
        var arrived = false
        seekPlayers([playbackScreenPlayer, playbackCameraPlayer], to: from) {
            arrived = true
        }
        startWhenReady(from: from, generation: generation) { arrived }
    }

    /// Waits until the players are ready at the right place. A player does not
    /// always report that it has arrived, and playing must not stop for that.
    private func startWhenReady(
        from output: Double,
        generation: Int,
        waited: Double = 0,
        arrived: @escaping @MainActor () -> Bool
    ) {
        guard isPlaying, playbackGeneration == generation else { return }
        let players = [playbackScreenPlayer, playbackCameraPlayer].compactMap { $0 }
        let ready = players.allSatisfy { $0.currentItem?.status == .readyToPlay }
        guard (ready && (arrived() || waited >= 0.25)) || waited >= 3 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in
                MainActor.assumeIsolated {
                    self?.startWhenReady(from: output, generation: generation, waited: waited + 0.01, arrived: arrived)
                }
            }
            return
        }

        startPlayers(from: output)
    }

    /// Starts the screen and its sound. The camera follows once they are moving,
    /// which can be a moment later while the sound output wakes.
    private func startPlayers(from output: Double) {
        let end = playbackStopOutput.map { CMTime(seconds: $0, preferredTimescale: 600) } ?? .invalid
        playbackScreenPlayer.currentItem?.forwardPlaybackEndTime = end
        playbackCameraPlayer?.currentItem?.forwardPlaybackEndTime = end
        playbackFrom = output
        nextCameraCorrection = .distantPast
        hasStarted = true
        showsPlayback = true
        playbackScreenPlayer.play()
        updateCutawayPreview()
    }

    /// Starts the camera in step with the screen, and puts it back if it strays.
    private func keepCameraInStep() {
        guard let camera = playbackCameraPlayer,
              camera.currentItem?.status == .readyToPlay,
              Date() >= nextCameraCorrection
        else {
            return
        }
        let screen = CMTimeGetSeconds(playbackScreenPlayer.currentTime())
        guard screen.isFinite, screen > playbackFrom + 0.005 else { return }
        if camera.rate != 0, abs(CMTimeGetSeconds(camera.currentTime()) - screen) <= 0.04 { return }

        let lead = CMTime(value: 1, timescale: 20)
        camera.setRate(
            1,
            time: CMTimeAdd(playbackScreenPlayer.currentTime(), lead),
            atHostTime: CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), lead)
        )
        nextCameraCorrection = Date().addingTimeInterval(0.5)
    }

    private func playbackMoved() {
        guard isPlaying, hasStarted else { return }
        let output = CMTimeGetSeconds(playbackScreenPlayer.currentTime())
        guard output.isFinite else { return }

        keepCameraInStep()
        playheadTime = timeMap.sourceTime(forOutput: output)
        setClipPlayhead(atOutput: output)
        followPlayhead()
        if output >= (playbackStopOutput ?? timeMap.outputDuration) - 0.005 {
            pause()
        }
    }

    func pause() {
        let wasPlaying = isPlaying
        if wasPlaying, hasStarted {
            let output = CMTimeGetSeconds(playbackScreenPlayer.currentTime())
            if output.isFinite {
                playheadTime = timeMap.sourceTime(forOutput: output)
                setClipPlayhead(atOutput: output)
            }
        }
        playbackGeneration += 1
        hasStarted = false
        playbackStopOutput = nil
        playbackScreenPlayer.pause()
        playbackCameraPlayer?.pause()
        cutawayPreview.pause()
        if let boundaryObserverToken {
            playbackScreenPlayer.removeTimeObserver(boundaryObserverToken)
            self.boundaryObserverToken = nil
        }
        guard wasPlaying else { return }
        isPlaying = false

        // Settle on a frame of the recording, and only then show it.
        let settled = edit.grid.snap(playheadTime)
        playheadTime = timeMap.nearestKeptSourceTime(to: settled)
        followPlayhead()
        let show: @MainActor () -> Void = { [weak self] in
            guard let self, !self.isPlaying else { return }
            self.showsPlayback = false
        }
        seekPlayers(to: playheadTime, completion: show)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            MainActor.assumeIsolated { show() }
        }
    }

    func togglePlayback() {
        isPlaying ? pause() : play()
    }

    // MARK: The recording

    private static func assetDuration(for url: URL) -> Double {
        let asset = AVURLAsset(url: url)
        let seconds = CMTimeGetSeconds(asset.duration)
        return seconds.isFinite ? max(0, seconds) : 0
    }

    private static func assetVideoSize(for url: URL) -> CGSize {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else {
            return CGSize(width: 1920, height: 1080)
        }

        let size = track.naturalSize.applying(track.preferredTransform)
        return CGSize(width: max(abs(size.width), 1), height: max(abs(size.height), 1))
    }

    private static func defaultCameraFrame(
        overlayMetadataURL: URL?,
        videoSize: CGSize
    ) -> RecordingEditNormalizedRect {
        guard let metadata = readOverlayMetadata(from: overlayMetadataURL),
              let sample = metadata.samples.first
        else {
            return .defaultCameraFrame
        }

        let outputExtent = CGRect(origin: .zero, size: videoSize)
        let targetRect = overlayTargetRect(
            from: sample.frame.cgRect,
            recordingRect: metadata.recordingRect?.cgRect,
            outputExtent: outputExtent
        )
        return RecordingEditNormalizedRect(videoRect: targetRect, in: outputExtent)
    }

    private static func defaultCameraShape(overlayMetadataURL: URL?) -> CameraOverlayShape {
        guard let metadata = readOverlayMetadata(from: overlayMetadataURL),
              let sample = metadata.samples.first
        else {
            return .circle
        }

        return shape(from: sample.shape)
    }

    private static func readOverlayMetadata(from url: URL?) -> RecordingEditorOverlayMetadataFile? {
        guard let url,
              let data = try? Data(contentsOf: url)
        else {
            return nil
        }

        return try? JSONDecoder().decode(RecordingEditorOverlayMetadataFile.self, from: data)
    }

    private static func overlayTargetRect(
        from overlayFrame: CGRect,
        recordingRect: CGRect?,
        outputExtent: CGRect
    ) -> CGRect {
        let sourceRect = recordingRect ?? outputExtent
        let scaleX = outputExtent.width / max(sourceRect.width, 1)
        let scaleY = outputExtent.height / max(sourceRect.height, 1)
        let uniformScale = min(scaleX, scaleY)
        let center = CGPoint(
            x: (overlayFrame.midX - sourceRect.minX) * scaleX,
            y: (overlayFrame.midY - sourceRect.minY) * scaleY
        )
        let size = CGSize(
            width: overlayFrame.width * uniformScale,
            height: overlayFrame.height * uniformScale
        )

        return CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    private static func shape(from value: String) -> CameraOverlayShape {
        switch value {
        case "roundedRectangle":
            return .roundedSquare
        case "roundedSquare":
            return .roundedBox
        default:
            return .circle
        }
    }
}

nonisolated struct RecordingEditorOverlayMetadataFile: Codable {
    let recordingRect: RecordingEditorCodableRect?
    let samples: [RecordingEditorOverlayMetadataSample]
}

nonisolated struct RecordingEditorOverlayMetadataSample: Codable {
    let frame: RecordingEditorCodableRect
    let shape: String
}

nonisolated struct RecordingEditorCodableRect: Codable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}
