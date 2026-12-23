import AppKit
import SwiftUI

struct RecordingEditorTimeline: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @ObservedObject var session: RecordingEditSession
    /// Called when a video was brought in as a take, so the takes list reads again.
    var onLibraryChange: () -> Void = {}

    private let trackHeaderWidth: CGFloat = 128
    private let horizontalPadding: CGFloat = 12
    private let rulerHeight: CGFloat = 30
    private let trackHeight: CGFloat = 82
    private let soundHeight: CGFloat = 36
    /// The pictures over the video, below the sound lane.
    private let imagesHeight: CGFloat = 36
    /// The cutaways, below the pictures.
    private let cutawaysHeight: CGFloat = 36
    private let minimumPixelsPerSecond: CGFloat = 4
    private let defaultPixelsPerSecond: CGFloat = 56
    private let maximumPixelsPerSecond: CGFloat = 260
    private let maximumContentWidth: CGFloat = 64_000
    private let playheadAnchorID = "recordingTimelinePlayheadAnchor"

    @State private var pixelsPerSecond: CGFloat = 48
    @State private var isAddingCutaway = false
    @State private var lastTimelineViewportWidth: CGFloat = 0
    @State private var isPlayheadSelected = false
    /// Where the playhead was, in export time, when a drag of it began.
    @State private var playheadDragBaseTime: Double?
    /// A cut being dragged to another place, and how far, in points.
    @State private var movingCut: (id: UUID, shift: CGFloat)?
    /// A clip being dragged to another place, and how far, in points.
    @State private var movingClip: (id: UUID, shift: CGFloat)?

    private let blockTop: CGFloat = 17

    /// The ruler, the cuts, the sound and the rows of pictures below it. The
    /// scrub tracking above covers only the first three.
    private var tracksHeight: CGFloat {
        rulerHeight + trackHeight + soundHeight + imagesHeight + cutawaysHeight
    }

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 10) {
                    Label(t("Main Timeline"), systemImage: "film.stack")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    timelineZoomControls
                }

                HStack(spacing: 8) {
                    Text("\(timeString(session.outputPlayheadTime, showsFractions: true)) / \(timeString(session.timeMap.outputDuration, showsFractions: true))")
                        .font(.caption.monospacedDigit())
                        .frame(minWidth: 104, alignment: .trailing)
                        .help(t("Time in the export"))

                    transportControls

                    Text("\(t("Source")) \(timeString(session.playheadTime, showsFractions: true))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 104, alignment: .leading)
                        .help(t("Time in the recording"))
                }
            }
            .padding(.horizontal, horizontalPadding)
            .frame(height: 40)

            Divider()
                .overlay(alignment: .top) {
                    if let notice = session.notice {
                        Text(t(notice))
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
                            .allowsHitTesting(false)
                            .offset(y: -9)
                    }
                }
                .zIndex(1)

            GeometryReader { geometry in
                // Clips can make the export longer than the recording.
                let duration = max(session.duration, session.timeMap.outputDuration, 0.1)
                let viewportWidth = max(geometry.size.width - trackHeaderWidth - horizontalPadding * 2, 1)
                let desiredContentWidth = max(viewportWidth, CGFloat(duration) * pixelsPerSecond)
                let contentWidth = min(desiredContentWidth, max(viewportWidth, maximumContentWidth))
                // The scale follows the length of the recording, so it holds still
                // while the edit gets shorter or longer.
                let effectivePixelsPerSecond = contentWidth / CGFloat(duration)
                let blocks = session.blocks
                let playheadX = CGFloat(session.outputPlayheadTime) * effectivePixelsPerSecond

                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        trackGutter
                            .frame(width: trackHeaderWidth, height: tracksHeight)

                        ScrollViewReader { scrollProxy in
                            ScrollView(.horizontal, showsIndicators: true) {
                                ZStack(alignment: .topLeading) {
                                    playheadScrollAnchor(x: playheadX, width: contentWidth)

                                    timelineRuler(width: contentWidth, duration: duration, pixelsPerSecond: effectivePixelsPerSecond)
                                        .frame(width: contentWidth, height: rulerHeight)
                                        .help(t("Ruler: click to move the playhead, drag to mark a range (or I and O; Escape clears). Hold Command to stop snapping."))

                                    timelineTrack(blocks: blocks, width: contentWidth, duration: duration, pixelsPerSecond: effectivePixelsPerSecond)
                                        .frame(width: contentWidth, height: trackHeight)
                                        .offset(y: rulerHeight)

                                    soundLane(width: contentWidth, pixelsPerSecond: effectivePixelsPerSecond)
                                        .offset(y: rulerHeight + trackHeight)

                                    RecordingTimelineImagesRow(
                                        session: session,
                                        width: contentWidth,
                                        pixelsPerSecond: effectivePixelsPerSecond,
                                        height: imagesHeight
                                    )
                                    .offset(y: rulerHeight + trackHeight + soundHeight)

                                    RecordingTimelineCutawaysRow(
                                        session: session,
                                        width: contentWidth,
                                        pixelsPerSecond: effectivePixelsPerSecond,
                                        height: cutawaysHeight
                                    )
                                    .offset(y: rulerHeight + trackHeight + soundHeight + imagesHeight)

                                    rangeHighlight(height: tracksHeight, pixelsPerSecond: effectivePixelsPerSecond)

                                    playhead(height: tracksHeight, pixelsPerSecond: effectivePixelsPerSecond)
                                        .offset(x: playheadX - 12, y: 0)

                                    snapIndicator(width: contentWidth, pixelsPerSecond: effectivePixelsPerSecond)
                                }
                                .frame(width: contentWidth, height: tracksHeight, alignment: .topLeading)
                                .background {
                                    RecordingTimelineScrubTrackingView(
                                        clipFrames: blocks.map { block in
                                            (
                                                CGFloat(block.outputStart) * effectivePixelsPerSecond,
                                                RecordingTimelineCutSegment.hitWidth(CGFloat(block.duration) * effectivePixelsPerSecond)
                                            )
                                        } + session.clipBlocks.map { clip in
                                            (
                                                CGFloat(clip.outputStart) * effectivePixelsPerSecond,
                                                RecordingTimelineClipBlock.hitWidth(CGFloat(clip.duration) * effectivePixelsPerSecond)
                                            )
                                        },
                                        notchPositions: session.timeMap.joins.map {
                                            CGFloat($0.outputTime) * effectivePixelsPerSecond
                                        },
                                        pauseFrames: session.pauseBands.map {
                                            (
                                                CGFloat($0.outputStart) * effectivePixelsPerSecond,
                                                CGFloat($0.length) * effectivePixelsPerSecond
                                            )
                                        },
                                        playheadX: playheadX,
                                        rulerHeight: rulerHeight,
                                        trackHeight: trackHeight,
                                        soundHeight: soundHeight,
                                        onDragBegan: {
                                            session.beginPointerDrag()
                                        },
                                        onRulerDrag: { startX, x, snaps in
                                            isPlayheadSelected = true
                                            session.dragRuler(
                                                fromOutput: Double(startX / effectivePixelsPerSecond),
                                                toOutput: Double(x / effectivePixelsPerSecond),
                                                marksRange: abs(x - startX) > 3,
                                                snapReach: snaps ? snapReach(effectivePixelsPerSecond) : nil
                                            )
                                        },
                                        onScrub: { x, snaps in
                                            isPlayheadSelected = true
                                            session.dragPlayhead(
                                                toOutput: Double(x / effectivePixelsPerSecond),
                                                snapReach: snaps ? snapReach(effectivePixelsPerSecond) : nil
                                            )
                                        },
                                        onDragEnded: {
                                            session.endPointerDrag()
                                        },
                                        onSelectPause: { index in
                                            guard session.pauseBands.indices.contains(index) else { return }
                                            isPlayheadSelected = false
                                            session.selectPause(session.pauseBands[index])
                                        }
                                    )
                                }
                            }
                            .onChange(of: pixelsPerSecond) { _, _ in
                                withAnimation(.easeOut(duration: 0.16)) {
                                    scrollProxy.scrollTo(playheadAnchorID, anchor: .center)
                                }
                            }
                        }
                    }
                    .background(Color(nsColor: .controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 1)
                    }
                    .background {
                        RecordingTimelineMagnifyView { magnification in
                            zoomFromMagnification(magnification)
                        }
                    }
                    .padding(.horizontal, horizontalPadding)

                    Spacer(minLength: 0)
                }
                .padding(.top, 8)
                .onAppear {
                    updateTimelineViewport(width: viewportWidth)
                    pixelsPerSecond = clampedPixelsPerSecond(pixelsPerSecond == defaultPixelsPerSecond ? defaultPixelsPerSecond : pixelsPerSecond)
                }
                .onChange(of: viewportWidth) { _, newWidth in
                    updateTimelineViewport(width: newWidth)
                }
            }
        }
        .padding(.bottom, 8)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var transportControls: some View {
        ControlGroup {
            Button {
                session.undo()
            } label: {
                Label(t("Undo"), systemImage: "arrow.uturn.backward")
            }
            .labelStyle(.iconOnly)
            .disabled(!session.canUndo)
            .help(t("Undo (Cmd-Z)"))
            .accessibilityLabel(t("Undo"))

            Button {
                session.redo()
            } label: {
                Label(t("Redo"), systemImage: "arrow.uturn.forward")
            }
            .labelStyle(.iconOnly)
            .disabled(!session.canRedo)
            .help(t("Redo (Cmd-Shift-Z)"))
            .accessibilityLabel(t("Redo"))

            Button {
                session.togglePlayback()
            } label: {
                Label(session.isPlaying ? t("Pause") : t("Play"), systemImage: session.isPlaying ? "pause.fill" : "play.fill")
            }
            .labelStyle(.iconOnly)
            .help(t(session.isPlaying ? "Pause (Space)" : "Play the edit (Space)"))
            .accessibilityLabel(session.isPlaying ? t("Pause") : t("Play"))

            Button {
                if let join = session.nearestJoin {
                    session.playAcross(join)
                }
            } label: {
                Label(t("Play Across Join"), systemImage: "arrow.right.and.line.vertical.and.arrow.left")
            }
            .labelStyle(.iconOnly)
            .disabled(session.timeMap.joins.isEmpty)
            .help(t("Play across the nearest join: 1.5 s either side"))

            Button {
                session.split()
            } label: {
                Label(t("Split"), systemImage: "scissors")
            }
            .labelStyle(.iconOnly)
            .help(t("Split at playhead (S or Cmd-B)"))
            .accessibilityLabel(t("Split"))

            Button {
                session.deleteSelection()
            } label: {
                Label(t("Delete Selection"), systemImage: "delete.left")
            }
            .labelStyle(.iconOnly)
            .help(t(deleteHelp))
            .accessibilityLabel(t("Delete Selection"))

            Button {
                session.mergeSelectedCut()
            } label: {
                Label(t("Merge Cut"), systemImage: "link")
            }
            .labelStyle(.iconOnly)
            .disabled(!session.canMergeSelectedCut)
            .help(t("Merge cut: joins the selected cut to the one before it"))
            .accessibilityLabel(t("Merge Cut"))
        }
        .controlSize(.small)
        .fixedSize()
    }

    private var timelineZoomControls: some View {
        HStack(spacing: 8) {
            ControlGroup {
                Button {
                    zoomOut()
                } label: {
                    Label(t("Zoom Out"), systemImage: "minus.magnifyingglass")
                }
                .labelStyle(.iconOnly)
                .keyboardShortcut("-", modifiers: .command)
                .disabled(pixelsPerSecond <= minimumPixelsPerSecond + 0.01)
                .help(t("Zoom out (Cmd-Minus)"))

                Button {
                    zoomToFit()
                } label: {
                    Label(t("Zoom to Fit"), systemImage: "arrow.left.and.right")
                }
                .labelStyle(.iconOnly)
                .keyboardShortcut("0", modifiers: .command)
                .help(t("Zoom to fit (Cmd-0)"))

                Button {
                    zoomIn()
                } label: {
                    Label(t("Zoom In"), systemImage: "plus.magnifyingglass")
                }
                .labelStyle(.iconOnly)
                .keyboardShortcut("+", modifiers: .command)
                .disabled(pixelsPerSecond >= maximumPixelsPerSecond - 0.01)
                .help(t("Zoom in (Cmd-Plus)"))
            }
            .controlSize(.small)

            Slider(value: timelineZoomBinding, in: Double(minimumPixelsPerSecond)...Double(maximumPixelsPerSecond)) {
                Text(t("Zoom"))
            }
            .controlSize(.small)
            .frame(width: 132)
            .help(t("Timeline zoom (Cmd-Plus, Cmd-Minus, or pinch)"))
        }
    }

    private var timelineZoomBinding: Binding<Double> {
        Binding {
            Double(pixelsPerSecond)
        } set: { value in
            pixelsPerSecond = clampedPixelsPerSecond(CGFloat(value))
        }
    }

    private func updateTimelineViewport(width: CGFloat) {
        lastTimelineViewportWidth = max(width, 1)
    }

    private func zoomIn() {
        pixelsPerSecond = clampedPixelsPerSecond(pixelsPerSecond * 1.24)
    }

    private func zoomOut() {
        pixelsPerSecond = clampedPixelsPerSecond(pixelsPerSecond / 1.24)
    }

    private func zoomFromMagnification(_ magnification: CGFloat) {
        let factor = exp(magnification * 0.9)
        pixelsPerSecond = clampedPixelsPerSecond(pixelsPerSecond * factor)
    }

    private func zoomToFit() {
        let duration = max(session.duration, session.timeMap.outputDuration, 0.1)
        let viewportWidth = max(lastTimelineViewportWidth, 1)
        pixelsPerSecond = clampedPixelsPerSecond(viewportWidth / CGFloat(duration))
    }

    private func clampedPixelsPerSecond(_ value: CGFloat) -> CGFloat {
        min(max(value, minimumPixelsPerSecond), maximumPixelsPerSecond)
    }

    private var trackGutter: some View {
        VStack(spacing: 0) {
            HStack {
                Text("TC")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: rulerHeight)
            .background(Color.primary.opacity(0.035))

            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.accentColor)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 2) {
                    Text(t("Cut Track"))
                        .font(.system(size: 10, weight: .bold))
                        .textCase(.uppercase)
                        .lineLimit(1)
                    Text("\(session.blocks.count) \(t("Cuts"))")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: trackHeight)
            .background(Color.primary.opacity(0.025))

            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.teal)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 1) {
                    Text(t("Sound"))
                        .font(.system(size: 10, weight: .bold))
                        .textCase(.uppercase)
                    Text(soundStatus)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: soundHeight)
            .background(Color.primary.opacity(0.02))
            .help(t(soundHelp))

            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.orange)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 1) {
                    Text(t("Pictures"))
                        .font(.system(size: 10, weight: .bold))
                        .textCase(.uppercase)
                    Text("\(session.edit.images.count)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)

                Spacer(minLength: 0)

                Button {
                    session.chooseImageToAdd()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help(t("Add a picture over the video, from the playhead"))
            }
            .padding(.horizontal, 10)
            .frame(height: imagesHeight)
            .background(Color.primary.opacity(0.015))

            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.purple)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 1) {
                    Text(t("Cutaways"))
                        .font(.system(size: 10, weight: .bold))
                        .textCase(.uppercase)
                    Text("\(session.edit.cutaways.count)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)

                Spacer(minLength: 0)

                Button {
                    isAddingCutaway = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help(t("Add another take's picture over this one, from the playhead"))
                .popover(isPresented: $isAddingCutaway, arrowEdge: .trailing) {
                    RecordingCutawayClipPicker(session: session, onLibraryChange: onLibraryChange) { source in
                        isAddingCutaway = false
                        session.addCutaway(source)
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(height: cutawaysHeight)
            .background(Color.primary.opacity(0.01))
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.secondary.opacity(0.18))
                .frame(width: 1)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.secondary.opacity(0.14))
                .frame(height: 1)
        }
    }

    private var deleteHelp: String {
        if session.selectedPause != nil {
            return "Delete selection (Delete): shortens the pause. Option-Delete removes all of it."
        }
        return session.selectedRange == nil
            ? "Delete selection (Delete): the selected cut"
            : "Delete selection (Delete): the marked range"
    }

    private var soundStatus: String {
        switch session.sound {
        case .listening: return t("Reading the sound…")
        case .none: return t("No sound")
        case .heard: return "\(session.pauseBands.count) \(t(session.pauseBands.count == 1 ? "Pause" : "Pauses"))"
        }
    }

    private let soundHelp = "Sound: a shaded stretch is a pause of 0.4 s or more. Click one to select it, then Delete shortens it and Option-Delete removes all of it."

    private func soundLane(width: CGFloat, pixelsPerSecond: CGFloat) -> some View {
        let levels: RecordingEditSound.Levels?
        if case .heard(let heard) = session.sound {
            levels = heard
        } else {
            levels = nil
        }

        return RecordingTimelineSoundLane(
            levels: levels,
            pieces: session.timeMap.pieces,
            bands: session.pauseBands,
            width: width,
            pixelsPerSecond: pixelsPerSecond,
            height: soundHeight
        )
        .equatable()
        .help(t(soundHelp))
    }

    private func timelineRuler(width: CGFloat, duration: Double, pixelsPerSecond: CGFloat) -> some View {
        let majorTicks = rulerTicks(for: duration, pixelsPerSecond: pixelsPerSecond)
        let majorInterval = tickInterval(for: duration, pixelsPerSecond: pixelsPerSecond)

        return ZStack(alignment: .bottomLeading) {
            Rectangle()
                .fill(Color.primary.opacity(0.025))
                .contentShape(Rectangle())

            ForEach(minorTicks(for: duration, majorInterval: majorInterval), id: \.self) { tick in
                let x = width * CGFloat(tick / duration)
                Rectangle()
                    .fill(Color.secondary.opacity(0.14))
                    .frame(width: 1, height: 5)
                    .offset(x: x, y: -1)
            }

            ForEach(majorTicks, id: \.self) { tick in
                let x = width * CGFloat(tick / duration)
                VStack(spacing: 4) {
                    Text(timeString(tick, showsFractions: majorInterval < 1))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Rectangle()
                        .fill(Color.secondary.opacity(0.34))
                        .frame(width: 1, height: 7)
                }
                .offset(x: x)
            }

            Rectangle()
                .fill(Color.secondary.opacity(0.18))
                .frame(height: 1)
        }
    }

    private func timelineTrack(
        blocks: [RecordingEditBlock],
        width: CGFloat,
        duration: Double,
        pixelsPerSecond: CGFloat
    ) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.primary.opacity(0.032))
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.14))
                        .frame(height: 1)
                }
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.14))
                        .frame(height: 1)
                }

            ForEach(rulerTicks(for: duration, pixelsPerSecond: pixelsPerSecond), id: \.self) { tick in
                let x = width * CGFloat(tick / duration)
                Rectangle()
                    .fill(Color.secondary.opacity(0.08))
                    .frame(width: 1, height: trackHeight)
                    .offset(x: x)
            }

            // Cuts follow one another with nothing between, as they will export.
            ForEach(blocks) { block in
                RecordingTimelineCutSegment(
                    block: block,
                    isCameraOnlyTake: session.capturedOutput.isCameraOnlyRecording,
                    isSelected: session.selectedCut?.id == block.id,
                    width: CGFloat(block.duration) * pixelsPerSecond,
                    pixelsPerSecond: pixelsPerSecond,
                    onSelect: {
                        isPlayheadSelected = false
                        session.selectCut(block.id)
                    },
                    onTrimBegin: {
                        isPlayheadSelected = false
                        session.beginInteraction()
                    },
                    onTrim: { edge, time in
                        session.trim(
                            block.id,
                            edge: edge,
                            to: time,
                            snapReach: NSEvent.modifierFlags.contains(.command) ? nil : snapReach(pixelsPerSecond)
                        )
                    },
                    onTrimEnd: {
                        session.endInteraction()
                    },
                    focusedEdge: session.focusedHandle?.cutID == block.id ? session.focusedHandle?.edge : nil,
                    onFocus: { edge in
                        isPlayheadSelected = false
                        session.focus(RecordingTrimHandle(cutID: block.id, edge: edge))
                    },
                    isMoving: movingCut?.id == block.id,
                    onMoveBegin: {
                        isPlayheadSelected = false
                        session.selectCut(block.id)
                        movingCut = (block.id, 0)
                    },
                    onMove: { shift in
                        movingCut = (block.id, shift)
                    },
                    onMoveEnd: { shift in
                        movingCut = nil
                        let place = dropPosition(of: block.id, shift: Double(shift / pixelsPerSecond), blocks: blocks)
                        if let place {
                            session.moveCut(block.id, toPosition: place)
                        }
                    },
                    onMoveBy: { places in
                        session.selectCut(block.id)
                        session.moveSelectedCut(by: places)
                    },
                    canMove: session.canMoveCut
                )
                .offset(x: CGFloat(block.outputStart) * pixelsPerSecond, y: blockTop)
            }

            // Clips played in sequence take their own time between the cuts.
            ForEach(session.clipBlocks) { clip in
                let shift = movingClip?.id == clip.id ? (movingClip?.shift ?? 0) : 0
                RecordingTimelineClipBlock(
                    block: clip,
                    width: CGFloat(clip.duration) * pixelsPerSecond,
                    onSelect: {
                        isPlayheadSelected = false
                        session.selectClip(clip.id)
                    },
                    onMove: { movingClip = (clip.id, $0) },
                    onMoveEnd: { moved in
                        movingClip = nil
                        session.moveClip(clip.id, toNearestJoinTo: clip.outputStart + Double(moved / pixelsPerSecond))
                    }
                )
                .opacity(shift == 0 ? 1 : 0.7)
                .offset(x: CGFloat(clip.outputStart) * pixelsPerSecond + shift, y: blockTop)
            }

            ForEach(session.timeMap.joins, id: \.outputTime) { join in
                joinNotch(join)
                    .offset(x: CGFloat(join.outputTime) * pixelsPerSecond - 7, y: 1)
            }

            movingCutOverlay(blocks: blocks, pixelsPerSecond: pixelsPerSecond)
        }
    }

    /// Where a cut dragged along the track would land, among the others.
    private func dropPosition(of id: UUID, shift: Double, blocks: [RecordingEditBlock]) -> Int? {
        guard let dragged = blocks.firstIndex(where: { $0.id == id }) else { return nil }
        return RecordingEditOrder.position(
            of: dragged,
            in: blocks.map { (start: $0.outputStart, end: $0.outputEnd) },
            shift: shift
        )
    }

    /// The cut being dragged, drawn where the pointer has taken it, and a line
    /// where it will land.
    @ViewBuilder
    private func movingCutOverlay(blocks: [RecordingEditBlock], pixelsPerSecond: CGFloat) -> some View {
        if let movingCut, let block = blocks.first(where: { $0.id == movingCut.id }),
           let place = dropPosition(of: block.id, shift: Double(movingCut.shift / pixelsPerSecond), blocks: blocks) {
            let others = blocks.filter { $0.id != block.id }
            let landing = place < others.count ? others[place].outputStart : (others.last?.outputEnd ?? 0)
            let x = CGFloat(landing) * pixelsPerSecond
            let width = max(CGFloat(block.duration) * pixelsPerSecond, 10)

            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.accentColor.opacity(0.35))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5)
                )
                .frame(width: width, height: 48)
                .offset(x: CGFloat(block.outputStart) * pixelsPerSecond + movingCut.shift, y: blockTop)
                .allowsHitTesting(false)

            Rectangle()
                .fill(Color.pink)
                .frame(width: 3, height: 62)
                .offset(x: x - 1.5, y: blockTop - 7)
                .allowsHitTesting(false)
        }
    }

    /// Marks where footage has been left out.
    private func joinNotch(_ join: RecordingEditTimeMap.Join) -> some View {
        let removed = String(format: "%.1f", join.leftOut)
        // Where a cut was moved to nothing is left out, so there is nothing to restore.
        let colour: Color = join.isReordered ? .pink : .orange

        return VStack(spacing: 0) {
            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(colour)
                .frame(width: 14, height: 15)
                .contentShape(Rectangle())
                .onTapGesture {
                    session.scrub(toOutput: join.outputTime)
                }
                .contextMenu {
                    if !join.isReordered {
                        Button("\(t("Restore")) \(removed) s") {
                            session.restore(join)
                        }
                    }
                    Button(t("Play Across Join")) {
                        session.playAcross(join)
                    }
                }
                .help(join.isReordered
                    ? t("The order changes here. Click to go to it, right-click to play across it.")
                    : "\(t("Join")): \(removed) \(t("s left out. Click to go to it, right-click to restore or play across it."))")
                .accessibilityLabel(join.isReordered
                    ? t("Join, the order changes")
                    : "\(t("Join")), \(removed) \(t("s left out"))")

            Rectangle()
                .fill(colour.opacity(0.85))
                .frame(width: 2, height: 49)
                .allowsHitTesting(false)
        }
        .frame(width: 14)
    }

    @ViewBuilder
    private func rangeHighlight(height: CGFloat, pixelsPerSecond: CGFloat) -> some View {
        let start = session.rangeStart.map { CGFloat(session.timeMap.nearestOutputTime(forSource: $0)) * pixelsPerSecond }
        let end = session.rangeEnd.map { CGFloat(session.timeMap.nearestOutputTime(forSource: $0)) * pixelsPerSecond }

        if let start, let end, end > start {
            Rectangle()
                .fill(Color.yellow.opacity(0.24))
                .overlay(Rectangle().strokeBorder(Color.yellow.opacity(0.9), lineWidth: 1))
                .frame(width: end - start, height: height)
                .offset(x: start)
                .allowsHitTesting(false)
        } else if let mark = start ?? end {
            // One end marked, waiting for the other.
            Rectangle()
                .fill(Color.yellow)
                .frame(width: 2, height: height)
                .offset(x: mark - 1)
                .allowsHitTesting(false)
        }
    }

    private func snapReach(_ pixelsPerSecond: CGFloat) -> Double {
        RecordingSnapping.reach(pixelsPerSecond: Double(pixelsPerSecond))
    }

    /// Where a drag is held, and by what.
    @ViewBuilder
    private func snapIndicator(width: CGFloat, pixelsPerSecond: CGFloat) -> some View {
        if let line = session.snapLine {
            let x = CGFloat(line.time) * pixelsPerSecond
            let labelWidth: CGFloat = 64
            let sitsLeft = x + labelWidth + 4 > width

            Rectangle()
                .fill(Color.pink)
                .frame(width: 1, height: tracksHeight)
                .offset(x: min(x, width - 1))
                .allowsHitTesting(false)

            Text(t(line.kind.label))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.pink, in: Capsule())
                .fixedSize()
                .frame(width: labelWidth, alignment: sitsLeft ? .trailing : .leading)
                .offset(x: sitsLeft ? x - labelWidth - 3 : x + 3, y: rulerHeight + 1)
                .allowsHitTesting(false)
        }
    }

    private func playhead(height: CGFloat, pixelsPerSecond: CGFloat) -> some View {
        let isActive = isPlayheadSelected || playheadDragBaseTime != nil

        return VStack(spacing: 0) {
            ZStack {
                if isActive {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.accentColor.opacity(0.20))
                        .overlay {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1)
                        }
                        .frame(width: 20, height: 16)
                }

                Image(systemName: "triangle.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Color.red)
                    .rotationEffect(Angle(degrees: 180))
                    .frame(width: 12, height: 10)
                    .shadow(color: Color.black.opacity(0.20), radius: 3, y: 1)
            }
            .frame(width: 24, height: 16)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        if playheadDragBaseTime == nil {
                            playheadDragBaseTime = session.outputPlayheadTime
                            isPlayheadSelected = true
                        }

                        let baseTime = playheadDragBaseTime ?? 0
                        session.dragPlayhead(
                            toOutput: baseTime + Double(value.translation.width / pixelsPerSecond),
                            snapReach: NSEvent.modifierFlags.contains(.command) ? nil : snapReach(pixelsPerSecond)
                        )
                    }
                    .onEnded { _ in
                        session.endPointerDrag()
                        playheadDragBaseTime = nil
                        isPlayheadSelected = true
                    }
            )
            .help(t("Playhead: drag it, or use Left and Right (a frame), Shift-Left and Shift-Right (a second), Up and Down (cut edges). Hold Command to stop snapping."))
            .accessibilityLabel(t("Playhead"))
            .accessibilityValue(timeString(session.outputPlayheadTime))

            // Only the head is dragged, so the line does not cover trim handles.
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [Color.red, Color.red.opacity(0.62), Color.red.opacity(0.18)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: isActive ? 2.5 : 2, height: max(height - 16, 0))
                .allowsHitTesting(false)
        }
        .frame(width: 24, height: height, alignment: .top)
    }

    private func playheadScrollAnchor(x: CGFloat, width: CGFloat) -> some View {
        let clampedX = min(max(x, 0), max(width - 1, 0))

        return HStack(spacing: 0) {
            Color.clear
                .frame(width: clampedX)
            Color.clear
                .frame(width: 1, height: 1)
                .id(playheadAnchorID)
            Spacer(minLength: 0)
        }
        .frame(width: width, height: 1, alignment: .leading)
        .allowsHitTesting(false)
    }

    private func tickInterval(for duration: Double, pixelsPerSecond: CGFloat) -> Double {
        let targetSeconds = max(0.05, Double(86 / max(pixelsPerSecond, 1)))
        let candidates: [Double] = [0.1, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
        if duration <= candidates[0] {
            return candidates[0]
        }
        return candidates.first { $0 >= targetSeconds } ?? 600
    }

    private func rulerTicks(for duration: Double, pixelsPerSecond: CGFloat) -> [Double] {
        let interval = tickInterval(for: duration, pixelsPerSecond: pixelsPerSecond)
        let tickCount = max(Int(ceil(duration / interval)), 1)
        return (0...tickCount).map { index in
            min(Double(index) * interval, duration)
        }
    }

    private func minorTicks(for duration: Double, majorInterval: Double) -> [Double] {
        let divisions = majorInterval <= 0.5 ? 2.0 : 5.0
        let minorInterval = max(majorInterval / divisions, 0.05)
        let tickCount = max(Int(ceil(duration / minorInterval)), 1)
        return (0...tickCount)
            .map { min(Double($0) * minorInterval, duration) }
            .filter { tick in
                let remainder = tick.truncatingRemainder(dividingBy: majorInterval)
                return remainder > 0.001 && abs(remainder - majorInterval) > 0.001
            }
    }

    private func timeString(_ seconds: Double, showsFractions: Bool = false) -> String {
        let safeSeconds = max(0, seconds)
        if showsFractions && safeSeconds < 3600 {
            let minutes = Int(safeSeconds) / 60
            let secondsValue = safeSeconds.truncatingRemainder(dividingBy: 60)
            return String(format: "%02d:%04.1f", minutes, secondsValue)
        }

        let hours = Int(safeSeconds) / 3600
        let minutes = (Int(safeSeconds) / 60) % 60
        let wholeSeconds = Int(safeSeconds) % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, wholeSeconds)
        }
        return String(format: "%02d:%02d", minutes, wholeSeconds)
    }
}
