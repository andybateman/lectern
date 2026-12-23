//
//  CutawayPreviewPlayer.swift
//  Lectern
//
//  The third, muted player of the editor: it shows the picture of a cutaway's
//  clip over the take while the playhead is inside one. Paused, it sits on the
//  frame the export would show. Playing, it runs on its own and is put back
//  when it strays. The preview is for timing: the export is the truth.
//

import AVFoundation
import Foundation

@MainActor
final class CutawayPreviewPlayer {
    /// How far the clip may stray from where it should be, in seconds, before
    /// it is put back while playing.
    static let allowedDrift = 0.25
    /// The least time between two corrections.
    static let correctionInterval: TimeInterval = 0.5

    let player = AVPlayer()
    private var url: URL?
    private var nextCorrection = Date.distantPast
    private var settledAt: Double?
    /// Whether the clip should be running, so a seek that finishes after a pause does not start it.
    private var wantsPlaying = false

    init() {
        player.isMuted = true
        // Required to start at a chosen moment.
        player.automaticallyWaitsToMinimizeStalling = false
    }

    /// Shows the clip at `seconds` into it, playing from there or held on that frame.
    func show(_ clip: URL, at seconds: Double, playing: Bool) {
        if url != clip {
            player.replaceCurrentItem(with: AVPlayerItem(url: clip))
            url = clip
            settledAt = nil
        }
        let now = CMTimeGetSeconds(player.currentTime())
        wantsPlaying = playing
        if playing {
            settledAt = nil
            let strayed = !now.isFinite || abs(now - seconds) > Self.allowedDrift
            guard player.rate == 0 || strayed, Date() >= nextCorrection else { return }
            nextCorrection = Date().addingTimeInterval(Self.correctionInterval)
            let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, wantsPlaying else { return }
                    player.play()
                }
            }
        } else {
            player.pause()
            guard settledAt == nil || abs((settledAt ?? 0) - seconds) > 0.001 else { return }
            settledAt = seconds
            player.seek(
                to: CMTime(seconds: max(0, seconds), preferredTimescale: 600),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            )
        }
    }

    /// Stops it where it is.
    func pause() {
        wantsPlaying = false
        player.pause()
        settledAt = nil
    }

    /// Stops it and lets go of the clip.
    func hide() {
        wantsPlaying = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        url = nil
        settledAt = nil
    }
}
