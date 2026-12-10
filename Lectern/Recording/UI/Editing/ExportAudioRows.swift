//
//  ExportAudioRows.swift
//  Lectern
//
//  The sound choices among the export settings: Even volume and Reduce noise.
//

import AVFoundation
import SwiftUI

struct ExportAudioRows: View {
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared
    @Binding var settings: RecordingExportSettings
    let capturedOutput: CapturedRecordingOutput

    /// Why this take cannot have its noise reduced, if it cannot.
    @State private var noiseRefusal: String?

    private func t(_ english: String) -> String {
        interfaceLanguage.text(english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("Even volume", systemImage: "speaker.wave.2", isOn: evenVolume)
                .disabled(settings.preset?.evenVolume != nil)
                .help(t("Even volume: bring speech to a standard loudness when you press Export"))

            VStack(alignment: .leading, spacing: 3) {
                row("Reduce noise", systemImage: "waveform.badge.minus", isOn: reduceNoise)
                    .disabled(noiseRefusal != nil)

                if let noiseRefusal {
                    Text(t(noiseRefusal))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .help(t("Reduce noise: soften background hum and hiss with Apple's voice isolation"))
        }
        .task(id: capturedOutput.outputURL) {
            noiseRefusal = await Self.noiseRefusal(for: capturedOutput)
        }
    }

    private func row(_ title: String, systemImage: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Label(t(title), systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Toggle(t(title), isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
    }

    /// What the preset decides, without forgetting what was chosen.
    private var evenVolume: Binding<Bool> {
        Binding(
            get: { settings.applyingPreset().audio.evenVolume },
            set: { settings.audio.evenVolume = $0 }
        )
    }

    /// Off while it cannot be done, without forgetting what was chosen.
    private var reduceNoise: Binding<Bool> {
        Binding(
            get: { settings.audio.noiseReduction > 0 && noiseRefusal == nil },
            set: { settings.audio.noiseReduction = $0 ? RecordingExportAudioOptions.usualNoiseReduction : 0 }
        )
    }

    private static func noiseRefusal(for capturedOutput: CapturedRecordingOutput) async -> String? {
        guard VoiceIsolationRenderer.isAvailable else { return "This Mac has no voice isolation." }
        let asset = AVURLAsset(url: capturedOutput.outputURL)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else {
            return "This take has no sound."
        }
        var counts: [Int] = []
        for track in tracks {
            counts.append(await ExportAudioProcessor.channelCount(of: track))
        }
        let canReduce = ExportAudioPlan.canReduceNoise(
            channelCounts: counts,
            isCameraOnly: capturedOutput.isCameraOnlyRecording
        )
        return canReduce ? nil : "Not for a take with computer sound, which it would strip."
    }
}
