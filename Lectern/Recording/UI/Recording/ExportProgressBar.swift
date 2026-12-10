//
//  ExportProgressBar.swift
//  Lectern
//
//  The bar at the foot of the sidebar while a recording is being finished or
//  exported. It sweeps only while there is nothing to measure.
//

import SwiftUI

struct ExportProgressBar: View {
    @ObservedObject var controller: RecordingController
    @ObservedObject var progress: RecordingExportProgressModel
    @ObservedObject private var interfaceLanguage = InterfaceLanguageSettings.shared

    var body: some View {
        // Whether to show at all is decided here, by the view that watches the
        // export, so the bar cannot outlast it.
        if controller.isStopping || controller.isExporting {
            VStack(alignment: .leading, spacing: 5) {
                Text(controller.exportStatusText ?? interfaceLanguage.text("Finishing recording"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)

                if let fraction = progress.state.fraction {
                    // Redrawn each second, so the time left counts down and is
                    // taken away if the export stops reporting.
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(progress.state.detail(at: ProcessInfo.processInfo.systemUptime) ?? "")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
            .transition(.opacity)
        }
    }
}
